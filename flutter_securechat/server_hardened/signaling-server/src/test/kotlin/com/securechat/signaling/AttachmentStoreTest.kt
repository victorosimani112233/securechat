package com.securechat.signaling

import io.ktor.utils.io.ByteChannel
import io.ktor.utils.io.ByteReadChannel
import io.ktor.utils.io.close
import io.ktor.utils.io.writeFully
import java.util.concurrent.TimeUnit
import java.nio.file.Files
import java.nio.file.attribute.FileTime
import java.nio.file.attribute.PosixFilePermissions
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Sifreli ek deposu: diske akitarak yazar, suresi dolani siler. */
class AttachmentStoreTest {
    private val directory = Files.createTempDirectory("attachments")
    private var clock = 1_000_000L
    private val store = AttachmentStore(directory, ttlMillis = 60_000L, maxBytes = 1024) { clock }

    @Test
    fun `a completed attachment can be downloaded on day fourteen and expires on day fifteen`() = runBlocking {
        val configured = AttachmentStore.fromEnvironment(mapOf("ATTACHMENT_DIR" to directory.toString()))
        val bytes = byteArrayOf(1, 2, 3)
        val id = configured.write(ByteReadChannel(bytes), bytes.size.toLong()).id
        val file = requireNotNull(configured.file(id))
        val created = Files.getLastModifiedTime(file).toMillis()
        assertEquals(created + TimeUnit.DAYS.toMillis(15), configured.expiresAt(file))
        Files.setLastModifiedTime(file, FileTime.fromMillis(created - TimeUnit.DAYS.toMillis(14)))
        assertArrayEquals(bytes, Files.readAllBytes(requireNotNull(configured.file(id))))
        Files.setLastModifiedTime(file, FileTime.fromMillis(created - TimeUnit.DAYS.toMillis(15)))
        assertNull(configured.file(id))
    }

