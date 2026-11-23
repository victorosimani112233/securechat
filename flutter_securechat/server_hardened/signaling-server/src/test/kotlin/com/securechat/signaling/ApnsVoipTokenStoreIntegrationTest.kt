package com.securechat.signaling

import com.securechat.signaling.db.Database
import java.util.Base64
import java.util.UUID
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.BeforeAll
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestInstance
import org.testcontainers.DockerClientFactory
import org.testcontainers.containers.PostgreSQLContainer

/**
 * APNs VoIP token deposunun kalici davranisi, gercek PostgreSQL uzerinde.
 *
 * Burada dogrulanan sey yalniz "yaziyor, okuyor" degil; tablonun ham kullanici
 * kimligi ya da duz metin token TASIMADIGI. Bu ozellikler ancak veritabanina
 * dogrudan bakarak kanitlanabilir.
 */
@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class ApnsVoipTokenStoreIntegrationTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_apns_voip_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }

    private val cipher = FcmTokenCipher(ByteArray(32) { (it + 23).toByte() })

    private val privacyConfig = PrivacyConfig.fromEnvironment(
        mapOf(
            "PRIVACY_INDEX_KEY" to Base64.getEncoder()
                .encodeToString(ByteArray(32) { (it + 53).toByte() }),
            "OFFLINE_QUEUE_ENCRYPTION_KEY" to Base64.getEncoder()
                .encodeToString(ByteArray(32) { (it + 149).toByte() }),
        ),
    )

    /**
     * Uretimdeki ayni etiket ve ayni anahtar.
     *
     * Test-ozel bir index saglayicisi enjekte etmek daha yalitilmis olurdu
     * ama yanlis olurdu: hesap silme ve retention yollari artik instance
     * tasimayan statiklerden geciyor ve onlar `ServerPrivacy` kullaniyor.
     * Burada ayri bir anahtar kullanmak, o yollarin satiri bulamadigi
     * gercegini gizlerdi.
     */
    private fun index(userId: String): String =
        ServerPrivacy.blindIndex(ApnsVoipTokenStore.USER_INDEX_LABEL, userId)

    private val token = "a".repeat(64)
    private val other = "b".repeat(64)

    @BeforeAll
    fun start() {
        assumeTrue(
            DockerClientFactory.instance().isDockerAvailable,
            "Docker yok; PostgreSQL integration testi atlanir",
        )
        postgres.start()
        Database.init(postgres.jdbcUrl, postgres.username, postgres.password)
        Database.getConnection().use { connection ->
            connection.createStatement().use { statement ->
                statement.execute(
                    """CREATE TABLE IF NOT EXISTS apns_voip_tokens (
                           id            BIGSERIAL PRIMARY KEY,
                           user_index    VARCHAR(64) NOT NULL,
                           token         TEXT NOT NULL,
                           sealed_hint_key TEXT,
                           registered_on DATE NOT NULL DEFAULT CURRENT_DATE
                       )""",
                )
                statement.execute(
                    "CREATE UNIQUE INDEX IF NOT EXISTS idx_apns_voip_private_user " +
                        "ON apns_voip_tokens(user_index)",
                )
            }
        }
    }

    @AfterAll
    fun stop() {
        if (postgres.isRunning) {
            Database.close()
            postgres.stop()
        }
    }

    private fun truncate() {
        Database.getConnection().use { connection ->
            connection.createStatement().use { it.execute("TRUNCATE apns_voip_tokens") }
        }
    }

    private fun store(nowMillis: () -> Long = System::currentTimeMillis) =
        ApnsVoipTokenStore(
            cipher = cipher,
            retentionDays = RETENTION_DAYS,
            nowMillis = nowMillis,
        )

    private fun storedColumns(): Triple<String, String, Int> =
        Database.getConnection().use { connection ->
            connection.createStatement().use { statement ->
                statement.executeQuery(
                    "SELECT user_index, token, count(*) OVER () AS rows FROM apns_voip_tokens",
                ).use { rows ->
                    assertTrue(rows.next(), "satir yok")
                    Triple(
                        rows.getString("user_index"),
                        rows.getString("token"),
                        rows.getInt("rows"),
                    )
                }
            }
        }

    @Test
    fun `voip token registration keeps its device key through restart and discards it on rotation`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val key = ByteArray(32) { it.toByte() }
        val encoded = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(key)
        store().registerToken(user, token, encoded)
        val reopened = store()
        org.junit.jupiter.api.Assertions.assertArrayEquals(key, reopened.getRegistration(user)?.pushHintKey)
        reopened.registerToken(user, other)
        assertNull(store().getRegistration(user)?.pushHintKey)
    }

    @Test
    fun `late Apple rejection only removes the registration used for that push`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val sendingStore = store()
        sendingStore.registerToken(user, token)
        val registrationStore = store()
        registrationStore.registerToken(user, other)
        sendingStore.removeRejectedToken(user, token)
        assertEquals(other, store().getToken(user))
        registrationStore.removeRejectedToken(user, other)
        assertNull(store().getToken(user))
    }

    @Test
    fun `a registered token survives a restart and stays readable`() {
        truncate()
        val user = UUID.randomUUID().toString()
        store().registerToken(user, token)

        // Yeni instance baslangicta tabloyu okur; cache degil disk kanit.
        assertEquals(token, store().getToken(user))
    }

    @Test
    fun `the table carries neither the raw user id nor the plaintext token`() {
        truncate()
        val user = UUID.randomUUID().toString()
        store().registerToken(user, token)

        val (userIndex, stored, rows) = storedColumns()
        assertEquals(1, rows)
        // Ham UUID hicbir kolonda gorunmez.
        assertFalse(userIndex.contains(user), userIndex)
        assertFalse(stored.contains(user), stored)
        // Token duz metin degil; AEAD zarfi icinde.
        assertNotEquals(token, stored)
        assertFalse(stored.contains(token), stored)
        // Zarf yalniz dogru AAD ile cozulur.
        assertEquals(token, cipher.open(userIndex, stored))
        assertNull(cipher.open(index(UUID.randomUUID().toString()), stored))
    }

    @Test
    fun `the blind index differs from the FCM one so the tables cannot be joined`() {
        val user = UUID.randomUUID().toString()
        val primitives = PrivacyPrimitives(privacyConfig)
        assertNotEquals(
            primitives.blindIndex("push-user", user),
            primitives.blindIndex(ApnsVoipTokenStore.USER_INDEX_LABEL, user),
        )
    }

    @Test
    fun `re-registering replaces the row instead of adding a second one`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val store = store()
        store.registerToken(user, token)
        store.registerToken(user, other)

        assertEquals(other, store.getToken(user))
        assertEquals(1, storedColumns().third)
        assertEquals(other, store().getToken(user))
    }

    @Test
    fun `removal clears the row so no dead token is pushed to`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val store = store()
        store.registerToken(user, token)
        store.removeToken(user)

        assertNull(store.getToken(user))
        assertEquals(0, store().getTokenCount())
    }

    @Test
    fun `an expired row is erased at startup rather than served`() {
        truncate()
        val user = UUID.randomUUID().toString()
        store().registerToken(user, token)

        // Retention 30 gun; 31 gun sonra ayni satir okunamaz ve silinir.
        val later = System.currentTimeMillis() + 31L * 86_400_000L
        val reopened = store { later }
        assertNull(reopened.getToken(user))
        assertEquals(0, reopened.getTokenCount())
        assertThrows(AssertionError::class.java) { storedColumns() }
    }

    @Test
    fun `a row that cannot be decrypted is erased instead of kept forever`() {
        truncate()
        val user = UUID.randomUUID().toString()
        store().registerToken(user, token)
        Database.getConnection().use { connection ->
            connection.prepareStatement("UPDATE apns_voip_tokens SET token = ?").use {
                it.setString(1, "v5:not-a-valid-envelope")
                it.executeUpdate()
            }
        }

        val reopened = store()
        assertNull(reopened.getToken(user))
        assertThrows(AssertionError::class.java) { storedColumns() }
    }

    @Test
    fun `account deletion removes the row inside the caller transaction`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val store = store()
        store.registerToken(user, token)

        Database.getConnection().use { connection ->
            connection.autoCommit = false
            assertEquals(1, ApnsVoipTokenStore.deleteAccount(connection, user))
            connection.rollback()
        }
        // Rollback sonrasi satir geri gelir: silme cagiranin transaction'ina bagli.
        assertEquals(1, storedColumns().third)

        Database.getConnection().use { connection ->
            connection.autoCommit = false
            ApnsVoipTokenStore.deleteAccount(connection, user)
            connection.commit()
        }
        assertEquals(0, store().getTokenCount())
    }

    @Test
    fun `the retention worker deletes only rows past the cutoff`() {
        truncate()
        val fresh = UUID.randomUUID().toString()
        val stale = UUID.randomUUID().toString()
        val store = store()
        store.registerToken(fresh, token)
        store.registerToken(stale, other)
        Database.getConnection().use { connection ->
            connection.prepareStatement(
                "UPDATE apns_voip_tokens SET registered_on = CURRENT_DATE - 40 WHERE user_index = ?",
            ).use {
                it.setString(1, index(stale))
                it.executeUpdate()
            }
        }

        val removed = Database.getConnection().use { connection ->
            ApnsVoipTokenStore.purgeExpired(connection, RETENTION_DAYS)
        }

        assertEquals(1, removed)
        assertEquals(token, store().getToken(fresh))
        assertNull(store().getToken(stale))
    }

    @Test
    fun `a malformed device token is refused before it reaches the database`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val store = store()
        for (invalid in listOf(
            "",
            "short",
            // Yol parcasina kacis ya da bosluk girmemeli.
            "../".padEnd(64, 'a'),
            "a".repeat(63),
            "A".repeat(64) + "z",
            "g".repeat(64),
        )) {
            assertThrows(IllegalArgumentException::class.java, {
                store.registerToken(user, invalid)
            }, invalid)
        }
        assertEquals(0, store.getTokenCount())
    }

    @Test
    fun `account deletion goes through the same index the registration wrote`() {
        truncate()
        val user = UUID.randomUUID().toString()
        store().registerToken(user, token)

        // Statik silme yolu kendi blind index'ini uretir. Etiket ya da anahtar
        // kayit yolundan ayrisirsa satir bulunamaz ve silme sessizce 0 doner —
        // hesap silindigi halde token geride kalir.
        val removed = Database.getConnection().use { connection ->
            ApnsVoipTokenStore.deleteAccount(connection, user)
        }
        assertEquals(1, removed)
        assertEquals(0, store().getTokenCount())
    }

    @Test
    fun `an uppercase token is normalised so the same device is one row`() {
        truncate()
        val user = UUID.randomUUID().toString()
        val store = store()
        store.registerToken(user, "A".repeat(64))
        store.registerToken(user, "a".repeat(64))

        assertEquals("a".repeat(64), store.getToken(user))
        assertEquals(1, storedColumns().third)
    }

    private companion object {
        const val RETENTION_DAYS = 30
    }
}
