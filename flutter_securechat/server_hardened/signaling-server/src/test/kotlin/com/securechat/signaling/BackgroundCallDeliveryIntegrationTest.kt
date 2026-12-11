package com.securechat.signaling

import com.google.api.client.json.gson.GsonFactory
import com.google.firebase.messaging.Message
import com.securechat.signaling.db.Database
import com.securechat.signaling.db.RedisManager
import io.ktor.client.plugins.websocket.WebSockets as ClientWebSockets
import io.ktor.client.plugins.websocket.webSocketSession
import io.ktor.client.request.header
import io.ktor.server.testing.ApplicationTestBuilder
import io.ktor.server.testing.testApplication
import io.ktor.websocket.Frame
import io.ktor.websocket.DefaultWebSocketSession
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
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertSame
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
class BackgroundCallDeliveryIntegrationTest {
    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_background_call_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private val redis = GenericContainer(DockerImageName.parse("redis:7-alpine"))
        .withExposedPorts(6379)
    private lateinit var registry: UserRegistry
    private lateinit var store: FcmTokenStore
    private val hintKey = ByteArray(32) { (it + 1).toByte() }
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

    private fun scenario(
        block: suspend ApplicationTestBuilder.(ConnectionManager, Channel<Message>) -> Unit,
    ) = testApplication {
        val pushes = Channel<Message>(Channel.UNLIMITED)
        val push = FcmPushSender.forDeliveryTest(store::getRegistration) { pushes.trySend(it) }
        val manager = ConnectionManager(push)
        application { signalingModule(manager, registry, store, push) }
        block(manager, pushes)
    }

    /**
     * `ws_connect` limiti IP basina saniyede 10 yeni baglanti. Butun testler
     * ayni IP'den baglandigi icin TUM suite kosusunda bu limit asilabiliyor
     * ve oturum `TRY_AGAIN_LATER` ile kapaniyor; test tek basina kostugunda
     * gorulmuyordu. Urun kusuru degil, paylasilan test IP'si -- bu yuzden
     * reddedilen baglanti pencere kadar beklenip yeniden denenir.
     */
    private suspend fun ApplicationTestBuilder.connect(
        account: Pair<String, String>,
        capability: String? = null,
    ): WebSocketSession {
        repeat(5) {
            val session = createClient { install(ClientWebSockets) }
                .webSocketSession("/ws?userId=${account.first}") {
                    header("Authorization", "Bearer ${account.second}")
                    if (capability != null) {
                        header(CALL_CAPABILITY_HEADER, capability)
                    }
                }
            val refusal = withTimeoutOrNull(300) {
                (session as? DefaultWebSocketSession)?.closeReason?.await()
            }
            if (refusal?.message != "Cok hizli baglanti") return session
            session.close()
            delay(1_100)
        }
        error("ws_connect limiti suruyor; test IP'si paylasiliyor")
    }

    private suspend fun awaitOnline(manager: ConnectionManager, user: String) {
        withTimeout(5_000) { while (!manager.isOnline(user)) delay(10) }
    }

    private fun queue(user: String): List<String> = RedisManager.use { jedis ->
        jedis.zrange(ServerPrivacy.queueKey("message", user), 0, -1)
            .map { ServerPrivacy.openQueue(user, it) }
    }

    private fun signal(type: String, sender: String, recipient: String, timestamp: Long = System.currentTimeMillis()) =
        """{"type":"$type","senderId":"$sender","recipientId":"$recipient","timestamp":$timestamp}"""

    private suspend fun WebSocketSession.nextText(): String = withTimeout(5_000) {
        var text: String? = null
        while (text == null) text = (incoming.receive() as? Frame.Text)?.readText()
        text
    }

