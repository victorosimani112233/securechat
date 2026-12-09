package com.securechat.signaling.gercekhayat

import com.securechat.signaling.AuthService
import com.securechat.signaling.ConnectionManager
import com.securechat.signaling.CredentialState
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
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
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
class Snc01RedisRestartQueueTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_snc01_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }

    // RAM-only Redis (uretim politikasina birebir uygun) yeniden baslatilabilir kabuk icinde calisir;
    // boylece SHUTDOWN NOSAVE ile gercek redis-server sureci olup ayni portta sifirdan baslar.
    private val redis = GenericContainer(DockerImageName.parse("redis:7-alpine"))
        .withExposedPorts(6379)
        .withCommand(
            "sh",
            "-c",
            "while true; do redis-server --save '' --appendonly no --maxmemory-policy noeviction; sleep 0.2; done",
        )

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
        RedisManager.requireMemoryOnly()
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

    private fun redisRunId(): String {
        val info = redis.execInContainer("redis-cli", "INFO", "server").stdout
        return Regex("""run_id:([a-f0-9]+)""").find(info)?.groupValues?.get(1)
            ?: error("Redis run_id okunamadi: $info")
    }

    private suspend fun restartRedisProcess() {
        val beforeRunId = redisRunId()
        redis.execInContainer("redis-cli", "SHUTDOWN", "NOSAVE")
        withTimeout(10_000) {
            while (true) {
                val ping = redis.execInContainer("redis-cli", "PING")
                if (ping.exitCode == 0 && ping.stdout.trim() == "PONG") {
                    val afterRunId = runCatching { redisRunId() }.getOrNull()
                    if (afterRunId != null && afterRunId != beforeRunId) break
                }
                delay(100)
            }
        }
        assertNotEquals(beforeRunId, redisRunId(), "Redis gercekten yeniden baslamis olmali")
    }

    @Test
    fun `SNC-01 kuyrukta mesaj varken Redis yeniden baslayinca kuyruk bosalir ve gonderen yeniden gonderdiginde mesaj ulasir veya ulasmadi gorur`() =
        testApplication {
            val push = FcmPushSender.forDeliveryTest({ null }, {})
            val manager = ConnectionManager(push)
            application { signalingModule(manager, registry, tokenStore, push) }

            val sender = newAccount()
            val recipient = newAccount()
            val deliveryId = "R".repeat(43)
            val payloadFrame =
                """{"type":"encrypted_message","senderId":"${sender.first}","recipientId":"${recipient.first}","deliveryId":"$deliveryId","envelope":"v2:redis-restart-payload","timestamp":${System.currentTimeMillis()}}"""

            val senderSocket = connect(sender)
            try {
                withTimeout(5_000) { while (!manager.isOnline(sender.first)) delay(20) }

                // 1. Alici cevrimdisiyken mesaj gonderilir ve Redis kuyruguna yazilir.
                senderSocket.send(Frame.Text(payloadFrame))
                val deliveryKey = ServerPrivacy.queueKey("delivery", recipient.first)
                withTimeout(5_000) {
                    while ((RedisManager.use { it.zcard(deliveryKey) } ?: 0L) < 1L) delay(25)
                }
                assertEquals(1L, RedisManager.use { it.zcard(deliveryKey) }, "Mesaj Redis kuyrugunda beklemeli")

                // 2. Redis gercekten yeniden baslatilir (RAM-only -> kuyruk bosalir).
                // JedisPool'a testten PING atilmaz; havuz uretimdeki gibi eski soketlerle kalir.
                restartRedisProcess()
                val dbSizeAfterRestart = redis.execInContainer("redis-cli", "DBSIZE").stdout.trim()
                assertTrue(
                    dbSizeAfterRestart.contains("0"),
                    "Redis yeniden baslayinca kuyruk bosalmis olmali (DBSIZE=$dbSizeAfterRestart)",
                )

                // Sunucu acik gonderen soketine 'ulasmadi' bildirimi gonderiyor mu?
                val senderFailureFrame: String? = withTimeoutOrNull(500) {
                    var found: String? = null
                    while (found == null) {
                        val frame = senderSocket.incoming.receiveCatching().getOrNull() ?: break
                        if (frame is Frame.Text) found = frame.readText()
                    }
                    found
                }

                // 3. Gonderen (istemci reliable outbox yeniden denemesi gibi) ayni deliveryId ile
                // mesaji yeniden gonderir.
                senderSocket.send(Frame.Text(payloadFrame))
                delay(500)

                val senderRetryErrorFrame: String? = withTimeoutOrNull(500) {
                    var found: String? = null
                    while (found == null) {
                        val frame = senderSocket.incoming.receiveCatching().getOrNull() ?: break
                        if (frame is Frame.Text) found = frame.readText()
                    }
                    found
                }
                val senderCloseReason = withTimeoutOrNull(200) {
                    (senderSocket as? DefaultWebSocketSession)?.closeReason?.await()
                }

                // 4. Alici baglandiginda yeniden gonderilen mesaj teslim edilmis olmali
                // (veya gonderen acik bir 'ulasmadi' bildirimi almis olmali).
                val recipientSocket = connect(recipient)
                try {
                    val delivered: String? = withTimeoutOrNull(3_000) {
                        var found: String? = null
                        while (found == null) {
                            val frame = recipientSocket.incoming.receiveCatching().getOrNull() ?: break
                            if (frame is Frame.Text) found = frame.readText()
                        }
                        found
                    }

                    val deliveredOk = delivered != null &&
                        Json.parseToJsonElement(delivered).jsonObject["envelope"]?.jsonPrimitive?.content ==
                        "v2:redis-restart-payload"
                    val failureNotified = senderFailureFrame != null || senderRetryErrorFrame != null

                    assertTrue(
                        deliveredOk || failureNotified,
                        "Redis yeniden basladiktan sonra gonderene 'ulasmadi' bildirimi gelmedi " +
                            "(restart=$senderFailureFrame, retry=$senderRetryErrorFrame, " +
                            "senderCloseReason=$senderCloseReason) ve gonderenin " +
                            "yeniden gonderimi de aliciya ulasmadi (delivered=$delivered)",
                    )
                } finally {
                    recipientSocket.close()
                }
            } finally {
                senderSocket.close()
            }
        }
}
