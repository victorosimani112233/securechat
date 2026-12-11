package com.securechat.signaling

import io.ktor.utils.io.ByteReadChannel
import io.ktor.utils.io.core.isEmpty
import io.ktor.utils.io.core.readBytes
import io.ktor.utils.io.readAvailable
import io.ktor.utils.io.readRemaining
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.PosixFilePermissions
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.slf4j.LoggerFactory

private val attachmentLog = LoggerFactory.getLogger("AttachmentStore")

/**
 * Istemcide sifrelenmis ek dosyalari (fotograf, video, belge).
 *
 * Onceki yol dosyayi 128 KB'lik parcalara bolup her parcayi her aliciya
 * ayri sifreleyerek WebSocket'ten gonderiyordu: dosya telde ~1,8 kat
 * buyuyordu, grupta uye sayisi kadar tekrarlaniyordu ve cevrimdisi aliciya
 * giden parcalar sunucuda yalniz 5 dakika tutuluyordu. Artik istemci dosyayi
 * rastgele bir anahtarla BIR KEZ sifreler ve buraya yukler; alicilara yalniz
 * uctan uca sifreli kucuk bir isaretci (kimlik, anahtar, ozet) gider.
 *
 * Sunucu yalniz sifreli baytlari ve rastgele 256 bitlik kimligi gorur; ad,
 * tur, anahtar ve alicilar sifreli isaretcidedir. Dosyalar [ttlMillis] sonra
 * silinir.
 *
 * Erken silme icin her yukleme tek bir silme jetonu alir. Sunucu jetonun
 * yalniz SHA-256 ozetini tutar; yukleyen hesap kaydedilmez. Jeton uctan uca
 * sifreli isaretciyle alicinin eline gecer, alici eki indirip dogrulayinca
 * siler ve dosya TTL dolmadan diskten kalkar.
 */
