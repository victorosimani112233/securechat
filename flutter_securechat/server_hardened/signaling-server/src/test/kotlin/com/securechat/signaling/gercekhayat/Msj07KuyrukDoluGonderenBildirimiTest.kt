package com.securechat.signaling.gercekhayat

import com.securechat.signaling.AuthService
import com.securechat.signaling.ConnectionManager
import com.securechat.signaling.CredentialState
import com.securechat.signaling.FcmPushSender
import com.securechat.signaling.FcmTokenStore
import com.securechat.signaling.Metrics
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
import io.ktor.server.testing.testApplication
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import io.ktor.websocket.readText
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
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
class Msj07KuyrukDoluGonderenBildirimiTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_msj07_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private val redis = GenericContainer(DockerImageName.parse("redis:7-alpine"))
        .withExposedPorts(6379)

    private lateinit var connectionManager: ConnectionManager
    private lateinit var userRegistry: UserRegistry
    private lateinit var fcmTokenStore: FcmTokenStore
    private lateinit var fcmPushSender: FcmPushSender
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
        fcmTokenStore = FcmTokenStore()
        fcmPushSender = FcmPushSender(fcmTokenStore)
        connectionManager = ConnectionManager(fcmPushSender)
        userRegistry = UserRegistry()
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
        userRegistry.registerUser(userId)
        return userId to AuthService.issueToken(userId)
    }

    @Test
    fun `cevrimdisi alicinin kuyrugu siniri asinca gonderen ulasmadi bildirimi alir`() = testApplication {
        application { signalingModule(connectionManager, userRegistry, fcmTokenStore, fcmPushSender) }

        val (senderId, senderToken) = newAccount()
        val (offlineRecipientId, _) = newAccount()

        // Cevrimdisi alicinin teslim kuyrugunu 1000 mesajlik sinira kadar doldur.
        val now = System.currentTimeMillis()
        repeat(1_000) { idx ->
            val msg = """{"type":"encrypted_message","senderId":"$senderId","recipientId":"$offlineRecipientId","timestamp":$now,"envelope":"v2:fill-$idx","suppressPush":true}"""
            connectionManager.routeMessage(offlineRecipientId, msg)
        }
        val queueSizeBefore = RedisManager.use { jedis ->
            jedis.zcard(ServerPrivacy.queueKey("delivery", offlineRecipientId))
        }
        assertEquals(1_000L, queueSizeBefore, "Kuyruk sinirina (1000) ulasmis olmali")

        val rejectedBefore = Metrics.messagesQueueRejected.count()

        val senderSession = createClient { install(ClientWebSockets) }
            .webSocketSession("/ws?userId=$senderId") {
                header("Authorization", "Bearer $senderToken")
            }
        try {
            withTimeoutOrNull(5_000) {
                while (!connectionManager.isOnline(senderId)) delay(20)
            }
            assertTrue(connectionManager.isOnline(senderId))

            val overflowDeliveryId = "M".repeat(43)
            val overflowFrame = """{"type":"encrypted_message","senderId":"$senderId","recipientId":"$offlineRecipientId","timestamp":${System.currentTimeMillis()},"envelope":"v2:overflow-1001","deliveryId":"$overflowDeliveryId"}"""
            senderSession.send(Frame.Text(overflowFrame))

            // Sunucunun mesaji reddettigini dogrula (ConnectionManager.kt:987 -> -1).
            withTimeoutOrNull(3_000) {
                while (Metrics.messagesQueueRejected.count() <= rejectedBefore) delay(25)
            }
            assertEquals(
                rejectedBefore + 1.0,
                Metrics.messagesQueueRejected.count(),
                "1001. mesaj kuyruk dolu oldugu icin sunucu tarafinda reddedilmis olmali",
            )
            val queueSizeAfter = RedisManager.use { jedis ->
                jedis.zcard(ServerPrivacy.queueKey("delivery", offlineRecipientId))
            }
            assertEquals(1_000L, queueSizeAfter, "Bekleyen kuyruk 1000 mesajda kalmali")

            // Beklenen: gonderen, mesajin kuyruga alinamadigini / ulasmadigini
            // belirten bir geri bildirim cercevesi almali.
            val feedbackFrame = withTimeoutOrNull(1_500) {
                while (true) {
                    val frame = senderSession.incoming.receiveCatching().getOrNull() ?: return@withTimeoutOrNull null
                    if (frame is Frame.Text) return@withTimeoutOrNull frame.readText()
                }
            }
            assertNotNull(
                feedbackFrame,
                "Cevrimdisi alicinin kuyrugu dolup mesaj reddedildiginde sunucu gonderene ulasmadi/reddedildi bildirimi donmeli",
            )
        } finally {
            senderSession.close()
        }
    }
}