    @Test
    fun `message-only wake cannot publish presence or advance last seen`() = scenario { manager, _ ->
        val user = account()
        val observer = account()
        val watch = connect(observer)
        val wake = connect(user, "false")
        wake.send(Frame.Text("""{"type":"presence_update","isOnline":true}"""))
        // Round trip on the same socket before the observer reads presence.
        wake.send(Frame.Text("""{"type":"presence_subscribe","recipientId":"${observer.first}"}"""))
        wake.nextText()
        suspend fun checkOffline() {
            watch.send(Frame.Text("""{"type":"presence_subscribe","recipientId":"${user.first}"}"""))
            val state = Json.parseToJsonElement(watch.nextText()).jsonObject
            assertEquals("false", state.getValue("isOnline").jsonPrimitive.content)
            assertEquals("0", state.getValue("lastSeen").jsonPrimitive.content)
        }
        checkOffline()
        wake.close()
        withTimeout(5_000) { while (manager.isOnline(user.first)) delay(10) }
        checkOffline()
        watch.close()
    }

    @Test
    fun `only one wake for an unacknowledged visible message and none after prompt ACK`() = scenario { manager, pushes ->
        val recipient = account()
        val caller = account()
        val session = connect(recipient)
        awaitOnline(manager, recipient.first)
        fun deliver(id: Char, extra: String = "") =
            signal("encrypted_message", caller.first, recipient.first).dropLast(1) +
                ""","deliveryId":"${id.toString().repeat(43)}","soundTag":"${"S".repeat(43)}","envelope":"opaque"$extra}"""
        manager.routeMessage(recipient.first, deliver('A'))
        val first = Json.parseToJsonElement(session.nextText()).jsonObject
        assertTrue(manager.acknowledgeDelivery(recipient.first, first.getValue("deliveryToken").jsonPrimitive.content))
        manager.routeMessage(recipient.first, deliver('B', ""","suppressPush":true"""))
        session.nextText()
        assertNull(withTimeoutOrNull(3_500) { pushes.receive() })
        repeat(2) {
            manager.routeMessage(recipient.first, deliver('C'))
            session.nextText()
        }
        withTimeout(5_000) { pushes.receive() }
        assertNull(withTimeoutOrNull(500) { pushes.receive() })
        session.close()
    }

    private suspend fun Channel<Message>.nextPushType(): String {
        val json = GsonFactory.getDefaultInstance().toString(withTimeout(5_000) { receive() })
        val apns = Json.parseToJsonElement(json).jsonObject.getValue("apns").jsonObject
        val type = apns.getValue("headers").jsonObject.getValue("apns-push-type").jsonPrimitive.content
        val aps = apns.getValue("payload").jsonObject.getValue("aps").jsonObject
        assertEquals(type == "alert", "alert" in aps)
        if (type == "background") assertFalse("sound" in aps || "badge" in aps)
        return type
    }

    @Test
    fun `an acknowledged message can return for its receipt without another alert`() = scenario { manager, pushes ->
        val from = account()
        val to = account()
        val sender = connect(from)
        val receiver = connect(to)
        val frame = signal("encrypted_message", from.first, to.first).dropLast(1) +
            ""","deliveryId":"${"X".repeat(43)}","soundTag":"${"Y".repeat(43)}","envelope":"opaque"}"""
        sender.send(Frame.Text(frame))
        val token = Json.parseToJsonElement(receiver.nextText()).jsonObject.getValue("deliveryToken").jsonPrimitive.content
        assertEquals("alert", pushes.nextPushType())
        assertTrue(manager.acknowledgeDelivery(to.first, token))
        receiver.close()
        withTimeout(5_000) { while (manager.isOnline(to.first)) delay(10) }
        sender.send(Frame.Text(frame))
        assertEquals("background", pushes.nextPushType())
        val reconnected = connect(to)
        val repeated = Json.parseToJsonElement(reconnected.nextText()).jsonObject
        assertEquals(token, repeated.getValue("deliveryToken").jsonPrimitive.content)
        assertEquals("opaque", repeated.getValue("envelope").jsonPrimitive.content)
        reconnected.close()
        sender.close()
    }

