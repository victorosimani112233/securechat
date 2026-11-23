package com.securechat.signaling

import com.securechat.signaling.db.Database
import java.sql.Connection
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import org.slf4j.LoggerFactory

private val log = LoggerFactory.getLogger("ApnsVoipTokenStore")

/**
 * APNs VoIP cihaz token'lari.
 *
 * `FcmTokenStore` ile ayni gizlilik modelini kullanir — blind index'li
 * kullanici kimligi, AAD ile indekse bagli AEAD ciphertext, gun hassasiyetinde
 * zaman ve sinirli retention — ama ayri tabloda durur. VoIP token FCM
 * token'indan farkli bir degerdir ve ayni cihaz ikisine birden sahiptir;
 * ustelik `fcm_tokens` yoluna dokunmak canli kayit akisini ve onun zarf gocunu
 * riske atardi.
 *
 * Blind index etiketi bilerek `fcm_tokens`'inkinden farklidir: ayni olsaydi
 * veritabanini okuyan biri iki tabloyu ayni kullanici uzerinden eslestirebilirdi.
 */
class ApnsVoipTokenStore internal constructor(
    private val cipher: FcmTokenCipher = FcmTokenCipher.fromEnvironment(),
    private val retentionDays: Int = ServerPrivacy.config.pushTokenRetentionDays,
    private val userIndexProvider: (String) -> String = {
        ServerPrivacy.blindIndex(USER_INDEX_LABEL, it)
    },
    private val nowMillis: () -> Long = System::currentTimeMillis,
) {

    private data class CachedToken(val registration: FcmTokenStore.DeviceRegistration, val registeredAtMillis: Long)

    private data class StoredRow(
        val id: Long,
        val userIndex: String,
        val token: String,
        val sealedHintKey: String?,
        val registeredAtMillis: Long,
    )

    // Plaintext token yalnizca calisan process RAM'inde ve retention suresince.
    private val tokens = ConcurrentHashMap<String, CachedToken>()

    init {
        require(retentionDays in 1..90) { "Push token retention must be 1..90 days" }
        loadRowsFromDb()
    }

    /** Kaydi olusturur ya da gunceller. */
    fun registerToken(userId: String, token: String, hintKey: String? = null) {
        val normalized = normalizeToken(token)
        val userIndex = indexFor(normalizeUserId(userId))
        val decoded = hintKey?.let { java.util.Base64.getUrlDecoder().decode(it) }
        require(decoded == null || decoded.size == 32) { "Invalid push hint key" }
        tokens.compute(userIndex) { _, previous ->
            val key = decoded ?: previous?.registration?.takeIf { it.token == normalized }?.pushHintKey
            val sealedKey = key?.let {
                cipher.seal("$userIndex:voip:$normalized", java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(it))
            }
            upsertToDb(userIndex, normalized, sealedKey)
            CachedToken(FcmTokenStore.DeviceRegistration(normalized, key), nowMillis())
        }
        log.info("[APNs] VoIP token kaydedildi")
    }

    fun removeToken(userId: String) {
        val userIndex = indexFor(normalizeUserId(userId))
        tokens.compute(userIndex) { _, _ ->
            deleteFromDb(userIndex)
            null
        }
        log.info("[APNs] VoIP token silindi")
    }

    /** An APNs response can arrive after the phone has registered a replacement token. */
    internal fun removeRejectedToken(userId: String, rejected: String) {
        val userIndex = indexFor(normalizeUserId(userId))
        tokens.compute(userIndex) { _, cached ->
            Database.getConnection().use { db ->
                val sealed = db.prepareStatement("SELECT token FROM apns_voip_tokens WHERE user_index = ?").use {
                    it.setString(1, userIndex)
                    it.executeQuery().use { rows -> if (rows.next()) rows.getString(1) else null }
                }
                if (sealed != null && cipher.open(userIndex, sealed) == rejected) {
                    db.prepareStatement("DELETE FROM apns_voip_tokens WHERE user_index = ? AND token = ?").use {
                        it.setString(1, userIndex)
                        it.setString(2, sealed)
                        it.executeUpdate()
                    }
                }
            }
            cached?.takeUnless { it.registration.token == rejected }
        }
    }

    /** Retention penceresi disindaysa null doner ve kaydi dusurur. */
    fun getToken(userId: String): String? = getRegistration(userId)?.token

    internal fun getRegistration(userId: String): FcmTokenStore.DeviceRegistration? {
        val userIndex = indexFor(normalizeUserId(userId))
        val cached = tokens[userIndex] ?: return null
        if (cached.registeredAtMillis < retentionCutoff()) {
            tokens.remove(userIndex, cached)
            return null
        }
        return FcmTokenStore.DeviceRegistration(cached.registration.token, cached.registration.pushHintKey?.clone())
    }

    fun getTokenCount(): Int {
        purgeExpiredMemory(retentionCutoff())
        return tokens.size
    }

    fun purgeExpiredMemory(cutoffMillis: Long) {
        tokens.entries.removeIf { (_, token) -> token.registeredAtMillis < cutoffMillis }
    }

    private fun upsertToDb(userIndex: String, token: String, sealedKey: String?) {
        try {
            val encrypted = cipher.seal(userIndex, token)
            Database.getConnection().use { connection ->
                connection.prepareStatement(
                    """INSERT INTO apns_voip_tokens (user_index, token, sealed_hint_key, registered_on)
                       VALUES (?, ?, ?, CURRENT_DATE)
                       ON CONFLICT (user_index)
                       DO UPDATE SET token = EXCLUDED.token, sealed_hint_key = EXCLUDED.sealed_hint_key,
                                     registered_on = CURRENT_DATE""",
                ).use { statement ->
                    statement.setString(1, userIndex)
                    statement.setString(2, encrypted)
                    statement.setString(3, sealedKey)
                    statement.executeUpdate()
                }
            }
        } catch (error: Exception) {
            log.warn("[!] ApnsVoipTokenStore DB upsert hatasi: {}", error.javaClass.simpleName)
            throw IllegalStateException("APNs VoIP token persistence failed", error)
        }
    }

    private fun deleteFromDb(userIndex: String) {
        try {
            Database.getConnection().use { connection ->
                connection.prepareStatement(
                    "DELETE FROM apns_voip_tokens WHERE user_index = ?",
                ).use { statement ->
                    statement.setString(1, userIndex)
                    statement.executeUpdate()
                }
            }
        } catch (error: Exception) {
            log.warn("[!] ApnsVoipTokenStore DB delete hatasi: {}", error.javaClass.simpleName)
            throw IllegalStateException("APNs VoIP token deletion failed", error)
        }
    }

    /**
     * Baslangicta satirlari okur.
     *
     * Cozulemeyen, bicimi bozuk ya da suresi gecmis satirlar SILINIR. Okunamayan
     * bir satiri tutmak, hicbir zaman kullanilamayacak bir token'i retention
     * suresince saklamak demektir.
     */
    private fun loadRowsFromDb() {
        val loaded = mutableMapOf<String, CachedToken>()
        Database.getConnection().use { connection ->
            connection.autoCommit = false
            try {
                var erased = 0
                val cutoff = retentionCutoff()
                for (row in readLockedRows(connection)) {
                    val plaintext = if (row.token.length <= MAX_STORED_TOKEN_CHARS) {
                        cipher.open(row.userIndex, row.token)
                    } else {
                        null
                    }
                    val usable = plaintext
                        ?.takeIf { row.registeredAtMillis >= cutoff }
                        ?.takeIf { isValidBlindIndex(row.userIndex) }
                        ?.takeIf { isValidVoipToken(it) }
                    if (usable == null) {
                        deleteRow(connection, row.id)
                        erased++
                        continue
                    }
                    val key = row.sealedHintKey?.takeIf { it.length <= MAX_STORED_TOKEN_CHARS }?.let {
                        cipher.open("${row.userIndex}:voip:$usable", it)
                    }?.let { runCatching { java.util.Base64.getUrlDecoder().decode(it) }.getOrNull() }?.takeIf { it.size == 32 }
                    loaded[row.userIndex] = CachedToken(FcmTokenStore.DeviceRegistration(usable, key), row.registeredAtMillis)
                }
                connection.commit()
                tokens.putAll(loaded)
                log.info(
                    "[APNs] VoIP token store hazir; loaded={}, erased={}",
                    loaded.size,
                    erased,
                )
            } catch (error: Exception) {
                connection.rollback()
                throw IllegalStateException("APNs VoIP token verification failed", error)
            } finally {
                connection.autoCommit = true
            }
        }
    }

    private fun readLockedRows(connection: Connection): List<StoredRow> =
        connection.createStatement().use { statement ->
            statement.executeQuery(
                "SELECT id, user_index, token, sealed_hint_key, registered_on FROM apns_voip_tokens FOR UPDATE",
            ).use { rows ->
                buildList {
                    while (rows.next()) {
                        add(
                            StoredRow(
                                id = rows.getLong("id"),
                                userIndex = rows.getString("user_index") ?: "",
                                token = rows.getString("token") ?: "",
                                sealedHintKey = rows.getString("sealed_hint_key"),
                                // Gun hassasiyeti retention icin yeterli.
                                registeredAtMillis = rows.getDate("registered_on").time,
                            ),
                        )
                    }
                }
            }
        }

    private fun deleteRow(connection: Connection, rowId: Long) {
        connection.prepareStatement("DELETE FROM apns_voip_tokens WHERE id = ?").use { statement ->
            statement.setLong(1, rowId)
            statement.executeUpdate()
        }
    }

    private fun indexFor(normalizedUserId: String): String =
        userIndexProvider(normalizedUserId).also {
            require(isValidBlindIndex(it)) { "Invalid APNs VoIP blind index" }
        }

    private fun retentionCutoff(): Long = nowMillis() - retentionDays * MILLIS_PER_DAY

    companion object {
        private const val MAX_STORED_TOKEN_CHARS = 8_192
        private const val MILLIS_PER_DAY = 86_400_000L

        /**
         * Blind index etiketi.
         *
         * `fcm_tokens`'in "push-user" etiketinden bilerek farklidir; ayni
         * olsaydi veritabanini okuyan biri iki tabloyu ayni kullanici
         * uzerinden eslestirebilirdi.
         */
        internal const val USER_INDEX_LABEL = "apns-voip-user"

        /**
         * Hesap silme. `AccountRecovery.deleteAccount` ile ayni sozlesme:
         * cagiran kendi transaction'ini yonetir, burada commit edilmez.
         *
         * Instance gerektirmez; boylece silme yolu bir store'un kurulmus
         * olmasina bagli degildir. Bagli olsaydi, store'un olmadigi bir
         * yapilandirmada token satiri hesap silindikten sonra retention
         * suresince geride kalirdi.
         */
        fun deleteAccount(connection: Connection, userId: String): Int =
            connection.prepareStatement(
                "DELETE FROM apns_voip_tokens WHERE user_index = ?",
            ).use { statement ->
                statement.setString(
                    1,
                    ServerPrivacy.blindIndex(USER_INDEX_LABEL, normalizeUserId(userId)),
                )
                statement.executeUpdate()
            }

        /**
         * Retention isi: penceresi gecmis satirlari siler, silinen sayisini
         * doner. Gun hassasiyeti `fcm_tokens` ile ayni; tam kayit zamani
         * tutulmadigi icin kesim de gun uzerinden yurur.
         */
        fun purgeExpired(connection: Connection, retentionDays: Int): Int =
            connection.prepareStatement(
                "DELETE FROM apns_voip_tokens WHERE registered_on < CURRENT_DATE - ?",
            ).use { statement ->
                statement.setInt(1, retentionDays)
                statement.executeUpdate()
            }

        private fun normalizeUserId(value: String): String = UUID.fromString(value).toString()

        private fun isValidBlindIndex(value: String): Boolean =
            value.length == 43 && value.all {
                it.isLetterOrDigit() || it == '-' || it == '_'
            }

        /**
         * APNs cihaz token'i onaltilik bir dizgidir ve istege `/3/device/<token>`
         * yolunda oldugu gibi konur. Bicim burada dogrulanir: bir yol
         * parcasina kacis karakteri ya da bosluk girmesi istenmez, ve Apple
         * token uzunlugunu gecmiste degistirdigi icin sabit 64 yerine
         * sinirlandirilmis bir aralik kabul edilir.
         */
        internal fun isValidVoipToken(value: String): Boolean =
            value.length in 64..512 &&
                value.length % 2 == 0 &&
                value.all { it in '0'..'9' || it in 'a'..'f' }

        internal fun normalizeToken(value: String): String {
            val normalized = value.trim().lowercase()
            require(isValidVoipToken(normalized)) { "Invalid APNs VoIP token format" }
            return normalized
        }
    }
}
