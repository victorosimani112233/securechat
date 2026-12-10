package com.securechat.signaling

import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.content.OutgoingContent
import io.ktor.http.parseRangesSpecifier
import io.ktor.server.application.ApplicationCall
import io.ktor.server.application.call
import io.ktor.server.http.content.LocalFileContent
import io.ktor.server.request.header
import io.ktor.server.request.receiveChannel
import io.ktor.server.response.header
import io.ktor.server.response.respond
import io.ktor.server.response.respondBytes
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import io.ktor.server.routing.Route
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.utils.io.discard
import java.io.File
import kotlinx.serialization.Serializable

@Serializable
data class AttachmentUploadResponse(val id: String, val expiresAt: Long, val deleteToken: String)

/** Erken silme jetonunun tasindigi baslik. */
const val ATTACHMENT_DELETE_TOKEN_HEADER = "X-Attachment-Delete-Token"

/** Yanit kaybolunca ayni ek yuklemesinin ikinci bir dosya olusturmamasi icin. */
const val ATTACHMENT_IDEMPOTENCY_KEY_HEADER = "Idempotency-Key"

@Serializable
private data class UploadPosition(
    val offset: Long, val id: String? = null, val deleteToken: String? = null, val partOffsets: List<Long>? = null,
)

private suspend fun ApplicationCall.respondAttachment(file: File) {
    val content = LocalFileContent(file, ContentType.Application.OctetStream)
    response.header(HttpHeaders.CacheControl, "no-store")
    response.header(HttpHeaders.AcceptRanges, "bytes")
    val requested = request.header(HttpHeaders.Range)?.let(::parseRangesSpecifier)
    // Serve one range. A full response also lets clients restart on an unverified If-Range.
    if (requested == null || requested.ranges.size != 1 || request.header(HttpHeaders.IfRange) != null) {
        respond(content)
        return
    }
    val size = content.contentLength
    val range = requested.mergeToSingle(size)
    if (range == null) {
        response.header(HttpHeaders.ContentRange, "bytes */$size")
        respond(HttpStatusCode.RequestedRangeNotSatisfiable)
        return
    }
    response.header(HttpHeaders.ContentRange, "bytes ${range.first}-${range.last}/$size")
    respond(object : OutgoingContent.ReadChannelContent() {
        override val status = HttpStatusCode.PartialContent
        override val contentType = content.contentType
        override val contentLength = range.last - range.first + 1
        override fun readFrom() = content.readFrom(range)
    })
}

private enum class UploadRequest { STATUS, APPEND, PART }

private suspend fun ApplicationCall.resumeAttachment(store: AttachmentStore, userId: String, operation: UploadRequest) {
    response.header(HttpHeaders.CacheControl, "no-store")
    val append = operation != UploadRequest.STATUS
    val limit = if (append) "attachment_upload" else "attachment_upload_status"
    if (!RateLimiter.allow(limit, userId)) {
        respond(HttpStatusCode.TooManyRequests)
        return
    }
    val key = request.header(ATTACHMENT_IDEMPOTENCY_KEY_HEADER).orEmpty()
    val total = request.header("Upload-Length")?.toLongOrNull()
    if (!store.isValidId(key) || total == null || total <= 0) {
        respond(HttpStatusCode.BadRequest)
        return
    }
    if (total > AttachmentStore.MAX_BYTES) {
        respond(HttpStatusCode.PayloadTooLarge)
        return
    }
    val part = if (operation == UploadRequest.PART) request.header("Upload-Part")?.toIntOrNull() else null
    if (operation == UploadRequest.PART && (part !in 0..1 || total < 2)) {
        respond(HttpStatusCode.BadRequest)
        return
    }
    val offset = if (append) request.header("Upload-Offset")?.toLongOrNull() else null
    if (append) {
        val length = request.header(HttpHeaders.ContentLength)?.toLongOrNull()
        if (length == null) {
            respond(HttpStatusCode.LengthRequired)
            return
        }
        val partLength = when (part) {
            0 -> total / 2
            1 -> total - total / 2
            else -> total
        }
        if (offset == null || offset !in 0 until partLength || length != partLength - offset) {
            respond(HttpStatusCode.BadRequest)
            return
        }
        if (!RateLimiter.allowBytes("attachment_upload_bytes", userId, length.toInt())) {
            respond(HttpStatusCode.TooManyRequests)
            return
        }
    }
    val result = try {
        if (part != null) {
            store.appendPart(userId, key, total, part, requireNotNull(offset), receiveChannel())
            respond(HttpStatusCode.NoContent)
            return
        }
        val prefetch = !append && request.header("Upload-Prefetch") == "1"
        val parallel = !prefetch && !append && total >= 2 && request.header("Upload-Mode") == "parallel-2"
        store.resumeUpload(userId, key, total, offset, if (append) receiveChannel() else null, parallel, prefetch)
    } catch (_: AttachmentStore.ResumeConflict) {
        respond(HttpStatusCode.Conflict)
        return
    }
    result.prefetchId?.let {
        response.header("X-Attachment-Prefetch-Id", it)
        response.header("X-Attachment-Prefetch-Scope", store.idempotencyScope(userId, key))
    }
    if (result.published) Metrics.attachmentUploads.increment()
    respond(HttpStatusCode.OK, UploadPosition(result.offset, result.stored?.id, result.stored?.deleteToken, result.partOffsets))
}

/**
 * Sifreli ek yukleme ve indirme. Kimlik dogrulamasi zorunludur; kimlik
 * 256 bit rastgeledir ve yalniz uctan uca sifreli isaretciyle paylasilir.
 */