    @Test
    fun `maintenance receipts typing and partial files never create a message alert`() = scenario { _, pushes ->
        val from = account()
        val sender = connect(from)
        val to = account().first
        fun frame(type: String, extra: String) = Frame.Text(signal(type, from.first, to).dropLast(1) + extra + "}")
        // Legacy controls have no presentation metadata, even when an old outbox supplied a deliveryId.
        sender.send(frame("encrypted_message", ""","envelope":"legacy" """))
        sender.send(frame("encrypted_message", ""","deliveryId":"${"L".repeat(43)}","envelope":"legacy" """))
        sender.send(frame("encrypted_message", ""","liveOnly":true,"suppressPush":true"""))
        sender.send(frame("encrypted_message", ""","suppressPush":true"""))
        val tag = "S".repeat(43)
        // Read receipts contain valid ciphertext. Even if a retry attaches
        // message metadata, suppressPush must take precedence over both fields.
        sender.send(frame("encrypted_message", ""","suppressPush":true,"envelope":"receipt","deliveryId":"${"R".repeat(43)}","soundTag":"$tag" """))
        sender.send(frame("encrypted_message", ""","deliveryId":"${"A".repeat(43)}","soundTag":"$tag" """))
        sender.send(frame("encrypted_message", ""","deliveryId":"${"B".repeat(43)}","soundTag":"$tag","envelope":" " """))
        sender.send(frame("encrypted_message", ""","deliveryId":"${"C".repeat(43)}","silentPush":true,"envelope":null"""))
        sender.send(frame("file_transfer", ""","chunkIndex":0,"totalChunks":2,"data":"chunk" """))
        // A subsequent frame on this same ordered socket is a processing barrier.
        sender.send(frame("file_transfer", ""","chunkIndex":1,"totalChunks":2,"data":"chunk" """))
        assertEquals("background", pushes.nextPushType())
        assertNull(withTimeoutOrNull(600) { pushes.receive() })
        sender.close()
    }

    @Test
    fun `a pending silent invitation on a live socket receives only a background wake`() = scenario { manager, pushes ->
        val from = account()
        val to = account()
        val receiver = connect(to)
        awaitOnline(manager, to.first)
        val invitation = signal("encrypted_message", from.first, to.first).dropLast(1) +
            ""","deliveryId":"${"I".repeat(43)}","silentPush":true,"envelope":"opaque"}"""
        manager.routeMessage(to.first, invitation)
        val token = Json.parseToJsonElement(receiver.nextText()).jsonObject.getValue("deliveryToken").jsonPrimitive.content
        assertEquals("background", pushes.nextPushType())
        assertTrue(manager.acknowledgeDelivery(to.first, token))
        receiver.close()
    }

    @Test
    fun `a fourteen day old chat can still alert and its acknowledgement suppresses retries for fifteen days`() = scenario { manager, pushes ->
        val from = account().first
        val recipient = account().first
        val started = System.currentTimeMillis() - 14L * 86_400_000
        val deliveryId = "W".repeat(43)
        val message = signal("encrypted_message", from, recipient, started).dropLast(1) +
            ""","deliveryId":"$deliveryId","soundTag":"${"S".repeat(43)}","envelope":"opaque"}"""
        manager.routeMessage(recipient, message)
        assertEquals("alert", pushes.nextPushType())
        val token = ServerPrivacy.deliveryToken(recipient, from, deliveryId)
        assertTrue(manager.acknowledgeDelivery(recipient, token))
        val ackKey = "alert_ack_v1:" + ServerPrivacy.blindIndex("alert-ack", recipient) + ":" + token
        assertTrue(RedisManager.use { it.ttl(ackKey) } in 1_295_995L..1_296_000L)
        manager.routeMessage(recipient, message)
        assertEquals("background", pushes.nextPushType())
    }