class AttachmentStore(
    private val directory: Path,
    private val ttlMillis: Long,
    private val maxBytes: Long = MAX_BYTES,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val random = SecureRandom()
    private val idempotencyLock = Any()
    private data class IdempotentUpload(val stored: Stored, val createdAt: Long)
    private val idempotentUploads = ConcurrentHashMap<String, IdempotentUpload>()

    init {
        Files.createDirectories(directory)
        runCatching {
            Files.setPosixFilePermissions(directory, PosixFilePermissions.fromString("rwx------"))
        }
    }

    fun isValidId(id: String): Boolean = ID_PATTERN.matches(id)

    /** Yuklenen ekin kimligi ve tek seferlik silme jetonu. */
    data class Stored(val id: String, val deleteToken: String)

    /** Kullanici kimligini diske/bellege acik yazmadan idempotency kapsami uretir. */
    fun idempotencyScope(userId: String, idempotencyKey: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$userId\u0000$idempotencyKey".toByteArray(Charsets.UTF_8))
        return Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
    }

    /** Ayni idempotency anahtariyla daha once yuklenmis ve hala gecerli ek. */
    fun findIdempotent(userId: String, idempotencyKey: String): Stored? {
        val scope = idempotencyScope(userId, idempotencyKey)
        val cached = idempotentUploads[scope]
        if (cached != null) {
            if (file(cached.stored.id) != null) return cached.stored
            idempotentUploads.remove(scope, cached)
            runCatching { Files.deleteIfExists(idempotencyFile(scope)) }
            return null
        }
        val persisted = readIdempotentFromDisk(scope, userId, idempotencyKey) ?: return null
        idempotentUploads.putIfAbsent(scope, IdempotentUpload(persisted, now()))
        return persisted
    }

    /**
     * Yuklemeyi idempotency anahtariyla kalici olarak iliskilendirir.
     * Sunucu yeniden baslasa da ayni anahtar ilk eki doner; eszamanli bir
     * tekrar daha once kazandiysa yeni yedek kopya silinir.
     */
    fun rememberIdempotent(userId: String, idempotencyKey: String, stored: Stored): Stored {
        val scope = idempotencyScope(userId, idempotencyKey)
        return synchronized(idempotencyLock) {
            val existing = findIdempotent(userId, idempotencyKey)
            if (existing != null) {
                if (existing.id != stored.id) {
                    delete(stored.id, stored.deleteToken)
                }
                return@synchronized existing
            }
            writeIdempotentToDisk(scope, userId, idempotencyKey, stored)
            idempotentUploads[scope] = IdempotentUpload(stored, now())
            stored
        }
    }

    /**
     * Govdeyi diske akitarak yazar; tam [declaredLength] bayt gelmezse ya da
     * sinir asilirsa yarim dosya silinir ve [IllegalArgumentException] atilir.
     */
    suspend fun write(body: ByteReadChannel, declaredLength: Long): Stored {
        require(declaredLength in 1..maxBytes) { "Invalid attachment size" }
        val id = newId()
        val deleteToken = newId()
        val partial = directory.resolve("$id.part")
        try {
            var written = 0L
            withContext(Dispatchers.IO) {
                Files.newOutputStream(
                    partial,
                    StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE,
                ).use { output ->
                    while (true) {
                        val packet = body.readRemaining(CHUNK_BYTES)
                        if (packet.isEmpty) break
                        val bytes = packet.readBytes()
                        written += bytes.size
                        require(written <= declaredLength) { "Attachment exceeds its declared size" }
                        output.write(bytes)
                    }
                }
                require(written == declaredLength) { "Attachment is shorter than declared" }
                Files.write(
                    directory.resolve("$id.owner"),
                    tokenDigest(deleteToken),
                    StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE,
                )
                Files.move(
                    partial,
                    directory.resolve("$id.blob"),
                    StandardCopyOption.ATOMIC_MOVE,
                )
            }
            return Stored(id, deleteToken)
        } catch (error: Throwable) {
            runCatching { Files.deleteIfExists(partial) }
            runCatching { Files.deleteIfExists(directory.resolve("$id.owner")) }
            throw error
        }
    }

    private val activeResumes = ConcurrentHashMap<String, ResumeReservation>()
    class ResumeConflict : Exception()
    data class ResumeResult(
        val offset: Long,
        val stored: Stored? = null,
        val published: Boolean = false,
        val partOffsets: List<Long>? = null,
        val prefetchId: String? = null,
    )

    private class ResumeReservation(private val total: Long? = null) {
        val released = CompletableDeferred<Unit>()
        private var waitingBody: ByteReadChannel? = null
        private var waitStartedNanos = 0L

        suspend fun read(body: ByteReadChannel, buffer: ByteArray, length: Int): Int {
            if (body.availableForRead > 0) return body.readAvailable(buffer, 0, length)
            synchronized(this) {
                waitingBody = body
                waitStartedNanos = System.nanoTime()
            }
            return try {
                body.readAvailable(buffer, 0, length)
            } finally {
                synchronized(this) { waitingBody = null }
            }
        }

        @Synchronized
        fun interruptIdleRead(expectedTotal: Long): Boolean {
            val body = waitingBody ?: return false
            if (total != expectedTotal || System.nanoTime() - waitStartedNanos < RESUME_IDLE_NANOS) return false
            if (body.availableForRead > 0) return false
            body.cancel(ResumeConflict())
            return true
        }
    }

    private suspend fun <T> withReservation(
        scope: String, total: Long, probe: Boolean, action: suspend (ResumeReservation) -> T,
    ): T {
        val reservation = ResumeReservation(total)
        val previous = activeResumes.putIfAbsent(scope, reservation)
        if (previous != null) {
            // Only a status probe for the same sender, key and length may interrupt
            // a stalled body read. Wait for the old output stream to close before
            // reading the checkpoint. A POST must still match that exact offset.
            if (!probe || !previous.interruptIdleRead(total)) throw ResumeConflict()
            withTimeoutOrNull(RESUME_RELEASE_WAIT_MILLIS) { previous.released.await() }
            if (activeResumes.putIfAbsent(scope, reservation) != null) throw ResumeConflict()
        }
        try {
            return action(reservation)
        } finally {
            activeResumes.remove(scope, reservation)
            reservation.released.complete(Unit)
        }
    }

    suspend fun resumeUpload(
        userId: String,
        key: String,
        total: Long,
        offset: Long? = null,
        body: ByteReadChannel? = null,
        parallel: Boolean = false,
        prefetch: Boolean = false,
    ): ResumeResult = withContext(Dispatchers.IO) {
        require(isValidId(key) && total in 1..maxBytes)
        require((offset == null && body == null) || (offset != null && offset in 0 until total && body != null))
        require(!parallel || (offset == null && total >= 2))
        require(!prefetch || (offset == null && !parallel))
        val scope = idempotencyScope(userId, key)
        // Publication, a serial write and status all require a stable view of both parts.
        withReservation(scope, total, offset == null) { writer ->
            withReservation("$scope:tail", total, offset == null) {
                resumeLocked(scope, userId, key, total, offset, body, parallel, prefetch, writer)
            }
        }
    }

    private suspend fun resumeLocked(
        scope: String, userId: String, key: String, total: Long, offset: Long?,
        body: ByteReadChannel?, parallel: Boolean, prefetch: Boolean, reservation: ResumeReservation,
    ): ResumeResult {
        val state = directory.resolve("$scope.resume")
        val data = directory.resolve("$scope.resume-data")
        findIdempotent(userId, key)?.let { stored ->
            val path = file(stored.id) ?: throw ResumeConflict()
            if (Files.size(path) != total) throw ResumeConflict()
            clearResume(scope)
            return ResumeResult(total, stored)
        }
        expireResume(scope)
        if (!Files.exists(state)) {
            if (offset == null && !parallel && !prefetch) return ResumeResult(0)
            if (offset != null && offset != 0L) throw ResumeConflict()
            // An orphaned prefix without its reservation cannot be attributed to this file.
            clearResume(scope)
            val id = newId()
            val token = sealDeleteToken(scope, id, userId, key, newId())
            // Install the reservation before accepting any ciphertext.
            val tmp = directory.resolve("$scope.resume-init")
            Files.writeString(tmp, "$total\n$id\n$token")
            Files.move(tmp, state, StandardCopyOption.ATOMIC_MOVE)
        }
        val lines = Files.readAllLines(state, Charsets.US_ASCII)
        if (lines.size != 3 || !isValidId(lines[1])) throw IOException("Invalid upload reservation")
        if (lines[0].toLongOrNull() != total) throw ResumeConflict()
        val id = lines[1]
        val token = openDeleteToken(scope, id, userId, key, lines[2])
            ?: throw IOException("Invalid upload reservation")
        // If publication was interrupted after the atomic rename, finish its
        // idempotency record without reading or uploading the ciphertext again.
        val complete = directory.resolve("$id.blob")
        if (!Files.exists(complete)) {
            var received = sizeOrZero(data)
            val split = total / 2
            val tail = directory.resolve("$scope.resume-tail")
            val tailBytes = sizeOrZero(tail)
            if (received > total || tailBytes > total - split) throw IOException("Invalid stored upload length")
            if (parallel && received <= split && (received < split || tailBytes < total - split)) {
                return ResumeResult(received, partOffsets = listOf(received, tailBytes))
            }
            if (received >= split && received < split + tailBytes) {
                // A crash during the join leaves a contiguous prefix. Append only the still missing tail.
                Files.newInputStream(tail).use { input ->
                    input.skipNBytes(received - split)
                    Files.newOutputStream(data, StandardOpenOption.APPEND).use { output -> input.copyTo(output) }
                }
                received = split + tailBytes
            }
            if (received < total) {
                if (offset == null) return ResumeResult(received, prefetchId = id.takeIf { prefetch })
                if (received != offset) throw ResumeConflict()
                appendSuffix(data, requireNotNull(body), total - received, reservation)
            }
            Files.write(directory.resolve("$id.owner"), tokenDigest(token))
            Files.move(data, complete, StandardCopyOption.ATOMIC_MOVE)
        }
        if (Files.size(complete) != total) throw IOException("Invalid completed upload length")
        val stored = rememberIdempotent(userId, key, Stored(id, token))
        clearResume(scope)
        return ResumeResult(total, stored, published = true)
    }

    /** Each part advances its own durable prefix; the status request publishes the finished blob. */
    suspend fun appendPart(userId: String, key: String, total: Long, part: Int, offset: Long, body: ByteReadChannel) {
        require(isValidId(key) && total in 2..maxBytes && part in 0..1)
        val length = if (part == 0) total / 2 else total - total / 2
        require(offset in 0 until length)
        val scope = idempotencyScope(userId, key)
        val tail = part == 1
        withContext(Dispatchers.IO) {
            withReservation(if (tail) "$scope:tail" else scope, total, false) { writer ->
                val state = directory.resolve("$scope.resume")
                if (!Files.exists(state) || resumeExpired(scope) ||
                    Files.newBufferedReader(state).use { it.readLine() } != total.toString()) {
                    throw ResumeConflict()
                }
                val data = directory.resolve(if (tail) "$scope.resume-tail" else "$scope.resume-data")
                if (sizeOrZero(data) != offset) throw ResumeConflict()
                appendSuffix(data, body, length - offset, writer)
            }
        }
    }

    data class PrefetchRange(val total: Long, val bytes: ByteArray)

    /** Read only an immutable prefix. The upload key and delete token stay with the sender. */
    fun prefetchRange(scope: String, id: String, offset: Long): PrefetchRange? {
        if (!isValidId(scope) || !isValidId(id) || offset !in 0 until maxBytes) return null
        val state = directory.resolve("$scope.resume")
        val data = directory.resolve("$scope.resume-data")
        try {
            // Open first and then validate the reservation. An expired/reused scope
            // cannot substitute a different inode for an already validated one.
            val channel = try {
                FileChannel.open(data, StandardOpenOption.READ)
            } catch (_: NoSuchFileException) {
                null
            }
            channel.use {
                val lines = Files.readAllLines(state, Charsets.US_ASCII)
                val total = lines.firstOrNull()?.toLongOrNull() ?: return null
                if (lines.getOrNull(1) != id || total !in 1..maxBytes || offset >= total || resumeExpired(scope)) return null
                val count = minOf(PREFETCH_BLOCK_BYTES, total - offset).toInt()
                if (it == null || it.size() < offset + count) return PrefetchRange(total, byteArrayOf())
                val bytes = ByteArray(count)
                val buffer = ByteBuffer.wrap(bytes)
                while (buffer.hasRemaining()) {
                    if (it.read(buffer, offset + buffer.position()) <= 0) return null
                }
                return PrefetchRange(total, bytes)
            }
        } catch (_: NoSuchFileException) {
            // Published, expired or purged while being inspected. The final GET
            // resolves the immutable blob through its normal bearer ID.
            return null
        }
    }

    private fun sizeOrZero(path: Path): Long = if (Files.exists(path)) Files.size(path) else 0L

    private suspend fun appendSuffix(path: Path, body: ByteReadChannel, length: Long, reservation: ResumeReservation) {
        val buffer = ByteArray(CHUNK_BYTES.toInt())
        var remaining = length
        Files.newOutputStream(path, StandardOpenOption.CREATE, StandardOpenOption.APPEND).use { output ->
            while (remaining > 0) {
                val count = reservation.read(body, buffer, minOf(buffer.size.toLong(), remaining).toInt())
                if (count < 0) throw ResumeConflict()
                output.write(buffer, 0, count)
                remaining -= count
            }
        }
    }

    private fun clearResume(scope: String) {
        // Metadata is removed last so interrupted cleanup can be retried.
        for (suffix in RESUME_SUFFIXES) {
            Files.deleteIfExists(directory.resolve(scope + suffix))
        }
    }

    private fun resumeExpired(scope: String): Boolean {
        val latest = RESUME_SUFFIXES.mapNotNull { suffix ->
            try {
                Files.getLastModifiedTime(directory.resolve(scope + suffix)).toMillis()
            } catch (_: NoSuchFileException) {
                null
            }
        }.maxOrNull() ?: return false
        return now() - latest > PARTIAL_TTL_MILLIS
    }

    private fun expireResume(scope: String): Boolean {
        if (!resumeExpired(scope)) return false
        clearResume(scope)
        return true
    }

    /** Sureli ve var olan ekin yolu; yoksa ya da suresi dolduysa null. */
    fun file(id: String): Path? {
        if (!isValidId(id)) return null
        val path = directory.resolve("$id.blob")
        if (!Files.isRegularFile(path)) return null
        if (expired(path)) {
            runCatching { Files.deleteIfExists(path) }
            runCatching { Files.deleteIfExists(directory.resolve("$id.owner")) }
            return null
        }
        return path
    }

    /**
     * Jeton dogruysa eki siler. Yanlis jeton ile olmayan ek ayirt edilmez;
     * ikisi de `false` doner.
     */
    fun delete(id: String, deleteToken: String): Boolean {
        if (!isValidId(id) || !isValidId(deleteToken)) return false
        val owner = directory.resolve("$id.owner")
        val stored = runCatching { Files.readAllBytes(owner) }.getOrNull() ?: return false
        if (!MessageDigest.isEqual(stored, tokenDigest(deleteToken))) return false
        val removed = runCatching { Files.deleteIfExists(directory.resolve("$id.blob")) }
            .getOrDefault(false)
        runCatching { Files.deleteIfExists(owner) }
        return removed
    }

    /** Suresi dolan ekleri ve yarim kalan yuklemeleri siler. */
    fun purgeExpired(): Int {
        var removed = 0
        Files.newDirectoryStream(directory).use { entries ->
            for (path in entries) {
                val name = path.fileName.toString()
                val scope = name.substringBefore(".resume")
                if (scope != name && isValidId(scope)) {
                    val reservation = ResumeReservation()
                    if (activeResumes.putIfAbsent(scope, reservation) == null) {
                        try {
                            val tail = "$scope:tail"
                            if (activeResumes.putIfAbsent(tail, reservation) == null) {
                                try {
                                    if (expireResume(scope)) removed++
                                } finally {
                                    activeResumes.remove(tail, reservation)
                                }
                            }
                        } finally {
                            activeResumes.remove(scope, reservation)
                        }
                    }
                    continue
                }
                val stale = when {
                    name.endsWith(".blob") -> expired(path)
                    name.endsWith(".part") ->
                        now() - Files.getLastModifiedTime(path).toMillis() > PARTIAL_TTL_MILLIS
                    // Eki silinmis ya da hic tamamlanmamis jeton ozeti.
                    name.endsWith(".owner") ->
                        !Files.exists(directory.resolve(name.removeSuffix(".owner") + ".blob")) &&
                            now() - Files.getLastModifiedTime(path).toMillis() > PARTIAL_TTL_MILLIS
                    name.endsWith(".idemp") -> isStaleIdempotencyMarker(path)
                    name.endsWith(".idemp.tmp") ->
                        now() - Files.getLastModifiedTime(path).toMillis() > PARTIAL_TTL_MILLIS
                    else -> false
                }
                if (stale && runCatching { Files.deleteIfExists(path) }.getOrDefault(false)) removed++
            }
        }
        idempotentUploads.entries.removeIf { (_, entry) -> file(entry.stored.id) == null }
        if (removed > 0) attachmentLog.info("[Attachment] Expired attachments removed: {}", removed)
        return removed
    }

    fun expiresAt(path: Path): Long = Files.getLastModifiedTime(path).toMillis() + ttlMillis

    private fun expired(path: Path): Boolean = now() >= expiresAt(path)

    private fun tokenDigest(token: String): ByteArray =
        MessageDigest.getInstance("SHA-256").digest(token.toByteArray(Charsets.US_ASCII))

    private fun idempotencyFile(scope: String): Path = directory.resolve("$scope.idemp")

    private fun idempotencySealKey(userId: String, idempotencyKey: String): SecretKeySpec {
        val keyBytes = MessageDigest.getInstance("SHA-256")
            .digest("idemp-seal\u0000$userId\u0000$idempotencyKey".toByteArray(Charsets.UTF_8))
        return SecretKeySpec(keyBytes, "AES")
    }

    private fun sealDeleteToken(
        scope: String,
        id: String,
        userId: String,
        idempotencyKey: String,
        deleteToken: String,
    ): String {
        val iv = ByteArray(GCM_IV_BYTES).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            idempotencySealKey(userId, idempotencyKey),
            GCMParameterSpec(GCM_TAG_BITS, iv),
        )
        cipher.updateAAD("$scope\u0000$id".toByteArray(Charsets.US_ASCII))
        val ciphertext = cipher.doFinal(deleteToken.toByteArray(Charsets.US_ASCII))
        return Base64.getUrlEncoder().withoutPadding().encodeToString(iv + ciphertext)
    }

    private fun openDeleteToken(
        scope: String,
        id: String,
        userId: String,
        idempotencyKey: String,
        sealed: String,
    ): String? {
        val raw = runCatching { Base64.getUrlDecoder().decode(sealed) }.getOrNull() ?: return null
        if (raw.size <= GCM_IV_BYTES + GCM_TAG_BYTES) return null
        val iv = raw.copyOfRange(0, GCM_IV_BYTES)
        val ciphertext = raw.copyOfRange(GCM_IV_BYTES, raw.size)
        val plain = runCatching {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                idempotencySealKey(userId, idempotencyKey),
                GCMParameterSpec(GCM_TAG_BITS, iv),
            )
            cipher.updateAAD("$scope\u0000$id".toByteArray(Charsets.US_ASCII))
            cipher.doFinal(ciphertext)
        }.getOrNull() ?: return null
        val token = String(plain, Charsets.US_ASCII)
        return token.takeIf(::isValidId)
    }

    private fun readIdempotentFromDisk(scope: String, userId: String, idempotencyKey: String): Stored? {
        val path = idempotencyFile(scope)
        if (!Files.isRegularFile(path)) return null
        val lines = try {
            Files.readAllLines(path, Charsets.US_ASCII)
        } catch (_: NoSuchFileException) {
            return null
        } catch (_: IOException) {
            // Gecici okuma hatasinda mevcut idempotency kaydi silinmez.
            return null
        }
        if (lines.size < 2) {
            runCatching { Files.deleteIfExists(path) }
            return null
        }
        val id = lines[0]
        if (!isValidId(id) || file(id) == null) {
            runCatching { Files.deleteIfExists(path) }
            return null
        }
        val deleteToken = openDeleteToken(scope, id, userId, idempotencyKey, lines[1])
        if (deleteToken == null) {
            runCatching { Files.deleteIfExists(path) }
            return null
        }
        val ownerPath = directory.resolve("$id.owner")
        val owner = try {
            Files.readAllBytes(ownerPath)
        } catch (_: NoSuchFileException) {
            runCatching { Files.deleteIfExists(path) }
            return null
        } catch (_: IOException) {
            // .owner gecici olarak okunamiyorsa idempotency kaydi korunur.
            return null
        }
        if (!MessageDigest.isEqual(owner, tokenDigest(deleteToken))) {
            runCatching { Files.deleteIfExists(path) }
            return null
        }
        return Stored(id, deleteToken)
    }

    private fun writeIdempotentToDisk(
        scope: String,
        userId: String,
        idempotencyKey: String,
        stored: Stored,
    ) {
        val sealedToken = sealDeleteToken(scope, stored.id, userId, idempotencyKey, stored.deleteToken)
        val content = "${stored.id}\n$sealedToken\n".toByteArray(Charsets.US_ASCII)
        val temp = directory.resolve("$scope.${newId()}.idemp.tmp")
        val target = idempotencyFile(scope)
        try {
            Files.write(temp, content, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)
            try {
                Files.move(
                    temp,
                    target,
                    StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING,
                )
            } catch (_: AtomicMoveNotSupportedException) {
                Files.move(temp, target, StandardCopyOption.REPLACE_EXISTING)
            }
        } catch (error: Throwable) {
            runCatching { Files.deleteIfExists(temp) }
            throw error
        }
    }

    private fun isStaleIdempotencyMarker(path: Path): Boolean {
        val id = try {
            Files.newBufferedReader(path, Charsets.US_ASCII).use { it.readLine() }
        } catch (_: NoSuchFileException) {
            return false
        } catch (_: IOException) {
            return false
        }
        if (id == null || !isValidId(id)) return true
        val blob = directory.resolve("$id.blob")
        return !Files.isRegularFile(blob) || expired(blob)
    }

    private fun newId(): String {
        val bytes = ByteArray(32).also(random::nextBytes)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }

    companion object {
        /** 100 MB dosya + parcali AEAD ek yuku icin pay. */
        const val MAX_BYTES = 110L * 1024 * 1024
        private const val CHUNK_BYTES = 64L * 1024
        private val RESUME_IDLE_NANOS = TimeUnit.SECONDS.toNanos(3)
        private const val RESUME_RELEASE_WAIT_MILLIS = 1_000L
        private const val PREFETCH_BLOCK_BYTES = 1024L * 1024
        private val RESUME_SUFFIXES = listOf(".resume-data", ".resume-tail", ".resume-init", ".resume")
        private const val PARTIAL_TTL_MILLIS = 60 * 60 * 1000L
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BYTES = 16
        private const val GCM_TAG_BITS = 128
        private val ID_PATTERN = Regex("^[A-Za-z0-9_-]{43}$")

        /** Ortamdan: `ATTACHMENT_DIR`, `ATTACHMENT_TTL_HOURS` (1..720, varsayilan 360). */
        fun fromEnvironment(environment: Map<String, String> = System.getenv()): AttachmentStore {
            val hours = environment["ATTACHMENT_TTL_HOURS"]?.let { raw ->
                val value = raw.toLongOrNull() ?: error("ATTACHMENT_TTL_HOURS must be an integer")
                require(value in 1L..720L) { "ATTACHMENT_TTL_HOURS must be in 1..720" }
                value
            } ?: TimeUnit.SECONDS.toHours(DELIVERY_RETENTION_SECONDS)
            val dir = environment["ATTACHMENT_DIR"]?.takeIf { it.isNotBlank() } ?: "data/attachments"
            return AttachmentStore(Paths.get(dir).toAbsolutePath(), hours * 60 * 60 * 1000L)
        }
    }
}
