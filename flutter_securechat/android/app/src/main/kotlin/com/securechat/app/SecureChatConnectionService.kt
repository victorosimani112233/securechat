package com.securechat.app

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.OutcomeReceiver
import android.telecom.CallAudioState
import android.telecom.CallEndpoint
import android.telecom.CallEndpointException
import android.telecom.Connection
import android.telecom.ConnectionRequest
import android.telecom.ConnectionService
import android.telecom.DisconnectCause
import android.telecom.PhoneAccount
import android.telecom.TelecomManager
import android.telecom.VideoProfile
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executor

class SecureChatConnectionService : ConnectionService() {
    companion object {
        const val EXTRA_CALL_ID = "securechat.call_id"
        const val EXTRA_INCLUDE_IN_HISTORY = "securechat.include_in_history"
        const val EXTRA_PEER_ID = "securechat.peer_id"
        const val EXTRA_PEER_NAME = "securechat.peer_name"
        const val EXTRA_HAS_VIDEO = "securechat.has_video"
        const val EXTRA_REDACT_IDENTITY = "securechat.redact_identity"
    }

    private val callNotifications by lazy {
        SecureChatCallNotificationManager(applicationContext)
    }

    override fun onCreate() {
        super.onCreate()
        callNotifications.ensureChannels()
    }

    override fun onDestroy() {
        allConnections.filterIsInstance<SecureChatConnection>().forEach { it.releaseProximity() }
        super.onDestroy()
    }

    override fun onCreateIncomingConnection(
        connectionManagerPhoneAccount: android.telecom.PhoneAccountHandle?,
        request: ConnectionRequest
    ): Connection = createConnection(request, incoming = true)

    override fun onCreateOutgoingConnection(
        connectionManagerPhoneAccount: android.telecom.PhoneAccountHandle?,
        request: ConnectionRequest
    ): Connection = createConnection(request, incoming = false)

    private fun createConnection(request: ConnectionRequest, incoming: Boolean): Connection {
        val requestExtras = request.extras ?: Bundle.EMPTY
        val extras = requestExtras.getBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS) ?: requestExtras
        val explicitId = extras.getString(EXTRA_CALL_ID)
        val legacyHandle = request.address?.takeIf { it.scheme == "securechat" }?.schemeSpecificPart
        val requestedId = explicitId ?: legacyHandle
        val rejected = if (incoming) NativeCallRegistry.takeEarlyRejection(requestedId) else null
        if (rejected == null && requestedId != null && NativeCallRegistry.isEndedOffer(requestedId)) {
            return Connection.createCanceledConnection()
        }
        val remembered = rejected ?: NativeCallRegistry.findByCallId(requestedId)
            ?: if (explicitId == null) NativeCallRegistry.findByPeer(legacyHandle) else null
        val callId = remembered?.callId ?: extras.getString(EXTRA_CALL_ID).orEmpty()
        val peerId = remembered?.peerId
            ?: extras.getString(EXTRA_PEER_ID)
            ?: request.address?.schemeSpecificPart.orEmpty()
        val peerName = remembered?.peerName ?: extras.getString(EXTRA_PEER_NAME) ?: peerId
        val hasVideo = remembered?.hasVideo
            ?: extras.getBoolean(EXTRA_HAS_VIDEO, false)
        val redactIdentity = remembered?.redactIdentity
            ?: extras.getBoolean(EXTRA_REDACT_IDENTITY, true)
        val unlockedPeerName = remembered?.unlockedPeerName ?: peerName
        if (callId.isBlank()) {
            return Connection.createFailedConnection(
                DisconnectCause(DisconnectCause.ERROR, "Missing SecureChat call id")
            )
        }
        val info = NativeCallInfo(callId, peerId, peerName, hasVideo, redactIdentity, unlockedPeerName)
        if (rejected == null) {
            NativeCallRegistry.remember(callId, peerId, peerName, hasVideo, redactIdentity, unlockedPeerName)
        }
        val connection = SecureChatConnection(
            info, callNotifications, SecureChatProximityController.create(applicationContext),
            extras.getBoolean(EXTRA_INCLUDE_IN_HISTORY, request.address?.scheme == PhoneAccount.SCHEME_SIP)
        ).apply {
            connectionProperties = Connection.PROPERTY_SELF_MANAGED
            connectionCapabilities = Connection.CAPABILITY_MUTE
            promote(info)
            if (incoming) setRinging() else setDialing()
        }
        if (rejected == null) {
            NativeCallRegistry.bind(callId, connection)
        } else {
            // Return a real incoming Connection before sending the user's
            // disconnect. Telecom cannot log a canceled creation as a decline.
            Handler(Looper.getMainLooper()).post { connection.disconnect(DisconnectCause.REJECTED) }
        }
        return connection
    }
}

