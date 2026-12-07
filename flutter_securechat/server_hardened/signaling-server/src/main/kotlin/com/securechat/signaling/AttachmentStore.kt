package com.securechat.signaling

import io.ktor.utils.io.ByteReadChannel
import io.ktor.utils.io.core.isEmpty
import io.ktor.utils.io.core.readBytes
import io.ktor.utils.io.readRemaining
import java.io.IOException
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
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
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
        private const val PARTIAL_TTL_MILLIS = 60 * 60 * 1000L
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BYTES = 16
        private const val GCM_TAG_BITS = 128
        private val ID_PATTERN = Regex("^[A-Za-z0-9_-]{43}$")

        /** Ortamdan: `ATTACHMENT_DIR`, `ATTACHMENT_TTL_HOURS` (1..720, varsayilan 168). */
        fun fromEnvironment(environment: Map<String, String> = System.getenv()): AttachmentStore {
            val hours = environment["ATTACHMENT_TTL_HOURS"]?.let { raw ->
                val value = raw.toLongOrNull() ?: error("ATTACHMENT_TTL_HOURS must be an integer")
                require(value in 1L..720L) { "ATTACHMENT_TTL_HOURS must be in 1..720" }
                value
            } ?: 168L
            val dir = environment["ATTACHMENT_DIR"]?.takeIf { it.isNotBlank() } ?: "data/attachments"
            return AttachmentStore(Paths.get(dir).toAbsolutePath(), hours * 60 * 60 * 1000L)
        }
    }
}