    @Test
    fun `server socket timestamp cannot grant a fresh alert to a stale outbox retry`() = scenario { _, pushes ->
        val from = account()
        val sender = connect(from)
        val to = account().first
        val old = System.currentTimeMillis() - ServerPrivacy.config.messageAlertTtlSeconds * 1_000 - 1
        sender.send(Frame.Text(signal("encrypted_message", from.first, to, old).dropLast(1) +
            ""","deliveryId":"${"U".repeat(43)}","soundTag":"${"V".repeat(43)}","envelope":"opaque"}"""))
        assertEquals("background", pushes.nextPushType())
        sender.close()
    }

    @Test
    fun `new chunks cannot revive an expired file chunk on enqueue or reconnect`() = scenario { manager, _ ->
        val recipient = account()
        val key = ServerPrivacy.queueKey("file", recipient.first)
        val expiredScore = (System.currentTimeMillis() - (ServerPrivacy.config.offlineFileTtlSeconds + 1) * 1_000).toDouble()
        fun ageChunk(marker: String) = RedisManager.use { jedis ->
            val chunk = jedis.zrange(key, 0, -1).single { ServerPrivacy.openQueue(recipient.first, it).contains(marker) }
            jedis.zadd(key, expiredScore, chunk)
        }
        suspend fun queueChunk(marker: String) =
            manager.routeMessage(recipient.first, """{"type":"file_transfer","data":"$marker"}""")
        queueChunk("chunk-a")
        ageChunk("chunk-a")
        queueChunk("chunk-b")
        assertEquals(1L, RedisManager.use { it.zcard(key) })
        queueChunk("chunk-c")
        ageChunk("chunk-b")
        val socket = connect(recipient)
        try {
            val frame = Json.parseToJsonElement(socket.nextText()).jsonObject
            assertEquals("chunk-c", frame.getValue("data").jsonPrimitive.content)
            assertNull(withTimeoutOrNull(200) { socket.incoming.receive() })
        } finally {
            socket.close()
        }
    }

    @Test
    fun `a fourteen day old delivery survives enqueue and reconnect while expired mail is purged`() = scenario { manager, _ ->
        val recipient = account()
        val sender = account().first
        val index = ServerPrivacy.queueKey("delivery", recipient.first)
        val now = System.currentTimeMillis()
        val dayMillis = 86_400_000L
        suspend fun enqueue(id: Char): String {
            val deliveryId = id.toString().repeat(43)
            manager.routeMessage(recipient.first, signal("encrypted_message", sender, recipient.first).dropLast(1) +
                """, "deliveryId":"$deliveryId", "envelope":"opaque-$id"}""")
            return ServerPrivacy.deliveryToken(recipient.first, sender, deliveryId)
        }

        val fourteenDays = enqueue('A')
        val sixteenDays = enqueue('B')
        RedisManager.use { jedis ->
            jedis.zadd(index, (now - 14 * dayMillis).toDouble(), fourteenDays)
            jedis.zadd(index, (now - 16 * dayMillis).toDouble(), sixteenDays)
        }
        val fresh = enqueue('C')
        assertEquals(listOf(fourteenDays, fresh), RedisManager.use { it.zrange(index, 0, -1).toList() })
        // Exercise the independent expiry check on the reconnect path, too.
        RedisManager.use { it.zadd(index, (now - 16 * dayMillis).toDouble(), fresh) }
        val socket = connect(recipient)
        try {
            val frame = Json.parseToJsonElement(socket.nextText()).jsonObject
            assertEquals(fourteenDays, frame.getValue("deliveryToken").jsonPrimitive.content)
            assertEquals(listOf(fourteenDays), RedisManager.use { it.zrange(index, 0, -1).toList() })
            assertTrue(manager.acknowledgeDelivery(recipient.first, fourteenDays))
            assertFalse(RedisManager.use { it.exists(ServerPrivacy.queueItemKey("delivery", recipient.first, fourteenDays)) })
        } finally {
            socket.close()
        }
    }

