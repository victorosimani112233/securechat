package com.securechat.signaling.gercekhayat

import com.securechat.signaling.AuthService
import com.securechat.signaling.ConnectionManager
import com.securechat.signaling.CredentialState
import com.securechat.signaling.DirectoryEligibilityUnavailable
import com.securechat.signaling.DirectorySnapshotCache
import com.securechat.signaling.FcmPushSender
import com.securechat.signaling.FcmTokenStore
import com.securechat.signaling.MetricsAccess
import com.securechat.signaling.PrivacyRetentionWorker
import com.securechat.signaling.PrivateDirectory
import com.securechat.signaling.ServerPrivacy
import com.securechat.signaling.UserRegistry
import com.securechat.signaling.db.Database
import com.securechat.signaling.db.RedisManager
import com.securechat.signaling.signalingModule
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpStatusCode
import io.ktor.server.testing.testApplication
import java.security.MessageDigest
import java.util.UUID
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.BeforeAll
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestInstance
import org.testcontainers.DockerClientFactory
import org.testcontainers.containers.GenericContainer
import org.testcontainers.containers.PostgreSQLContainer
import org.testcontainers.utility.DockerImageName

@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class Snc05DirectoryKeyQueryFailureTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_snc05_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private val redis = GenericContainer(DockerImageName.parse("redis:7-alpine"))
        .withExposedPorts(6379)

    private lateinit var registry: UserRegistry
    private lateinit var tokenStore: FcmTokenStore
    private var started = false

    @BeforeAll
    fun setUp() {
        assumeTrue(DockerClientFactory.instance().isDockerAvailable, "Docker required")
        postgres.start()
        redis.start()
        started = true
        Database.init(postgres.jdbcUrl, postgres.username, postgres.password)
        Database.ensureSchema()
        RedisManager.init(redis.host, redis.getMappedPort(6379), password = null)
        ServerPrivacy.initialize()
        PrivateDirectory.initialize()
        MetricsAccess.initialize()
        AuthService.initialize()
        CredentialState.initialize()
        tokenStore = FcmTokenStore()
        registry = UserRegistry()
        PrivacyRetentionWorker.runOnce()
    }

    @AfterAll
    fun tearDown() {
        DirectorySnapshotCache.invalidate()
        if (!started) return
        runCatching { RedisManager.close() }
        runCatching { Database.close() }
        redis.stop()
        postgres.stop()
    }

    private fun setOlmIdentity(userId: String) {
        Database.getConnection().use { conn ->
            conn.prepareStatement(
                "UPDATE users SET olm_identity_key = ?, signing_public_key = ? WHERE user_id = ?::uuid",
            ).use { stmt ->
                stmt.setBytes(1, ByteArray(32) { 7 })
                stmt.setBytes(2, ByteArray(32) { 9 })
                stmt.setString(3, userId)
                stmt.executeUpdate()
            }
        }
    }

    private fun sha256Hex(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    @Test
    fun `SNC-05 anahtar sorgusu hata verdiginde dizin sicak onbellekte son gecerli hali kullanir, yenilemede 503 hatasi bildirir`() =
        testApplication {
            val push = FcmPushSender.forDeliveryTest({ null }, {})
            val manager = ConnectionManager(push)
            application { signalingModule(manager, registry, tokenStore, push) }

            val readyId = UUID.randomUUID().toString()
            val keylessId = UUID.randomUUID().toString()
            val observerId = UUID.randomUUID().toString()

            val oprf = PrivateDirectory.oprf
            val readyToken = oprf.tokenForPhoneHash(sha256Hex("+905329000001"))
            val keylessToken = oprf.tokenForPhoneHash(sha256Hex("+905329000002"))
            val readyLabel = oprf.sealUserId(readyToken, readyId).label
            val keylessLabel = oprf.sealUserId(keylessToken, keylessId).label

            registry.registerUser(readyId)
            registry.updateOwnDirectoryToken(readyId, readyToken)
            setOlmIdentity(readyId)

            registry.registerUser(keylessId)
            registry.updateOwnDirectoryToken(keylessId, keylessToken)

            registry.registerUser(observerId)
            val observerToken = AuthService.issueToken(observerId)
            DirectorySnapshotCache.invalidate()

            val t0 = 1_750_000_000_000L

            // 1. Gecerli anlik goruntu olusturulur (sicak onbellek).
            val healthy = DirectorySnapshotCache.snapshotFor(
                requesterId = observerId,
                registry = registry,
                oprf = oprf,
                nowMillis = t0,
            )
            val healthyLabels = healthy.entries.map { it.label }.toSet()
            assertTrue(readyLabel in healthyLabels)
            assertFalse(keylessLabel in healthyLabels)

            // 2. TTL icinde anahtar sorgusu hata verirse son gecerli onbellek hali kullanilir.
            val fromWarmCache = DirectorySnapshotCache.snapshotFor(
                requesterId = observerId,
                registry = registry,
                oprf = oprf,
                nowMillis = t0 + 5_000L,
                keylessUsers = { null },
            )
            assertEquals(healthy.etag, fromWarmCache.etag)
            assertEquals(healthyLabels, fromWarmCache.entries.map { it.label }.toSet())

            // 3. TTL doldugunda anahtar sorgusu hata verirse sessizce bozuk liste donmez, hata firlatir.
            assertThrows(DirectoryEligibilityUnavailable::class.java) {
                DirectorySnapshotCache.snapshotFor(
                    requesterId = observerId,
                    registry = registry,
                    oprf = oprf,
                    nowMillis = t0 + DirectorySnapshotCache.TTL_MILLIS + 1L,
                    keylessUsers = { null },
                )
            }

            // 4. HTTP uctan uca: gercek OlmPreKeyStore.keylessUsers() SQL hatasi verdiginde
            // /api/v1/directory/snapshot 503 ServiceUnavailable + acik hata govdesi doner.
            DirectorySnapshotCache.invalidate()
            Database.getConnection().use { conn ->
                conn.createStatement().use {
                    it.execute("ALTER TABLE users RENAME COLUMN olm_identity_key TO olm_identity_key_broken")
                }
            }
            try {
                val failedResponse = client.get("/api/v1/directory/snapshot") {
                    header("Authorization", "Bearer $observerToken")
                }
                assertEquals(
                    HttpStatusCode.ServiceUnavailable,
                    failedResponse.status,
                    "Anahtar sorgusu basarisizken HTTP 503 donmeli",
                )
                assertTrue(
                    failedResponse.bodyAsText().contains("directory_temporarily_unavailable"),
                    "Hata govdesi directory_temporarily_unavailable icermeli: ${failedResponse.bodyAsText()}",
                )
            } finally {
                Database.getConnection().use { conn ->
                    conn.createStatement().use {
                        it.execute("ALTER TABLE users RENAME COLUMN olm_identity_key_broken TO olm_identity_key")
                    }
                }
            }

            // 5. Hata kalkinca HTTP 200 ile gecerli dizin geri doner.
            val recoveredResponse = client.get("/api/v1/directory/snapshot") {
                header("Authorization", "Bearer $observerToken")
            }
            assertEquals(HttpStatusCode.OK, recoveredResponse.status)
            assertTrue(recoveredResponse.bodyAsText().contains(readyLabel))
            assertFalse(recoveredResponse.bodyAsText().contains(keylessLabel))
        }
}