internal class SecureChatConnection(
    initialInfo: NativeCallInfo,
    private val notifications: SecureChatCallNotificationManager,
    private val proximity: SecureChatProximityController,
    private val includeInHistory: Boolean
) : Connection() {
    private var info = initialInfo
    private var availableEndpoints: List<CallEndpoint> = emptyList()
    private var isEarpiece = false

    init {
        setAudioModeIsVoip(true)
    }

    override fun onAnswer(videoState: Int) {
        setActive()
        notifications.showConnecting(info)
        NativeCallRegistry.emit("answer", info.callId)
    }

    override fun onAnswer() = onAnswer(VideoProfile.STATE_AUDIO_ONLY)

    override fun onReject() {
        NativeCallRegistry.emit("end", info.callId)
        disconnect(DisconnectCause.REJECTED)
    }

    override fun onDisconnect() {
        NativeCallRegistry.emit("end", info.callId)
        disconnect(DisconnectCause.LOCAL)
    }

    override fun onAbort() = onDisconnect()

    override fun onStateChanged(state: Int) {
        updateProximity()
    }

    private fun updateProximity() {
        proximity.update(
            isVoiceCall = !info.hasVideo,
            isCallActive = state == STATE_ACTIVE || state == STATE_DIALING,
            isEarpiece = isEarpiece
        )
    }

    fun releaseProximity() = proximity.close()

    override fun onCallAudioStateChanged(state: android.telecom.CallAudioState?) {
        if (state != null) {
            isEarpiece = state.route == CallAudioState.ROUTE_EARPIECE
            updateProximity()
            NativeCallRegistry.emit(if (state.isMuted) "mute" else "unmute", info.callId)
            NativeCallRegistry.emit(
                if (state.route and CallAudioState.ROUTE_SPEAKER != 0) "speakerOn"
                else "speakerOff",
                info.callId
            )
        }
    }

    override fun onAvailableCallEndpointsChanged(endpoints: List<CallEndpoint>) {
        availableEndpoints = endpoints.toList()
    }

    override fun onCallEndpointChanged(endpoint: CallEndpoint) {
        isEarpiece = endpoint.endpointType == CallEndpoint.TYPE_EARPIECE
        updateProximity()
        NativeCallRegistry.emit(
            if (endpoint.endpointType == CallEndpoint.TYPE_SPEAKER) "speakerOn"
            else "speakerOff",
            info.callId
        )
    }

    fun requestSpeaker(
        enabled: Boolean,
        executor: Executor,
        completion: (Boolean) -> Unit
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val endpoint = preferredEndpoint(enabled)
            if (endpoint != null) {
                requestCallEndpointChange(
                    endpoint,
                    executor,
                    object : OutcomeReceiver<Void, CallEndpointException> {
                        override fun onResult(result: Void?) = completion(true)
                        override fun onError(error: CallEndpointException) = completion(false)
                    }
                )
                return
            }
        }
        completion(requestLegacyAudioRoute(enabled))
    }

    private fun requestLegacyAudioRoute(enabled: Boolean): Boolean {
        val supported = callAudioState?.supportedRouteMask ?: return false
        val candidates = if (enabled) {
            intArrayOf(CallAudioState.ROUTE_SPEAKER)
        } else {
            intArrayOf(
                CallAudioState.ROUTE_BLUETOOTH,
                CallAudioState.ROUTE_WIRED_HEADSET,
                CallAudioState.ROUTE_EARPIECE
            )
        }
        val route = candidates.firstOrNull { supported and it != 0 } ?: return false
        @Suppress("DEPRECATION")
        setAudioRoute(route)
        return true
    }

    private fun preferredEndpoint(speaker: Boolean): CallEndpoint? {
        val types = if (speaker) {
            intArrayOf(CallEndpoint.TYPE_SPEAKER)
        } else {
            intArrayOf(
                CallEndpoint.TYPE_BLUETOOTH,
                CallEndpoint.TYPE_WIRED_HEADSET,
                CallEndpoint.TYPE_EARPIECE
            )
        }
        for (type in types) {
            val endpoint = availableEndpoints.firstOrNull { it.endpointType == type }
            if (endpoint != null) return endpoint
        }
        return null
    }

    fun promote(replacement: NativeCallInfo) {
        info = replacement
        updateProximity()
        setAddress(replacement.telecomAddress(includeInHistory),
            if (!includeInHistory && replacement.redactIdentity) TelecomManager.PRESENTATION_RESTRICTED
            else TelecomManager.PRESENTATION_ALLOWED)
        setCallerDisplayName(
            if (replacement.redactIdentity) "Elçim araması" else replacement.peerName,
            if (replacement.redactIdentity) TelecomManager.PRESENTATION_RESTRICTED
            else TelecomManager.PRESENTATION_ALLOWED
        )
        videoState = if (replacement.hasVideo) {
            VideoProfile.STATE_BIDIRECTIONAL
        } else {
            VideoProfile.STATE_AUDIO_ONLY
        }
    }

    fun disconnect(cause: Int) {
        releaseProximity()
        notifications.cancel(info.callId)
        setDisconnected(DisconnectCause(cause))
        destroy()
        NativeCallRegistry.markEndedOffer(info.callId)
        NativeCallRegistry.remove(info.callId)
    }
}