    @Test
    fun `scoped offer survives two drains until the intended recipient acknowledges the same call`() = scenario { manager, _ ->
        val caller = account()
        val recipient = account()
        val callerSocket = connect(caller)
        val ref = "offer-" + "a".repeat(64)
        val other = "offer-" + "b".repeat(64)
        val offer = signal("sdp_offer", caller.first, recipient.first, System.currentTimeMillis() - 45_000)
            .dropLast(1) + ""","offerRef":"$ref"}"""
        manager.routeMessage(recipient.first, offer)
        val first = connect(recipient)
        assertEquals(offer, first.nextText())
        first.close()
        val second = connect(recipient)
        assertEquals(offer, second.nextText())
        fun ring(id: String) = signal("call_control", recipient.first, caller.first)
            .dropLast(1) + ""","action":"RINGING","offerRef":"$id"}"""
        second.send(Frame.Text(ring(other)))
        assertEquals(other, Json.parseToJsonElement(callerSocket.nextText()).jsonObject.getValue("offerRef").jsonPrimitive.content)
        assertEquals(listOf(offer), queue(recipient.first))
        second.send(Frame.Text(ring(ref)))
        assertEquals(ref, Json.parseToJsonElement(callerSocket.nextText()).jsonObject.getValue("offerRef").jsonPrimitive.content)
        assertTrue(queue(recipient.first).isEmpty())
        manager.setActiveCallSession(caller.first, recipient.first, other)
        manager.clearActiveCallSession(caller.first, recipient.first, ref)
        assertTrue(manager.hasActiveCallSession(caller.first, recipient.first))
        manager.clearActiveCallSession(caller.first, recipient.first, other)
        assertFalse(manager.hasActiveCallSession(caller.first, recipient.first))
        second.close()
        callerSocket.close()
    }

    @Test
    fun `message-only drain retains all call frames for a default capable reconnect`() = scenario { manager, _ ->
        val recipient = account()
        val caller = account()
        for (type in MessageTypes.REQUIRES_CALL_HANDLER) {
            manager.routeMessage(recipient.first, signal(type, caller.first, recipient.first))
        }
        val background = connect(recipient, "false")
        awaitOnline(manager, recipient.first)
        assertNull(withTimeoutOrNull(200) { background.incoming.receive() })
        assertEquals(MessageTypes.REQUIRES_CALL_HANDLER.size, queue(recipient.first).size)

        val foreground = connect(recipient)
        val delivered = buildSet {
            repeat(MessageTypes.REQUIRES_CALL_HANDLER.size) {
                add(MessageTypes.extract(foreground.nextText()))
            }
        }
        assertEquals(MessageTypes.REQUIRES_CALL_HANDLER, delivered)
        withTimeout(5_000) { while (queue(recipient.first).isNotEmpty()) delay(10) }
        foreground.close()
        background.close()
    }

    @Test
    fun `an offer while message-only socket is online is queued and pushes an encrypted call hint`() = scenario { manager, pushes ->
        val recipient = account()
        val caller = account()
        val background = connect(recipient, "false")
        awaitOnline(manager, recipient.first)
        manager.routeMessage(recipient.first, signal("sdp_offer", caller.first, recipient.first))

        val message = withTimeout(5_000) { pushes.receive() }
        val data = Json.parseToJsonElement(GsonFactory.getDefaultInstance().toString(message))
            .jsonObject.getValue("data").jsonObject
        assertEquals(setOf("type", "k"), data.keys)
        assertEquals('c', PushHintCipher().open(hintKey, data.getValue("k").jsonPrimitive.content))
        assertEquals(1, queue(recipient.first).size)
        assertNull(withTimeoutOrNull(200) { background.incoming.receive() })

        manager.routeMessage(recipient.first, signal("encrypted_message", caller.first, recipient.first))
        assertEquals("encrypted_message", MessageTypes.extract(background.nextText()))
        assertEquals(1, queue(recipient.first).size)
        background.close()
    }

