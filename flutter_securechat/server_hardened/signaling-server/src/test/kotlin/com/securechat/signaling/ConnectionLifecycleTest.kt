package com.securechat.signaling

import io.ktor.websocket.Frame
import io.ktor.websocket.WebSocketExtension
import io.ktor.websocket.WebSocketSession
import io.ktor.websocket.readText
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.util.UUID
import kotlin.coroutines.CoroutineContext

/**
 * Baglanti yasam dongusu.
 *
 * Ayni kullanici yeniden baglandiginda eski soketin `finally` blogu
 * `removeConnection` cagirir. Kosulsuz `remove`, o anda haritada duran
 * **yeni** soketi silerdi: kullanici bagliyken cevrimdisi gorunur, kendisine
 * yonlendirilen mesajlar offline kuyruga duserdi. Kapasite kontrolu de kilit
 * disindaydi; es zamanli iki baglanti ayni "yer var" okumasini paylasabilirdi.
 */
class ConnectionLifecycleTest {

    private class FakeSession : WebSocketSession {
        override val coroutineContext: CoroutineContext = Job() + Dispatchers.Unconfined
        override val incoming = Channel<Frame>(Channel.UNLIMITED)
        override val outgoing = Channel<Frame>(Channel.UNLIMITED)
        override val extensions: List<WebSocketExtension<*>> = emptyList()
        override var maxFrameSize: Long = Long.MAX_VALUE
        override var masking: Boolean = false
        var pauseNextSend: CompletableDeferred<Unit>? = null

        override suspend fun send(frame: Frame) {
            val pause = pauseNextSend
            pauseNextSend = null
            pause?.await()
            outgoing.trySend(frame)
        }

        override suspend fun flush() = Unit

        @Deprecated(
            "Use cancel() instead.",
            replaceWith = ReplaceWith("cancel()", "kotlinx.coroutines.cancel"),
        )
        override fun terminate() {
            outgoing.close()
            incoming.close()
        }
    }

    private val manager = ConnectionManager()
    private val user = UUID.randomUUID().toString()

    @Test
    fun `a fresh connection is accepted and reported online`() = runBlocking {
        val session = FakeSession()

        assertTrue(manager.addConnection(user, session))
        assertTrue(manager.isOnline(user))
        assertEquals(session, manager.connections()[user])
    }

    @Test
    fun `a live only ciphertext reaches a connected recipient without an ACK token`() = runBlocking {
        val session = FakeSession()
        assertTrue(manager.addConnection(user, session))
        val message = """{"type":"encrypted_message","envelope":"AAAA","liveOnly":true}"""

        manager.routeMessage(user, message)

        val frame = session.outgoing.tryReceive().getOrNull() as? Frame.Text
        assertEquals(message, frame?.readText())
    }

    @Test
    fun `a stale socket close does not evict the reconnected socket`() = runBlocking {
        val old = FakeSession()
        val new = FakeSession()
        assertTrue(manager.addConnection(user, old))
        assertTrue(manager.addConnection(user, new))

        // Eski soketin `finally` blogu simdi calisiyor.
        manager.removeConnection(user, old)

        assertTrue(manager.isOnline(user), "yeni baglanti silinmis olmamali")
        assertEquals(new, manager.connections()[user])
    }

    @Test
    fun `closing the current socket does take the user offline`() = runBlocking {
        val session = FakeSession()
        manager.addConnection(user, session)

        manager.removeConnection(user, session)

        assertFalse(manager.isOnline(user))
    }

    @Test
    fun `replaced socket loses foreground presence until the new socket declares it`() = runBlocking {
        val old = FakeSession()
        val replacement = FakeSession()
        val watcher = FakeSession()
        val watcherId = UUID.randomUUID().toString()
        fun nextOnline(): Boolean {
            val frame = watcher.outgoing.tryReceive().getOrNull() as? Frame.Text
            assertNotNull(frame, "An open chat must receive presence changes without resubscribing")
            val state = Json.parseToJsonElement(requireNotNull(frame).readText()).jsonObject
            assertEquals(0L, state.getValue("lastSeen").jsonPrimitive.long)
            return state.getValue("isOnline").jsonPrimitive.boolean
        }

        manager.addConnection(user, old)
        manager.addConnection(watcherId, watcher)
        manager.handlePresenceUpdate(user, true, hideLastSeen = true, sourceSession = old)
        manager.subscribePresence(watcherId, user)
        assertTrue(nextOnline())

        manager.addConnection(user, replacement)
        assertFalse(nextOnline())
        manager.handlePresenceUpdate(user, true, sourceSession = old)
        manager.subscribePresence(watcherId, user)
        assertFalse(nextOnline())

        manager.handlePresenceUpdate(user, true, hideLastSeen = true, sourceSession = replacement)
        assertTrue(nextOnline())
        manager.removeConnection(user, old)
        manager.subscribePresence(watcherId, user)
        assertTrue(nextOnline())
        assertTrue(watcher.outgoing.tryReceive().isFailure)
    }