internal data class NativeCallInfo(
    val callId: String,
    val peerId: String,
    val peerName: String,
    val hasVideo: Boolean,
    val redactIdentity: Boolean,
    val unlockedPeerName: String = peerName
) {
    // Keep an opted-out call private even if the user opts in during the call.
    fun telecomAddress(includeInHistory: Boolean): Uri {
        if (!includeInHistory) return Uri.fromParts("securechat", callId, null)
        val label = if (redactIdentity) "Elçim" else peerName
        val user = label.take(80).map { if (it.isLetterOrDigit()) it else '-' }
            .joinToString("").trim('-').ifEmpty { "Elçim" }
        return Uri.fromParts(PhoneAccount.SCHEME_SIP, "$user@elcim.invalid", null)
    }
}

internal object NativeCallRegistry {
    private val pendingAnswers = ConcurrentHashMap.newKeySet<String>()
    data class HintPromotion(val hintId: String, val action: String?)

    private data class PendingHint(val callId: String, val createdAt: Long)

    private val calls = ConcurrentHashMap<String, NativeCallInfo>()
    private val connections = ConcurrentHashMap<String, SecureChatConnection>()
    private val aliases = ConcurrentHashMap<String, String>()
    private val hintActions = ConcurrentHashMap<String, String>()
    private val endedOffers = ConcurrentHashMap<String, Long>()
    private data class EarlyRejection(val info: NativeCallInfo, val timestamp: Long)
    private val earlyRejections = mutableMapOf<String, EarlyRejection>()
    private val pendingActions = ArrayDeque<Pair<String, String>>()
    private val mainHandler by lazy {
        runCatching { Looper.getMainLooper()?.let { Handler(it) } }.getOrNull()
    }
    private var hintExpiryTask: Runnable? = null
    @Volatile private var pendingHint: PendingHint? = null
    @Volatile private var emitter: ((String, String) -> Unit)? = null

    fun attach(value: (String, String) -> Unit) {
        val pending = synchronized(this) {
            emitter = value
            pendingActions.toList().also { pendingActions.clear() }
        }
        for ((action, callId) in pending) value(action, callId)
    }

    fun detach() {
        synchronized(this) { emitter = null }
    }

    fun emit(action: String, callId: String) {
        if (pendingHint?.callId == callId) {
            if (action == "answer" || action == "end") hintActions[callId] = action
            if (action == "end") markEndedOffer(callId)
            // Bildirime dokunuldugunda veya cevaplandiginda Dart motoru hemen
            // arama ekranina gecmeli ve teklifi cekmek icin baglanmalidir.
            if (action == "open" || action == "answer") {
                emitResolved("open", callId)
                emitWake(callId)
            }
            return
        }
        emitResolved(action, resolve(callId))
    }

    /**
     * Arka planda yasayan ana Flutter motorunu gelen cagri teklifini cozmesi
     * icin uyandirir. Motor calismiyorsa bayat wake olayi kuyruga birikmez.
     */
    fun emitWake(callId: String) {
        val current = synchronized(this) { emitter }
        current?.invoke("wake", callId)
    }