    @Test
    fun `message-only connection cannot evict a capable socket or suppress its call delivery`() = scenario { manager, pushes ->
        val recipient = account()
        val caller = account()
        val foreground = connect(recipient, "true")
        awaitOnline(manager, recipient.first)
        val original = manager.connections()[recipient.first]
        val background = connect(recipient, "false")
        withTimeout(5_000) { background.incoming.receiveCatching() }
        assertSame(original, manager.connections()[recipient.first])

        manager.routeMessage(recipient.first, signal("sdp_offer", caller.first, recipient.first))
        assertEquals("sdp_offer", MessageTypes.extract(foreground.nextText()))
        assertEquals(1, queue(recipient.first).size)
        assertNotNull(withTimeout(5_000) { pushes.receive() })
        foreground.close()
        background.close()
    }

    @Test
    fun `stale offer is dropped and background disconnect does not clear active call state`() = scenario { manager, _ ->
        val recipient = account()
        val caller = account()
        manager.setActiveCallSession(caller.first, recipient.first)
        manager.routeMessage(
            recipient.first,
            signal("sdp_offer", caller.first, recipient.first, System.currentTimeMillis() - 61_000),
        )
        val background = connect(recipient, "false")
        awaitOnline(manager, recipient.first)
        withTimeout(5_000) { while (queue(recipient.first).isNotEmpty()) delay(10) }
        assertNull(withTimeoutOrNull(200) { background.incoming.receive() })
        background.close()
        withTimeout(5_000) { while (manager.isOnline(recipient.first)) delay(10) }
        assertTrue(manager.hasActiveCallSession(caller.first, recipient.first))
    }

    @Test
    fun `background disconnect leaves group call participation untouched`() = scenario { manager, _ ->
        val recipient = account()
        val peer = account()
        val group = UUID.randomUUID().toString()
        GroupCallSessionStore.start(
            group, UUID.randomUUID().toString(), recipient.first, "VOICE",
            listOf(recipient.first, peer.first),
        )
        try {
            val before = GroupCallSessionStore.get(group)
            val background = connect(recipient, "false")
            awaitOnline(manager, recipient.first)
            background.close()
            withTimeout(5_000) { while (manager.isOnline(recipient.first)) delay(10) }
            assertEquals(before, GroupCallSessionStore.get(group))
        } finally {
            GroupCallSessionStore.end(group)
        }
    }

    @Test
    fun `hangup purges pending setup before a capable socket can replay it`() = scenario { manager, _ ->
        val recipient = account()
        val caller = account()
        val background = connect(recipient, "false")
        awaitOnline(manager, recipient.first)
        for (type in listOf("sdp_offer", "ice_candidate", "sdp_answer")) {
            manager.routeMessage(recipient.first, signal(type, caller.first, recipient.first))
        }
        manager.setActiveCallSession(caller.first, recipient.first)
        val callerSocket = connect(caller)
        callerSocket.send(Frame.Text(
            """{"type":"call_control","action":"HANGUP","recipientId":"${recipient.first}","timestamp":${System.currentTimeMillis()}}""",
        ))
        withTimeout(5_000) {
            while (queue(recipient.first).map(MessageTypes::extract) != listOf("call_control")) delay(10)
        }
        assertFalse(manager.hasActiveCallSession(caller.first, recipient.first))
        val foreground = connect(recipient)
        assertEquals("call_control", MessageTypes.extract(foreground.nextText()))
        assertNull(withTimeoutOrNull(200) { foreground.incoming.receive() })
        foreground.close()
        background.close()
        callerSocket.close()
    }

    @Test
    fun `invalid capability is rejected without registering a socket`() = scenario { manager, _ ->
        val recipient = account()
        val rejected = connect(recipient, "invalid")
        withTimeout(5_000) { rejected.incoming.receiveCatching() }
        assertFalse(manager.isOnline(recipient.first))
        rejected.close()
    }
}
