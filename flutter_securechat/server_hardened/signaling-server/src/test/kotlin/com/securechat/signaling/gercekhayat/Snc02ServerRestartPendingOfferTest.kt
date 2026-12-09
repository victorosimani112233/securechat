package com.securechat.signaling.gercekhayat

import com.securechat.signaling.AuthService
import com.securechat.signaling.ConnectionManager
import com.securechat.signaling.CredentialState
import com.securechat.signaling.FcmPushSender
import com.securechat.signaling.FcmTokenStore
import com.securechat.signaling.MessageTypes
import com.securechat.signaling.MetricsAccess
import com.securechat.signaling.PrivacyRetentionWorker
import com.securechat.signaling.PrivateDirectory
import com.securechat.signaling.ServerPrivacy
import com.securechat.signaling.UserRegistry
import com.securechat.signaling.db.Database
import com.securechat.signaling.db.RedisManager
import com.securechat.signaling.signalingModule
import io.ktor.client.plugins.websocket.WebSockets as ClientWebSockets
import io.ktor.client.plugins.websocket.webSocketSession
import io.ktor.client.request.header
import io.ktor.server.testing.ApplicationTestBuilder
import io.ktor.server.testing.testApplication
import io.ktor.websocket.DefaultWebSocketSession
import io.ktor.websocket.Frame
import io.ktor.websocket.WebSocketSession
import io.ktor.websocket.close
import io.ktor.websocket.readText
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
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
class Snc02ServerRestartPendingOfferTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_snc02_test")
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
        if (!started) return
        runCatching { RedisManager.close() }
        runCatching { Database.close() }
        redis.stop()
        postgres.stop()
    }

    private fun newAccount(): Pair<String, String> {
        val userId = UUID.randomUUID().toString()
        registry.registerUser(userId)
        return userId to AuthService.issueToken(userId)
    }

    private suspend fun ApplicationTestBuilder.connect(account: Pair<String, String>): WebSocketSession {
        repeat(5) {
            val session = createClient { install(ClientWebSockets) }
                .webSocketSession("/ws?userId=${account.first}") {
                    header("Authorization", "Bearer ${account.second}")
                }
            val refusal = withTimeoutOrNull(300) {
                (session as? DefaultWebSocketSession)?.closeReason?.await()
            }
            if (refusal?.message != "Cok hizli baglanti") return session
            session.close()
            delay(1_100)
        }
        error("ws_connect limiti suruyor")
    }

    @Test
    fun `SNC-02 bekleyen teklif varken sunucu yeniden basladiginda hayalet arama kalmaz`() {
        val caller = newAccount()
        val recipient = newAccount()
        val offerRef = "offer-${"c".repeat(64)}"

        // --- Sunucu ornegi #1: arayan bekleyen sdp_offer gonderir, sonra sunucu kapatilir ---
        testApplication {
            val push1 = FcmPushSender.forDeliveryTest({ null }, {})
            val manager1 = ConnectionManager(push1)
            application { signalingModule(manager1, registry, tokenStore, push1) }

            val callerSocket = connect(caller)
            withTimeout(5_000) { while (!manager1.isOnline(caller.first)) delay(20) }

            val offerFrame =
                """{"type":"sdp_offer","senderId":"${caller.first}","recipientId":"${recipient.first}","offerRef":"$offerRef","callType":"VOICE","sdp":"v=0","timestamp":${System.currentTimeMillis()}}"""
            callerSocket.send(Frame.Text(offerFrame))

            val messageQueueKey = ServerPrivacy.queueKey("message", recipient.first)
            withTimeout(5_000) {
                while (!manager1.hasActiveCallSession(caller.first, recipient.first) ||
                    (RedisManager.use { it.zcard(messageQueueKey) } ?: 0L) < 1L
                ) {
                    delay(25)
                }
            }
            assertTrue(manager1.hasActiveCallSession(caller.first, recipient.first))
            assertEquals(1L, RedisManager.use { it.zcard(messageQueueKey) })

            // Uretim kapanis akisi (Application.kt:163-172): broadcastServerShutdown + closeAllConnections.
            manager1.broadcastServerShutdown()
            manager1.closeAllConnections()
            runCatching { callerSocket.close() }
        }

        // --- Sunucu ornegi #2: ayni Redis/DB uzerinde yeniden baslar; arayan artik bagli degil ---
        testApplication {
            val push2 = FcmPushSender.forDeliveryTest({ null }, {})
            val manager2 = ConnectionManager(push2)
            application { signalingModule(manager2, registry, tokenStore, push2) }

            val activeSessionAfterRestart = manager2.hasActiveCallSession(caller.first, recipient.first)

            // Alici sunucu yeniden basladiktan hemen sonra baglaniyor.
            val recipientSocket = connect(recipient)
            try {
                val deliveredFrame: String? = withTimeoutOrNull(1_500) {
                    var found: String? = null
                    while (found == null) {
                        val frame = recipientSocket.incoming.receiveCatching().getOrNull() ?: break
                        if (frame is Frame.Text) found = frame.readText()
                    }
                    found
                }
                val deliveredType = deliveredFrame?.let(MessageTypes::extract)

                assertAll(
                    {
                        assertFalse(
                            activeSessionAfterRestart,
                            "Sunucu yeniden basladiktan sonra Redis'te yetim aktif arama oturumu kalmamali",
                        )
                    },
                    {
                        assertNull(
                            deliveredFrame.takeIf { deliveredType == "sdp_offer" },
                            "Sunucu yeniden baslayip arayan dusunce aliciya bekleyen sdp_offer hayalet arama olarak teslim edilmemeli (teslim edilen tur=$deliveredType)",
                        )
                    },
                )
            } finally {
                recipientSocket.close()
            }
        }
    }
}