    @Test
    fun `parallel writers retain independent offsets and publish one blob after restart`() = runBlocking {
        val key = "p".repeat(43)
        val bytes = ByteArray(1001) { (it % 251).toByte() }
        val total = bytes.size.toLong()
        val start = store.resumeUpload("sender", key, total, parallel = true)
        assertEquals(listOf(0L, 0L), start.partOffsets)
        val head = ByteChannel(autoFlush = true)
        val tail = ByteChannel(autoFlush = true)
        val a = async { runCatching { store.appendPart("sender", key, total, 0, 0, head) } }
        val b = async { runCatching { store.appendPart("sender", key, total, 1, 0, tail) } }
        val scope = store.idempotencyScope("sender", key)
        try {
            head.writeFully(bytes, 0, 77)
            tail.writeFully(bytes, 500, 401)
            withTimeout(5_000) {
                while (directory.resolve("$scope.resume-data").toFile().length() != 77L ||
                    directory.resolve("$scope.resume-tail").toFile().length() != 401L) delay(5)
            }
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.appendPart("sender", key, total, 1, 401, ByteReadChannel(bytes)) }
            }
            assertFalse(Files.list(directory).use { it.anyMatch { p -> p.toString().endsWith(".blob") } })
        } finally {
            head.close()
            tail.close()
        }
        assertTrue(a.await().exceptionOrNull() is AttachmentStore.ResumeConflict)
        assertTrue(b.await().exceptionOrNull() is AttachmentStore.ResumeConflict)
        val restarted = AttachmentStore(directory, ttlMillis = 60_000L)
        assertEquals(listOf(77L, 401L), restarted.resumeUpload("sender", key, total, parallel = true).partOffsets)
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { restarted.appendPart("other", key, total, 0, 77, ByteReadChannel(bytes)) }
        }
        restarted.appendPart("sender", key, total, 1, 401, ByteReadChannel(bytes.copyOfRange(901, 1001)))
        restarted.appendPart("sender", key, total, 0, 77, ByteReadChannel(bytes.copyOfRange(77, 500)))
        // Process stopped after appending only some of the tail during publication.
        directory.resolve("$scope.resume-data").toFile().appendBytes(bytes.copyOfRange(500, 653))
        val done = restarted.resumeUpload("sender", key, total, parallel = true)
        assertTrue(done.published)
        val stored = requireNotNull(done.stored)
        assertArrayEquals(bytes, Files.readAllBytes(restarted.file(stored.id)!!))
        val again = restarted.resumeUpload("sender", key, total)
        assertEquals(done.stored, again.stored)
        assertFalse(again.published)
        assertTrue(Files.list(directory).use { it.noneMatch { p -> p.fileName.toString().contains(".resume") } })
        assertTrue(restarted.delete(stored.id, stored.deleteToken))
    }

    @Test
    fun `legacy upload can finish a parallel reservation and an idle tail is purged`() = runBlocking {
        val key = "l".repeat(43)
        val bytes = ByteArray(100) { it.toByte() }
        store.resumeUpload("sender", key, 100, parallel = true)
        store.appendPart("sender", key, 100, 0, 0, ByteReadChannel(bytes.copyOf(50)))
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { store.appendPart("sender", key, 100, 1, 0, ByteReadChannel(bytes.copyOfRange(50, 73))) }
        }
        assertEquals(73L, store.resumeUpload("sender", key, 100).offset)
        val done = store.resumeUpload("sender", key, 100, 73, ByteReadChannel(bytes.copyOfRange(73, 100)))
        assertArrayEquals(bytes, Files.readAllBytes(store.file(done.stored!!.id)!!))
        val abandoned = "e".repeat(43)
        store.resumeUpload("sender", abandoned, 100, parallel = true)
        store.appendPart("sender", abandoned, 100, 1, 0, ByteReadChannel(bytes.copyOfRange(50, 100)))
        clock = System.currentTimeMillis() + 2 * 60 * 60 * 1000L
        store.purgeExpired()
        assertEquals(listOf(0L, 0L), store.resumeUpload("sender", abandoned, 100, parallel = true).partOffsets)
    }

    @Test
    fun `resume survives a disconnect and a restart and completed probe needs no body`() = runBlocking {
        val key = "a".repeat(43)
        val data = ByteArray(1000) { it.toByte() }
        val total = data.size.toLong()
        assertEquals(0L, store.resumeUpload("sender", key, total).offset)
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { store.resumeUpload("sender", key, total, 0, ByteReadChannel(data.copyOf(850))) }
        }
        val restarted = AttachmentStore(directory, ttlMillis = 60_000L)
        assertEquals(850L, restarted.resumeUpload("sender", key, total).offset)
        assertEquals(0L, restarted.resumeUpload("other", key, total).offset)
        assertFalse(Files.list(directory).use { it.anyMatch { p -> p.toString().endsWith(".blob") } })
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { restarted.resumeUpload("sender", key, total, 0, ByteReadChannel(data)) }
        }
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { restarted.resumeUpload("sender", key, total + 1) }
        }
        val uploaded = restarted.resumeUpload("sender", key, total, 850, ByteReadChannel(data.copyOfRange(850, 1000)))
        val stored = uploaded.stored!!
        assertArrayEquals(data, Files.readAllBytes(restarted.file(stored.id)!!))
        val after = AttachmentStore(directory, ttlMillis = 60_000L).resumeUpload("sender", key, total)
        assertEquals(stored, after.stored)
        assertFalse(after.published)
        assertEquals(0L, restarted.resumeUpload("other", key, total).offset)
        assertEquals(1L, Files.list(directory).use { it.filter { p -> p.toString().endsWith(".blob") }.count() })
    }

    @Test
    fun `status recovers the completed file if saving its receipt was interrupted`() = runBlocking {
        val key = "c".repeat(43)
        val bytes = ByteArray(100) { it.toByte() }
        val marker = directory.resolve(store.idempotencyScope("sender", key) + ".idemp")
        Files.createDirectory(marker)
        assertThrows(java.io.IOException::class.java) {
            runBlocking { store.resumeUpload("sender", key, 100, 0, ByteReadChannel(bytes)) }
        }
        Files.delete(marker)
        val restarted = AttachmentStore(directory, ttlMillis = 60_000L)
        val receipt = restarted.resumeUpload("sender", key, 100)
        assertEquals(100L, receipt.offset)
        val stored = receipt.stored!!
        assertArrayEquals(bytes, Files.readAllBytes(restarted.file(stored.id)!!))
        assertEquals(1L, Files.list(directory).use { it.filter { p -> p.toString().endsWith(".blob") }.count() })
        assertTrue(restarted.delete(stored.id, stored.deleteToken))
    }

    @Test
    fun `a concurrent retry cannot replace the active writer`() = runBlocking {
        val key = "r".repeat(43)
        val channel = ByteChannel(autoFlush = true)
        val bytes = ByteArray(100) { it.toByte() }
        val writer = async { store.resumeUpload("sender", key, 100, 0, channel) }
        try {
            channel.writeFully(bytes, 0, 40)
            val data = directory.resolve(store.idempotencyScope("sender", key) + ".resume-data")
            withTimeout(5_000) {
                while (!Files.exists(data) || Files.size(data) < 40) delay(5)
            }
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.resumeUpload("sender", key, 100) }
            }
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.resumeUpload("sender", key, 100, 40, ByteReadChannel(ByteArray(60))) }
            }
            channel.writeFully(bytes, 40, 60)
        } finally {
            channel.close()
        }
        val stored = writer.await().stored!!
        assertArrayEquals(bytes, Files.readAllBytes(store.file(stored.id)!!))
    }

    @Test
    fun `a reconnecting sender resumes an idle open writer from its saved bytes`() = runBlocking {
        val key = "w".repeat(43)
        val bytes = ByteArray(100) { it.toByte() }
        val abandoned = ByteChannel(autoFlush = true)
        val writer = async {
            runCatching { store.resumeUpload("sender", key, 100, 0, abandoned) }
        }
        try {
            abandoned.writeFully(bytes, 0, 40)
            val data = directory.resolve(store.idempotencyScope("sender", key) + ".resume-data")
            withTimeout(5_000) {
                while (!Files.exists(data) || Files.size(data) < 40) delay(5)
            }
            delay(3_200)
            assertEquals(0L, store.resumeUpload("other", key, 100).offset)
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.resumeUpload("sender", key, 101) }
            }
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.resumeUpload("sender", key, 100, 40, ByteReadChannel(ByteArray(60))) }
            }
            assertFalse(writer.isCompleted)
            // A slow connection may recover on its own. New bytes reset the idle window.
            abandoned.writeFully(bytes, 40, 10)
            withTimeout(5_000) {
                while (Files.size(data) < 50) delay(5)
            }
            assertThrows(AttachmentStore.ResumeConflict::class.java) {
                runBlocking { store.resumeUpload("sender", key, 100) }
            }
            delay(3_200)
            val position = withTimeout(2_000) { store.resumeUpload("sender", key, 100) }
            assertEquals(50L, position.offset)
            val receipt = store.resumeUpload("sender", key, 100, position.offset, ByteReadChannel(bytes.copyOfRange(50, 100)))
            assertTrue(withTimeout(2_000) { writer.await() }.exceptionOrNull() is AttachmentStore.ResumeConflict)
            assertTrue(runCatching { abandoned.writeFully(ByteArray(50)) }.isFailure)
            assertArrayEquals(bytes, Files.readAllBytes(store.file(receipt.stored!!.id)!!))
            assertEquals(receipt.stored, store.resumeUpload("sender", key, 100).stored)
        } finally {
            abandoned.close()
        }
    }

    @Test
    fun `an abandoned reservation expires and a late writer must restart`() = runBlocking {
        val key = "b".repeat(43)
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { store.resumeUpload("sender", key, 100, 0, ByteReadChannel(ByteArray(85))) }
        }
        Files.list(directory).use { entries ->
            entries.forEach { Files.setLastModifiedTime(it, FileTime.fromMillis(clock)) }
        }
        clock += 2 * 60 * 60 * 1000L
        assertTrue(store.purgeExpired() > 0)
        assertEquals(0L, store.resumeUpload("sender", key, 100).offset)
        assertEquals(0L, Files.list(directory).use { it.count() })
        assertThrows(AttachmentStore.ResumeConflict::class.java) {
            runBlocking { store.resumeUpload("sender", key, 100, 85, ByteReadChannel(ByteArray(15))) }
        }
        Unit
    }

    @Test
    fun `an upload is stored under an unguessable id and read back`() = runBlocking {
        val bytes = ByteArray(700) { (it % 251).toByte() }
        val id = store.write(ByteReadChannel(bytes), bytes.size.toLong()).id

        assertTrue(store.isValidId(id))
        assertEquals(43, id.length)
        val path = store.file(id)
        assertNotNull(path)
        assertArrayEquals(bytes, Files.readAllBytes(path!!))
    }

    @Test
    fun `a body that does not match its declared size leaves nothing behind`() {
        val bytes = ByteArray(100)
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { store.write(ByteReadChannel(bytes), 200) }
        }
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { store.write(ByteReadChannel(bytes), 50) }
        }
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { store.write(ByteReadChannel(ByteArray(2000)), 2000) }
        }
        assertEquals(0, Files.list(directory).use { it.count() })
    }

    @Test
    fun `an expired attachment is gone and purged`() = runBlocking {
        val id = store.write(ByteReadChannel(ByteArray(10)), 10).id
        val path = store.file(id)!!
        Files.setLastModifiedTime(path, FileTime.fromMillis(clock))
        clock += 59_000
        assertNotNull(store.file(id))
        clock += 2_000
        assertNull(store.file(id))
        assertFalse(Files.exists(path))

        val other = store.write(ByteReadChannel(ByteArray(10)), 10).id
        Files.setLastModifiedTime(store.file(other)!!, FileTime.fromMillis(clock - 120_000))
        val partial = directory.resolve("${"a".repeat(43)}.part")
        Files.write(partial, ByteArray(3))
        Files.setLastModifiedTime(partial, FileTime.fromMillis(clock - 2 * 60 * 60 * 1000L))
        assertEquals(2, store.purgeExpired())
    }

    @Test
    fun `only the delete token removes an attachment early`() = runBlocking {
        val stored = store.write(ByteReadChannel(ByteArray(10)), 10)
        val other = store.write(ByteReadChannel(ByteArray(10)), 10)

        // Sunucu jetonun kendisini degil yalniz ozetini tutar.
        val owner = Files.readAllBytes(directory.resolve("${stored.id}.owner"))
        assertFalse(owner.contentEquals(stored.deleteToken.toByteArray()))

        assertFalse(store.delete(stored.id, other.deleteToken))
        assertFalse(store.delete(stored.id, "not a token"))
        assertNotNull(store.file(stored.id))

        assertTrue(store.delete(stored.id, stored.deleteToken))
        assertNull(store.file(stored.id))
        assertFalse(Files.exists(directory.resolve("${stored.id}.owner")))
        // Ikinci silme ayni yaniti alir; diger ek etkilenmez.
        assertFalse(store.delete(stored.id, stored.deleteToken))
        assertNotNull(store.file(other.id))
    }

    @Test
    fun `only well formed ids are looked up`() {
        assertNull(store.file("../../etc/passwd"))
        assertNull(store.file("short"))
        assertNull(store.file("a".repeat(43)))
        assertFalse(store.isValidId("a/" + "b".repeat(41)))
    }

    @Test
    fun `idempotent upload returns the first attachment and removes concurrent duplicate`() = runBlocking {
        val key = "k".repeat(43)
        val first = store.write(ByteReadChannel(ByteArray(32)), 32)
        assertEquals(first, store.rememberIdempotent("user-1", key, first))
        assertEquals(first, store.findIdempotent("user-1", key))

        // Different user with the same key does not collide.
        assertNull(store.findIdempotent("user-2", key))

        // A concurrent duplicate write for the same scope is discarded in favor of first.
        val duplicate = store.write(ByteReadChannel(ByteArray(32)), 32)
        assertEquals(first, store.rememberIdempotent("user-1", key, duplicate))
        assertNull(store.file(duplicate.id))
        assertNotNull(store.file(first.id))
    }

    @Test
    fun `idempotent upload survives server restart on the same directory without storing plaintext token`() = runBlocking {
        val key = "r".repeat(43)
        val first = store.write(ByteReadChannel(ByteArray(48)), 48)
        assertEquals(first, store.rememberIdempotent("user-restart", key, first))

        // Plaintext deleteToken and raw userId must never appear in the persisted marker.
        val scope = store.idempotencyScope("user-restart", key)
        val markerPath = directory.resolve("$scope.idemp")
        assertTrue(Files.isRegularFile(markerPath))
        val markerText = Files.readString(markerPath, Charsets.US_ASCII)
        assertFalse(markerText.contains(first.deleteToken))
        assertFalse(markerText.contains("user-restart"))

        // Reopen a brand-new AttachmentStore on the same directory (simulating server restart).
        val restarted = AttachmentStore(directory, ttlMillis = 60_000L, maxBytes = 1024) { clock }
        assertEquals(first, restarted.findIdempotent("user-restart", key))
        assertNull(restarted.findIdempotent("other-user", key))

        // A retry writing a duplicate after restart converges onto the original attachment.
        val duplicate = restarted.write(ByteReadChannel(ByteArray(48)), 48)
        assertEquals(first, restarted.rememberIdempotent("user-restart", key, duplicate))
        assertNull(restarted.file(duplicate.id))
        assertNotNull(restarted.file(first.id))

        // Once expired, purgeExpired removes both the blob and its stale .idemp marker.
        Files.setLastModifiedTime(restarted.file(first.id)!!, FileTime.fromMillis(clock - 120_000))
        assertTrue(restarted.purgeExpired() >= 2)
        assertFalse(Files.exists(markerPath))
        assertNull(restarted.findIdempotent("user-restart", key))
    }

    @Test
    fun `transient unreadable owner file does not delete persisted idempotency mapping`() = runBlocking {
        val key = "u".repeat(43)
        val first = store.write(ByteReadChannel(ByteArray(32)), 32)
        assertEquals(first, store.rememberIdempotent("user-owner-io", key, first))

        val scope = store.idempotencyScope("user-owner-io", key)
        val markerPath = directory.resolve("$scope.idemp")
        val ownerPath = directory.resolve("${first.id}.owner")
        assertTrue(Files.isRegularFile(markerPath))

        // Simulate a transient read error on `.owner` after restart.
        Files.setPosixFilePermissions(ownerPath, PosixFilePermissions.fromString("---------"))
        try {
            val restarted = AttachmentStore(directory, ttlMillis = 60_000L, maxBytes = 1024) { clock }
            assertNull(restarted.findIdempotent("user-owner-io", key))
            // Marker must be preserved so recovery works once `.owner` is readable again.
            assertTrue(Files.isRegularFile(markerPath))
        } finally {
            Files.setPosixFilePermissions(ownerPath, PosixFilePermissions.fromString("rw-------"))
        }

        val recovered = AttachmentStore(directory, ttlMillis = 60_000L, maxBytes = 1024) { clock }
        assertEquals(first, recovered.findIdempotent("user-owner-io", key))
    }
}