    @Test
    fun `a slow viewer neither blocks admission nor receives stale offline after new foreground`() = runBlocking {
        withTimeout(5_000) {
            val watcherId = UUID.randomUUID().toString()
            val watcher = FakeSession()
            val old = FakeSession()
            val replacement = FakeSession()
            manager.addConnection(watcherId, watcher)
            manager.addConnection(user, old)
            manager.handlePresenceUpdate(user, true, sourceSession = old)
            manager.subscribePresence(watcherId, user)
            watcher.outgoing.receive()

            val release = CompletableDeferred<Unit>()
            watcher.pauseNextSend = release
            try {
                assertTrue(manager.addConnection(user, replacement))
                val visible = async(start = CoroutineStart.UNDISPATCHED) {
                    manager.handlePresenceUpdate(user, true, sourceSession = replacement)
                }
                release.complete(Unit)
                visible.await()
                val updates = List(2) {
                    val frame = watcher.outgoing.receive() as Frame.Text
                    Json.parseToJsonElement(frame.readText()).jsonObject.getValue("isOnline").jsonPrimitive.boolean
                }
                assertEquals(listOf(false, true), updates)
            } finally {
                release.complete(Unit)
            }
        }
    }

    @Test
    fun `disconnect announces offline even when last seen is hidden`() = runBlocking {
        val watched = FakeSession()
        val watcher = FakeSession()
        val watcherId = UUID.randomUUID().toString()
        assertTrue(manager.addConnection(user, watched))
        assertTrue(manager.addConnection(watcherId, watcher))
        manager.handlePresenceUpdate(user, isOnline = true, hideLastSeen = true)
        assertTrue(manager.subscribePresence(watcherId, user))
        val initial = Json.parseToJsonElement((watcher.outgoing.receive() as Frame.Text).readText()).jsonObject
        assertTrue(initial.getValue("isOnline").jsonPrimitive.boolean)

        manager.removeConnection(user, watched)

        val update = watcher.outgoing.tryReceive().getOrNull() as? Frame.Text
        assertNotNull(update, "An open chat needs the offline update without resubscribing")
        val offline = Json.parseToJsonElement(requireNotNull(update).readText()).jsonObject
        assertFalse(offline.getValue("isOnline").jsonPrimitive.boolean)
        assertTrue(offline.getValue("hideLastSeen").jsonPrimitive.boolean)
        assertEquals(0L, offline.getValue("lastSeen").jsonPrimitive.long)
    }

    @Test
    fun `an unconditional remove still works for server initiated teardown`() = runBlocking {
        val session = FakeSession()
        manager.addConnection(user, session)

        // session=null: sunucu tarafli kapatma, hangi soket oldugu onemsiz.
        manager.removeConnection(user, null)

        assertFalse(manager.isOnline(user))
    }

    @Test
    fun `removing an unknown user is a no-op`() = runBlocking {
        manager.removeConnection(UUID.randomUUID().toString(), FakeSession())

        assertEquals(0, manager.getOnlineCount())
    }

    @Test
    fun `reconnecting the same user does not inflate the online count`() = runBlocking {
        repeat(5) { assertTrue(manager.addConnection(user, FakeSession())) }

        assertEquals(1, manager.getOnlineCount())
    }

    @Test
    fun `presence subscriptions survive a stale socket close`() = runBlocking {
        val watcher = UUID.randomUUID().toString()
        val old = FakeSession()
        val new = FakeSession()
        manager.addConnection(watcher, old)
        assertTrue(manager.subscribePresence(watcher, user))
        manager.addConnection(watcher, new)

        manager.removeConnection(watcher, old)

        // Abonelik temizligi yalniz gercekten kopan oturum icin yapilmali;
        // aksi halde canli oturumun abonelikleri sessizce dusurulurdu.
        assertEquals(1, manager.subscriptionCount(watcher))
    }

    @Test
    fun `a genuine close does clear the subscriptions`() = runBlocking {
        val watcher = UUID.randomUUID().toString()
        val session = FakeSession()
        manager.addConnection(watcher, session)
        manager.subscribePresence(watcher, user)

        manager.removeConnection(watcher, session)

        assertEquals(0, manager.subscriptionCount(watcher))
    }

    @Test
    fun `one user disconnecting does not affect another`() = runBlocking {
        val other = UUID.randomUUID().toString()
        val mine = FakeSession()
        val theirs = FakeSession()
        manager.addConnection(user, mine)
        manager.addConnection(other, theirs)

        manager.removeConnection(user, mine)

        assertFalse(manager.isOnline(user))
        assertTrue(manager.isOnline(other))
        assertEquals(1, manager.getOnlineCount())
    }

    @Test
    fun `a shutting down server refuses new connections`() = runBlocking {
        val closing = ConnectionManager()
        isShuttingDown.set(true)
        try {
            assertFalse(closing.addConnection(user, FakeSession()))
            assertFalse(closing.isOnline(user))
        } finally {
            isShuttingDown.set(false)
        }
    }
}