fun Route.attachmentRoutes(
    store: AttachmentStore,
    requireAuth: suspend (ApplicationCall) -> String?,
) {
    get("/api/v1/attachments/resume/status") {
        val userId = requireAuth(call) ?: return@get
        call.resumeAttachment(store, userId, UploadRequest.STATUS)
    }
    post("/api/v1/attachments/resume") {
        val userId = requireAuth(call) ?: return@post
        call.resumeAttachment(store, userId, UploadRequest.APPEND)
    }
    post("/api/v1/attachments/resume/part") {
        val userId = requireAuth(call) ?: return@post
        call.resumeAttachment(store, userId, UploadRequest.PART)
    }

    post("/api/v1/attachments") {
        val userId = requireAuth(call) ?: return@post
        val length = call.request.header(HttpHeaders.ContentLength)?.toLongOrNull()
        if (length == null || length <= 0) {
            call.respond(HttpStatusCode.LengthRequired, mapOf("error" to "length_required"))
            return@post
        }
        if (length > AttachmentStore.MAX_BYTES) {
            call.respond(HttpStatusCode.PayloadTooLarge, mapOf("error" to "attachment_too_large"))
            return@post
        }
        if (!RateLimiter.allow("attachment_upload", userId) ||
            !RateLimiter.allowBytes("attachment_upload_bytes", userId, length.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
        ) {
            call.respond(HttpStatusCode.TooManyRequests, mapOf("error" to "Rate limit asildi"))
            return@post
        }
        val idempotencyKey = call.request.header(ATTACHMENT_IDEMPOTENCY_KEY_HEADER)
            ?.trim()
            ?.takeIf(store::isValidId)
        val existing = idempotencyKey?.let { store.findIdempotent(userId, it) }
        if (existing != null) {
            val existingPath = store.file(existing.id)
            if (existingPath != null) {
                call.receiveChannel().discard(length)
                call.response.header(HttpHeaders.CacheControl, "no-store")
                call.respond(
                    HttpStatusCode.Created,
                    AttachmentUploadResponse(existing.id, store.expiresAt(existingPath), existing.deleteToken),
                )
                return@post
            }
        }
        val stored = try {
            val written = store.write(call.receiveChannel(), length)
            if (idempotencyKey != null) {
                store.rememberIdempotent(userId, idempotencyKey, written)
            } else {
                written
            }
        } catch (_: IllegalArgumentException) {
            call.respond(HttpStatusCode.BadRequest, mapOf("error" to "invalid_attachment"))
            return@post
        }
        val path = store.file(stored.id)
        if (path == null) {
            call.respond(HttpStatusCode.InternalServerError, mapOf("error" to "attachment_unavailable"))
            return@post
        }
        Metrics.attachmentUploads.increment()
        call.response.header(HttpHeaders.CacheControl, "no-store")
        call.respond(
            HttpStatusCode.Created,
            AttachmentUploadResponse(stored.id, store.expiresAt(path), stored.deleteToken),
        )
    }

    get("/api/v1/attachments/{id}/prefetch") {
        val userId = requireAuth(call) ?: return@get
        if (!RateLimiter.allow("attachment_prefetch", userId)) {
            call.respond(HttpStatusCode.TooManyRequests)
            return@get
        }
        val offset = call.request.header("X-Attachment-Offset")?.toLongOrNull()
        val scope = call.request.header("X-Attachment-Prefetch-Scope").orEmpty()
        val id = call.parameters["id"].orEmpty()
        if (offset == null || offset < 0 || !store.isValidId(id) || !store.isValidId(scope)) {
            call.respond(HttpStatusCode.BadRequest)
            return@get
        }
        call.response.header(HttpHeaders.CacheControl, "no-store")
        val range = withContext(Dispatchers.IO) { store.prefetchRange(scope, id, offset) }
        when {
            range == null -> call.respond(HttpStatusCode.NotFound)
            range.bytes.isEmpty() -> call.respond(HttpStatusCode.NoContent)
            else -> {
                call.response.header(HttpHeaders.ContentRange, "bytes $offset-${offset + range.bytes.size - 1}/${range.total}")
                call.respondBytes(range.bytes, ContentType.Application.OctetStream, HttpStatusCode.PartialContent)
            }
        }
    }

    get("/api/v1/attachments/{id}") {
        val userId = requireAuth(call) ?: return@get
        if (!RateLimiter.allow("attachment_download", userId)) {
            call.respond(HttpStatusCode.TooManyRequests, mapOf("error" to "Rate limit asildi"))
            return@get
        }
        val path = call.parameters["id"]?.let(store::file)
        if (path == null) {
            call.respond(HttpStatusCode.NotFound, mapOf("error" to "attachment_not_found"))
            return@get
        }
        call.respondAttachment(path.toFile())
    }

    // Jetonu bilen (isaretciyi cozebilen) her hesap silebilir; sunucu kimin
    // yukledigini bilmez. Yanlis jeton ile olmayan ek ayni 404'u alir.
    delete("/api/v1/attachments/{id}") {
        val userId = requireAuth(call) ?: return@delete
        if (!RateLimiter.allow("attachment_download", userId)) {
            call.respond(HttpStatusCode.TooManyRequests, mapOf("error" to "Rate limit asildi"))
            return@delete
        }
        val id = call.parameters["id"].orEmpty()
        val token = call.request.header(ATTACHMENT_DELETE_TOKEN_HEADER).orEmpty()
        if (!store.delete(id, token)) {
            call.respond(HttpStatusCode.NotFound, mapOf("error" to "attachment_not_found"))
            return@delete
        }
        call.respond(HttpStatusCode.NoContent)
    }
}
