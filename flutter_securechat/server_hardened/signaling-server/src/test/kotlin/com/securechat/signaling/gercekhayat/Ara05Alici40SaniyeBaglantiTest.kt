package com.securechat.signaling.gercekhayat

import com.google.firebase.messaging.Message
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
import java.util.Base64
import java.util.UUID
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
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
class Ara05Alici40SaniyeBaglantiTest {
    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_ara05_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private val redis = GenericContainer(DockerImageName.parse("redis:7-alpine"))
        .withExposedPorts(6379)
    private lateinit var registry: UserRegistry
    private lateinit var store: FcmTokenStore
    private val hintKey = ByteArray(32) { (it + 5).toByte() }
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
        store = FcmTokenStore()
        registry = UserRegistry()
        PrivacyRetentionWorker.runOnce()
    }

    @AfterAll
    fun tearDown() {
        if (!started) return
        RedisManager.close()
        Database.close()
        redis.stop()
        postgres.stop()
    }

    private fun account(): Pair<String, String> {
        val user = UUID.randomUUID().toString()
        registry.registerUser(user)
        store.registerToken(
            user,
            "synthetic-fcm-token-for-$user",
            Base64.getUrlEncoder().withoutPadding().encodeToString(hintKey),
        )
        return user to AuthService.issueToken(user)
    }

    private suspend fun ApplicationTestBuilder.connect(
        account: Pair<String, String>,
    ): WebSocketSession {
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

    private suspend fun WebSocketSession.nextText(): String = withTimeout(5_000) {
        var text: String? = null
        while (text == null) text = (incoming.receive() as? Frame.Text)?.readText()
        text
    }

    @Test
    fun `ARA-05 alici 40inci saniyede baglandiginda arayan hala ariyorken sdp_offer teslim edilir`() = testApplication {
        val pushes = Channel<Message>(Channel.UNLIMITED)
        val push = FcmPushSender.forDeliveryTest(store::getRegistration) { pushes.trySend(it) }
        val manager = ConnectionManager(push)
        application { signalingModule(manager, registry, store, push) }

        val caller = account()
        val recipient = account()
        val offerRef = "offer-${"a".repeat(64)}"
        val fortySecondsAgo = System.currentTimeMillis() - 40_000L

        // Arayan 40 saniye once teklifi gondermis ve hala aktif oturumda ariyor.
        manager.setActiveCallSession(caller.first, recipient.first, offerRef)
        val offerJson =
            """{"type":"sdp_offer","senderId":"${caller.first}","recipientId":"${recipient.first}","offerRef":"$offerRef","callType":"VOICE","sdp":"v=0","timestamp":$fortySecondsAgo}"""
        manager.routeMessage(recipient.first, offerJson)

        // Alici 40. saniyede arama yetenekli soketle baglaniyor.
        val recipientSocket = connect(recipient)
        val delivered = recipientSocket.nextText()
        val parsed = Json.parseToJsonElement(delivered).jsonObject

        assertEquals("sdp_offer", MessageTypes.extract(delivered))
        assertEquals(caller.first, parsed["senderId"]?.jsonPrimitive?.content)
        assertEquals(offerRef, parsed["offerRef"]?.jsonPrimitive?.content)
        assertTrue(manager.hasActiveCallSession(caller.first, recipient.first))

        recipientSocket.close()
    }
}