    fun emitResolved(action: String, callId: String) {
        val current = synchronized(this) {
            emitter.also {
                if (it == null) {
                    if (pendingActions.size == 8) pendingActions.removeFirst()
                    pendingActions.addLast(action to callId)
                }
            }
        }
        current?.invoke(action, callId)
    }

    @Synchronized
    fun isEndedOffer(callId: String): Boolean {
        if (!callId.startsWith(OFFER_PREFIX)) return false
        pruneEndedOffersLocked()
        return endedOffers.containsKey(callId)
    }

    @Synchronized
    fun markEndedOffer(callId: String) {
        if (!callId.startsWith(OFFER_PREFIX)) return
        val now = System.currentTimeMillis()
        pruneEndedOffersLocked(now)
        endedOffers[callId] = now
    }

    private fun pruneEndedOffersLocked(now: Long = System.currentTimeMillis()) {
        endedOffers.entries.removeIf { now - it.value >= HINT_LIFETIME_MS }
    }

    @Synchronized
    fun rememberHint(info: NativeCallInfo, cancelReplaced: (String) -> Unit = {}): Boolean {
        val now = System.currentTimeMillis()
        pruneEndedOffersLocked(now)
        if (info.callId.startsWith(OFFER_PREFIX) && endedOffers.containsKey(info.callId)) {
            return false
        }
        val current = pendingHint
        if (calls.containsKey(info.callId) || current?.callId == info.callId) return false
        // Older pushes lack an offer reference. Keep a resolved incoming call intact.
        if (info.callId.startsWith("push:") && calls.keys.any { it.startsWith(OFFER_PREFIX) && it != current?.callId }) return false
        cancelHintExpiryLocked()
        if (current != null) {
            markEndedOffer(current.callId)
            cancelReplaced(current.callId)
            calls.remove(current.callId)
            connections.remove(current.callId)?.disconnect(DisconnectCause.CANCELED)
            hintActions.remove(current.callId)
        }
        pendingHint = PendingHint(info.callId, now)
        calls[info.callId] = info
        return true
    }

    /**
     * Bildirim uzerindeki `setTimeoutAfter(60_000)` ile hizali olarak 60 sn
     * sonunda terfi etmemis bekleyen arama kaydini ve Telecom oturumunu
     * birlikte temizler.
     */
    @Synchronized
    fun scheduleHintExpiry(
        context: Context,
        callId: String,
        delayMs: Long = HINT_LIFETIME_MS
    ) {
        if (pendingHint?.callId != callId) return
        cancelHintExpiryLocked()
        val appContext = context.applicationContext
        val task = Runnable { expireHintIfCurrent(appContext, callId) }
        hintExpiryTask = task
        mainHandler?.postDelayed(task, delayMs)
    }

    fun expireHintIfCurrent(context: Context, callId: String): Boolean {
        val expired = synchronized(this) {
            val hint = pendingHint ?: return false
            if (hint.callId != callId) return false
            cancelHintExpiryLocked()
            pendingHint = null
            calls.remove(hint.callId)
            hintActions.remove(hint.callId)
            markEndedOffer(hint.callId)
            connections.remove(hint.callId)
        }
        expired?.disconnect(DisconnectCause.CANCELED)
        SecureChatCallNotificationManager(context.applicationContext).cancel(callId)
        return true
    }

    private fun cancelHintExpiryLocked() {
        hintExpiryTask?.let { mainHandler?.removeCallbacks(it) }
        hintExpiryTask = null
    }

    /**
     * Push ile kimliksiz calmaya baslamis cagriyi yalniz eslesen arama
     * referansi icin kapatir. A aramasinin gecikmis iptali once gelse bile
     * kisa sure hatirlanir ve 5-6 sn sonra baslayan B aramasini susturamaz.
     */
    @Synchronized
    fun dismissHint(expectedCallId: String?): String? {
        val now = System.currentTimeMillis()
        pruneEndedOffersLocked(now)
        if (expectedCallId != null && expectedCallId.startsWith(OFFER_PREFIX)) {
            endedOffers[expectedCallId] = now
        }
        val hint = pendingHint ?: return null
        // A legacy/untagged cancellation cannot identify a newer ring.
        if (hint.callId != expectedCallId) return null
        cancelHintExpiryLocked()
        pendingHint = null
        calls.remove(hint.callId)
        hintActions.remove(hint.callId)
        connections.remove(hint.callId)?.disconnect(DisconnectCause.CANCELED)
        return hint.callId
    }

    @Synchronized
    fun promoteHint(info: NativeCallInfo): HintPromotion? {
        val now = System.currentTimeMillis()
        pruneEndedOffersLocked(now)
        val hint = pendingHint ?: return null
        if (now - hint.createdAt > HINT_LIFETIME_MS) {
            cancelHintExpiryLocked()
            pendingHint = null
            calls.remove(hint.callId)
            hintActions.remove(hint.callId)
            connections.remove(hint.callId)?.disconnect(DisconnectCause.CANCELED)
            return null
        }
        if (hint.callId.startsWith(OFFER_PREFIX) && hint.callId != info.callId) {
            return null
        }
        cancelHintExpiryLocked()
        pendingHint = null
        calls.remove(hint.callId)
        calls[info.callId] = info
        aliases[hint.callId] = info.callId
        connections.remove(hint.callId)?.let { connection ->
            connection.promote(info)
            connections[info.callId] = connection
        }
        return HintPromotion(hint.callId, hintActions.remove(hint.callId))
    }
    fun remember(
        callId: String,
        peerId: String,
        peerName: String,
        hasVideo: Boolean,
        redactIdentity: Boolean,
        unlockedPeerName: String = peerName
    ) {
        calls[callId] = NativeCallInfo(
            callId,
            peerId,
            peerName,
            hasVideo,
            redactIdentity,
            unlockedPeerName
        )
    }
    fun findByCallId(callId: String?): NativeCallInfo? = callId?.let {
        calls[resolve(it)]
    }
    fun hasOtherCall(callId: String) = calls.keys.any { it != resolve(callId) }
    fun findByPeer(peerId: String?): NativeCallInfo? =
        calls.values.firstOrNull { it.peerId == peerId }
    fun bind(callId: String, connection: SecureChatConnection) {
        connections[resolve(callId)] = connection
        if (pendingAnswers.remove(resolve(callId))) connection.onAnswer()
    }
    fun connectionFor(callId: String): SecureChatConnection? = connections[resolve(callId)]
    fun setActive(callId: String) { connectionFor(callId)?.setActive() }
    fun answer(callId: String) {
        val id = resolve(callId)
        if (!calls.containsKey(id)) return
        val connection = connections[id]
        if (connection != null) connection.onAnswer() else pendingAnswers.add(id)
    }
    fun setSpeaker(
        callId: String,
        enabled: Boolean,
        executor: Executor,
        completion: (Boolean) -> Unit
    ) {
        val connection = connectionFor(callId)
        if (connection == null) {
            completion(false)
            return
        }
        connection.requestSpeaker(enabled, executor, completion)
    }
    fun declineFromNotification(callId: String): Boolean {
        if (findByCallId(callId) == null) return false
        val connection = connectionFor(callId)
        if (connection != null && connection.state != Connection.STATE_RINGING) return false
        emit("end", callId)
        end(callId, DisconnectCause.REJECTED)
        return true
    }

    @Synchronized
    fun takeEarlyRejection(id: String?): NativeCallInfo? {
        if (id == null) return null
        val rejection = earlyRejections.remove(id) ?: return null
        return rejection.info.takeIf { System.currentTimeMillis() - rejection.timestamp < HINT_LIFETIME_MS }
    }

    @Synchronized
    fun end(callId: String, cause: Int = DisconnectCause.LOCAL) {
        val id = resolve(callId)
        markEndedOffer(id)
        val connection = connections[id]
        if (connection != null) {
            connection.disconnect(cause)
        } else {
            val info = calls[id]
            if (cause == DisconnectCause.REJECTED && info != null) {
                val now = System.currentTimeMillis()
                earlyRejections.entries.removeIf { now - it.value.timestamp >= HINT_LIFETIME_MS }
                val originalId = aliases.entries.firstOrNull { it.value == id }?.key ?: id
                earlyRejections[originalId] = EarlyRejection(info, now)
            }
            remove(id)
        }
    }
    fun remove(callId: String) {
        val resolved = resolve(callId)
        pendingAnswers.remove(resolved)
        connections.remove(resolved)
        if (pendingHint?.callId != callId) calls.remove(resolved)
        aliases.entries.removeIf { it.key == callId || it.value == resolved }
    }

    private fun resolve(callId: String): String = aliases[callId] ?: callId

    private const val HINT_LIFETIME_MS = 60_000L
    private const val OFFER_PREFIX = "offer-"
}
