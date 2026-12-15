package com.securechat.app

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Bundle
import android.os.Build
import android.os.PowerManager
import android.provider.ContactsContract
import android.provider.Settings
import android.provider.MediaStore
import android.telecom.DisconnectCause
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

class MainActivity : FlutterFragmentActivity() {
    private val videoEffects = CallVideoEffects()
    private var shortcutChannel: MethodChannel? = null
    private var pendingShortcut: String? = null

    private fun installShortcuts() {
        val actions = listOf(
            Triple("chat", R.string.shortcut_chat, android.R.drawable.ic_menu_send),
            Triple("notes", R.string.shortcut_notes, android.R.drawable.ic_menu_edit),
            Triple("calls", R.string.shortcut_calls, android.R.drawable.ic_menu_call)
        )
        val manager = getSystemService(android.content.pm.ShortcutManager::class.java) ?: return
        if (!getSystemService(android.os.UserManager::class.java).isUserUnlocked) return
        val items = actions.take(manager.maxShortcutCountPerActivity).map { (id, label, icon) ->
            android.content.pm.ShortcutInfo.Builder(this, id)
                .setShortLabel(getString(label))
                .setIcon(android.graphics.drawable.Icon.createWithResource(this, icon))
                .setIntent(Intent(this, MainActivity::class.java).setAction("$packageName.shortcut.$id"))
                .build()
        }
        runCatching {
            val current = manager.dynamicShortcuts.associate { it.id to it.shortLabel.toString() }
            if (items.any { current[it.id] != it.shortLabel }) manager.dynamicShortcuts = items
        }
    }

    private fun receiveShortcut(source: Intent?) {
        val action = source?.action ?: return
        if (!action.startsWith("$packageName.shortcut.")) return
        val id = action.substringAfterLast('.')
        if (id !in setOf("chat", "notes", "calls")) return
        source.action = Intent.ACTION_MAIN
        pendingShortcut = id
        shortcutChannel?.invokeMethod("available", null)
    }

    private val channelName = "com.securechat/native"
    private val videoThumbnailExecutor = ThreadPoolExecutor(
        1, 1, 0L, TimeUnit.MILLISECONDS, ArrayBlockingQueue<Runnable>(24)
    )
    private val contactsPermissionRequest = 4102
    private var pendingContactsPermission: MethodChannel.Result? = null
    private lateinit var nativeChannel: MethodChannel
    private var pendingAuthentication: MethodChannel.Result? = null
    private var biometricPrompt: BiometricPrompt? = null
    private val legacyRoomExporter by lazy { LegacyRoomExporter(applicationContext) }
    private val callNotifications by lazy {
        SecureChatCallNotificationManager(applicationContext)
    }
    private val callTones by lazy {
        SecureChatCallTonePlayer(applicationContext)
    }

    private val incomingShare by lazy { IncomingShare(applicationContext) }
    private var shareChannel: MethodChannel? = null

    private fun receiveShare(source: Intent?) {
        if (source?.action != Intent.ACTION_SEND && source?.action != Intent.ACTION_SEND_MULTIPLE) return
        val request = Intent(source)
        source.action = null
        try {
            shareImports.execute {
                try {
                    incomingShare.import(request)
                    runOnUiThread { shareChannel?.invokeMethod("ready", null) }
                } catch (_: Exception) {
                    runOnUiThread { showShareError() }
                }
            }
        } catch (_: RejectedExecutionException) {
            showShareError()
        }
    }

    private fun showShareError() {
        android.widget.Toast.makeText(this, R.string.share_import_failed, android.widget.Toast.LENGTH_LONG).show()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyScreenProtectionPolicy()
        handleCallNotificationIntent(intent)
        if (savedInstanceState == null) {
            receiveShare(intent)
            receiveShortcut(intent)
        }
        installShortcuts()
    }

    private fun updateReadMessageBadge(arguments: Any?) {
        val args = arguments as? Map<*, *> ?: return
        val manager = getSystemService(NotificationManager::class.java)
        val counts = mapOf(args["chatId"] to args["unread"], args["summaryId"] to args["total"])
        val asOf = (args["asOf"] as? Number)?.toLong() ?: return
        for (row in manager.activeNotifications) {
            val n = counts[row.id] as? Int ?: continue
            val posted = row.notification
            if (row.postTime > asOf || posted.category != android.app.Notification.CATEGORY_MESSAGE ||
                !posted.channelId.startsWith("elcim_messages") || posted.channelId.contains("_invitation")) continue
            if (n == 0) {
                manager.cancel(row.tag, row.id)
            } else if (posted.number != n) {
                val builder = android.app.Notification.Builder.recoverBuilder(this, posted)
                    .setNumber(n).setOnlyAlertOnce(true)
                if (row.id == args["summaryId"]) {
                    (args["summary"] as? String)?.let { builder.setContentText(it) }
                }
                manager.notify(row.tag, row.id, builder.build())
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveShortcut(intent)
        handleCallNotificationIntent(intent)
        receiveShare(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shortcutChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.elcim/shortcuts").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "consume") {
                    val action = pendingShortcut
                    pendingShortcut = null
                    result.success(action)
                } else {
                    result.notImplemented()
                }
            }
        }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.elcim/share").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "directory") result.success(incomingShare.directory.absolutePath)
                else result.notImplemented()
            }
        }
        nativeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        nativeChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startProjection" -> ScreenShareService.start(this) { result.success(it) }
                    "stopProjection" -> {
                        stopService(Intent(this, ScreenShareService::class.java))
                        result.success(null)
                    }
                    "enterVideoPip" -> {
                        val supported = packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                        val params = android.app.PictureInPictureParams.Builder()
                            .setAspectRatio(android.util.Rational(9, 16)).build()
                        result.success(supported && runCatching { enterPictureInPictureMode(params) }.getOrDefault(false))
                    }
                    "videoBlur" -> {
                        val plugin = flutterEngine.plugins.get(com.cloudwebrtc.webrtc.FlutterWebRTCPlugin::class.java)
                            as? com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
                        val track = plugin?.getLocalTrack(call.argument<String>("id") ?: "")
                            as? com.cloudwebrtc.webrtc.video.LocalVideoTrack
                        result.success(videoEffects.set(track, call.argument<Boolean>("enabled") == true))
                    }
                    "clearVideoEffects" -> {
                        videoEffects.clear()
                        if (isInPictureInPictureMode) moveTaskToBack(true)
                        result.success(null)
                    }
                    "enableScreenProtection" -> {
                        enableScreenProtection()
                        result.success(null)
                    }
                    "enableScreenProtectionForced" -> {
                        forcedScreenProtection++
                        enableScreenProtection()
                        result.success(null)
                    }
                    "releaseForcedScreenProtection" -> {
                        if (forcedScreenProtection > 0) forcedScreenProtection--
                        applyScreenProtectionPolicy()
                        result.success(null)
                    }
                    "setKeepScreenOn" -> {
                        // Yalniz bu pencere icin; cihazin ekran zaman asimi
                        // ayarina dokunulmaz.
                        val on = (call.arguments as? Map<*, *>)?.get("on") == true
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "updateReadMessageBadge" -> {
                        updateReadMessageBadge(call.arguments)
                        result.success(null)
                    }
                    "getSystemCallHistoryEnabled" -> result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                            SecureChatNativeCallController.systemCallHistoryEnabled(this) else null
                    )
                    "setSystemCallHistoryEnabled" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled != null && SecureChatNativeCallController.setSystemCallHistoryEnabled(this, enabled)) {
                            result.success(null)
                        } else {
                            result.error("CALL_HISTORY_PREFERENCE_FAILED", null, null)
                        }
                    }
                    "registerCallIntegration" -> registerCallIntegration(result)
                    "getOrCreatePushHintKey" -> getOrCreatePushHintKey(result)
                    "reportIncomingCall" -> reportIncomingCall(call.arguments, result)
                    "reportOutgoingCall" -> reportOutgoingCall(call.arguments, result)
                    "setNativeCallActive" -> updateNativeCall(call.arguments, true, result)
                    "answerNativeCall" -> {
                        val callId = (call.arguments as? Map<*, *>)?.get("callId")?.toString()
                        if (callId.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENTS", "callId is missing", null)
                        } else {
                            NativeCallRegistry.answer(callId)
                            NativeCallRegistry.findByCallId(callId)?.let { callNotifications.showConnecting(it) }
                            result.success(null)
                        }
                    }
                    "setCallSpeaker" -> setCallSpeaker(call.arguments, result)
                    // Kabul sonucunun bildirimi. Telecom'da kabul eylemi
                    // zaten senkron tamamlanir (iOS'taki CXAnswerCallAction
                    // bekletmesinin karsiligi yok), bu yuzden burada yalniz
                    // cagri durumu guncellenir: basarili ise etkin, degilse
                    // kapatilir.
                    "confirmNativeCallAnswered" -> updateNativeCall(call.arguments, true, result)
                    "reportNativeCallFailed" -> updateNativeCall(call.arguments, false, result)
                    "endNativeCall" -> updateNativeCall(call.arguments, false, result)
                    "dismissIncomingCallHint" -> {
                        val expectedCallId = call.argument<String>("callId")
                        NativeCallRegistry.dismissHint(expectedCallId)?.let(callNotifications::cancel)
                        result.success(null)
                    }
                    "startNativeCallRingback" -> result.success(callTones.startRingback())
                    "stopNativeCallTones" -> {
                        callTones.stop()
                        result.success(true)
                    }
                    "playNativeCallCue" -> {
                        val cue = (call.arguments as? Map<*, *>)?.get("cue")?.toString().orEmpty()
                        result.success(callTones.playCue(cue))
                    }
                    "authenticateLockedChat" -> authenticateLockedChat(call.arguments, result)
                    "getCallReadiness" -> getCallReadiness(result)
                    "openNotificationChannelSettings" -> openNotificationChannelSettings(call.arguments, result)
                    "openCallReadinessSetting" -> openCallReadinessSetting(call.arguments, result)
                    "openExternalUrl" -> openExternalUrl(call.arguments, result)
                    "addDeviceContact" -> addDeviceContact(call.arguments, result)
                    "composeInviteSms" -> composeInviteSms(call.arguments, result)
                    "shareInviteText" -> shareInviteText(call.arguments, result)
                    "getPermissionStatus" -> result.success(permissionStatus())
                    "requestContactsPermission" -> requestContactsPermission(result)
                    "readContacts" -> readContacts(result)
                    "lookupCallContact" -> lookupCallContact(call.argument<String>("phone"), result)
                    "openLocalFile" -> openLocalFile(call.arguments, result)
                    "localVideoThumbnail" -> localVideoThumbnail(call.arguments, result)
                    "shareLocalFile" -> shareLocalFile(call.arguments, result)
                    "getDiagnosticsMetadata" -> getDiagnosticsMetadata(result)
                    "exportLegacyRoomDatabase" -> runLegacyRoomOperation(result) {
                        legacyRoomExporter.export()
                    }
                    "archiveLegacyRoomDatabase" -> runLegacyRoomOperation(result) {
                        legacyRoomExporter.archiveAfterImport()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun runLegacyRoomOperation(
        result: MethodChannel.Result,
        operation: () -> Map<String, Any?>
    ) {
        Thread {
            try {
                val value = operation()
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("ROOM_MIGRATION_FAILED", error.message, null)
                }
            }
        }.start()
    }

    override fun onDestroy() {
        videoEffects.clear()
        videoThumbnailExecutor.shutdown()
        biometricPrompt?.cancelAuthentication()
        pendingAuthentication?.success(false)
        pendingAuthentication = null
        callTones.release()
        NativeCallRegistry.detach()
        super.onDestroy()
    }

    private fun authenticateLockedChat(arguments: Any?, result: MethodChannel.Result) {
        if (pendingAuthentication != null) {
            result.error("AUTH_IN_PROGRESS", "Authentication is already in progress", null)
            return
        }
        val manager = BiometricManager.from(this)
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL
        if (manager.canAuthenticate(authenticators) != BiometricManager.BIOMETRIC_SUCCESS) {
            result.error("AUTH_UNAVAILABLE", "No biometric or device credential is configured", null)
            return
        }
        pendingAuthentication = result
        val title = (arguments as? Map<*, *>)?.get("title")?.toString()
            ?.take(80)?.takeIf { it.isNotBlank() } ?: "Kilitli Sohbet"
        val prompt = BiometricPrompt(
            this,
            ContextCompat.getMainExecutor(this),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authenticationResult: BiometricPrompt.AuthenticationResult
                ) {
                    finishAuthentication(true)
                }

                override fun onAuthenticationError(
                    errorCode: Int,
                    errString: CharSequence
                ) {
                    finishAuthentication(false)
                }
            }
        )
        biometricPrompt = prompt
        prompt.authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setSubtitle("Bu sohbete erişmek için kimliğinizi doğrulayın")
                .setAllowedAuthenticators(authenticators)
                .build()
        )
    }

    private fun finishAuthentication(success: Boolean) {
        val result = pendingAuthentication ?: return
        pendingAuthentication = null
        biometricPrompt = null
        result.success(success)
    }

    private fun getCallReadiness(result: MethodChannel.Result) {
        val power = getSystemService(PowerManager::class.java)
        val battery = power?.isIgnoringBatteryOptimizations(packageName) == true
        val notification = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            "notApplicable"
        } else if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            "granted"
        } else {
            "denied"
        }
        val fullScreen = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            "notApplicable"
        } else if (getSystemService(NotificationManager::class.java)
                ?.canUseFullScreenIntent() == true
        ) {
            "granted"
        } else {
            "denied"
        }
        result.success(
            mapOf(
                "battery" to if (battery) "granted" else "denied",
                "fullScreenIntent" to fullScreen,
                "notification" to notification
            )
        )
    }

    /**
     * Bir bildirim kanalinin sistem ayarlarini acar.
     *
     * Android 8'den beri kanalin sesi olusturulduktan SONRA kod ile
     * degistirilemiyor; kullanicinin cihazindaki her sesi secebilmesinin
     * tek yolu bu ekran. Kanal henuz olusmamissa (o sesle hic bildirim
     * gelmemisse) sistem ekrani acamaz; o durumda uygulamanin genel
     * bildirim ayarlarina dusulur.
     */
    private fun openNotificationChannelSettings(arguments: Any?, result: MethodChannel.Result) {
        val channelId = (arguments as? Map<*, *>)?.get("channelId")?.toString().orEmpty()
        val manager = getSystemService(NotificationManager::class.java)
        val exists = channelId.isNotEmpty() &&
            manager?.getNotificationChannel(channelId) != null
        val intent = if (exists) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                putExtra(Settings.EXTRA_CHANNEL_ID, channelId)
            }
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
        }
        if (intent.resolveActivity(packageManager) == null) {
            result.success(false)
            return
        }
        try {
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    /** Gizlilik/sartlar sayfalari icin; yalniz https kabul edilir. */
    private fun openExternalUrl(arguments: Any?, result: MethodChannel.Result) {
        val uri = (arguments as? Map<*, *>)?.get("url")?.toString()?.let(Uri::parse)
        if (uri == null || uri.scheme != "https" || uri.host.isNullOrEmpty()) {
            result.success(false)
            return
        }
        val intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
        try {
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    /**
     * Sistemin "kisi ekle" ekranini ad ve numara dolu acar. Kaydi kullanici
     * sistem ekraninda yapar; uygulama WRITE_CONTACTS istemez ve rehbere
     * kendisi yazmaz.
     */
    /**
     * Davet metnini kullanicinin kendi SMS uygulamasinda acar. Mesaji
     * kullanici gonderir; uygulama SMS izni istemez, sunucuya bir sey gitmez.
     */
    private fun composeInviteSms(arguments: Any?, result: MethodChannel.Result) {
        val args = arguments as? Map<*, *>
        val phone = args?.get("phone")?.toString()?.trim().orEmpty()
        val body = args?.get("body")?.toString()?.trim().orEmpty()
        if (phone.isEmpty() || phone.length > 32 || body.isEmpty() || body.length > 1000) {
            result.success(false)
            return
        }
        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(phone)))
            .putExtra("sms_body", body)
        try {
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    /** Davet metnini sistemin paylasim ekraniyla baska bir uygulamaya verir. */
    private fun shareInviteText(arguments: Any?, result: MethodChannel.Result) {
        val text = (arguments as? Map<*, *>)?.get("text")?.toString()?.trim().orEmpty()
        val title = (arguments as? Map<*, *>)?.get("title")?.toString()?.trim().orEmpty()
        if (text.isEmpty() || text.length > 1000) {
            result.success(false)
            return
        }
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        try {
            startActivity(Intent.createChooser(intent, title.ifEmpty { null }))
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun addDeviceContact(arguments: Any?, result: MethodChannel.Result) {
        val args = arguments as? Map<*, *>
        val phone = args?.get("phone")?.toString()?.trim().orEmpty()
        val name = args?.get("name")?.toString()?.trim().orEmpty()
        if (phone.isEmpty() || phone.length > 32) {
            result.success(false)
            return
        }
        val intent = Intent(ContactsContract.Intents.Insert.ACTION).apply {
            type = ContactsContract.RawContacts.CONTENT_TYPE
            putExtra(ContactsContract.Intents.Insert.PHONE, phone)
            if (name.isNotEmpty()) putExtra(ContactsContract.Intents.Insert.NAME, name.take(100))
            // Kaydedince kisi ekrani yerine dogrudan uygulamaya donulur.
            putExtra("finishActivityOnSaveCompleted", true)
        }
        try {
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun openCallReadinessSetting(arguments: Any?, result: MethodChannel.Result) {
        val kind = (arguments as? Map<*, *>)?.get("kind")?.toString().orEmpty()
        val packageUri = Uri.parse("package:$packageName")
        val intent = when (kind) {
            // Play politikasi: FCM yuksek oncelikli mesaj kullanan uygulama
            // dogrudan muafiyet isteyemez; kullanici sistem listesinden secer.
            "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            "fullScreenIntent" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, packageUri)
            } else null
            "notification" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
            else -> null
        }
        if (intent == null || intent.resolveActivity(packageManager) == null) {
            result.success(false)
            return
        }
        try {
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun registerCallIntegration(result: MethodChannel.Result) {
        try {
            SecureChatNativeCallController.register(applicationContext)
            // Dart installs its MethodChannel handler before invoking this
            // method. Attaching earlier could drop a pending call action while
            // the Flutter application graph was still booting.
            NativeCallRegistry.attach { action, callId ->
                runOnUiThread {
                    nativeChannel.invokeMethod(
                        "nativeCallAction",
                        mapOf("action" to action, "callId" to callId)
                    )
                }
            }
            result.success(null)
        } catch (error: Exception) {
            result.error("TELECOM_REGISTER_FAILED", error.message, null)
        }
    }

    private fun getOrCreatePushHintKey(result: MethodChannel.Result) {
        try {
            result.success(PushHintKeyStore.getOrCreateEncoded(applicationContext))
        } catch (error: Exception) {
            result.error("PUSH_HINT_KEY_FAILED", error.message, null)
        }
    }

    private fun reportIncomingCall(arguments: Any?, result: MethodChannel.Result) {
        val data = arguments as? Map<*, *> ?: return result.error(
            "INVALID_ARGUMENTS", "Call arguments are missing", null
        )
        try {
            val callId = data["callId"]?.toString().orEmpty()
            val peerName = data["peerName"]?.toString().orEmpty()
            val unlockedPeerName = data["unlockedPeerName"]?.toString()?.takeIf { it.isNotBlank() } ?: peerName
            val peerId = data["peerId"]?.toString().orEmpty()
            val redactIdentity = data["redactIdentity"] as? Boolean ?: true
            val hasVideo = data["hasVideo"] as? Boolean ?: false
            require(callId.isNotBlank() && peerId.isNotBlank())
            SecureChatNativeCallController.reportIncoming(
                applicationContext,
                NativeCallInfo(callId, peerId, peerName, hasVideo, redactIdentity, unlockedPeerName),
                fromPushHint = false
            )
            result.success(null)
        } catch (error: Exception) {
            result.error("INCOMING_CALL_FAILED", error.message, null)
        }
    }

    private fun reportOutgoingCall(arguments: Any?, result: MethodChannel.Result) {
        val data = arguments as? Map<*, *> ?: return result.error(
            "INVALID_ARGUMENTS", "Call arguments are missing", null
        )
        try {
            val callId = data["callId"]?.toString().orEmpty()
            val peerName = data["peerName"]?.toString().orEmpty()
            val unlockedPeerName = data["unlockedPeerName"]?.toString()?.takeIf { it.isNotBlank() } ?: peerName
            val peerId = data["peerId"]?.toString().orEmpty()
            val redactIdentity = data["redactIdentity"] as? Boolean ?: true
            val hasVideo = data["hasVideo"] as? Boolean ?: false
            require(callId.isNotBlank() && peerId.isNotBlank())
            SecureChatNativeCallController.reportOutgoing(
                applicationContext,
                NativeCallInfo(callId, peerId, peerName, hasVideo, redactIdentity, unlockedPeerName)
            )
            result.success(null)
        } catch (error: Exception) {
            result.error("OUTGOING_CALL_FAILED", error.message, null)
        }
    }

    private fun updateNativeCall(
        arguments: Any?,
        active: Boolean,
        result: MethodChannel.Result
    ) {
        val callId = (arguments as? Map<*, *>)?.get("callId")?.toString()
        if (callId.isNullOrBlank()) {
            result.error("INVALID_ARGUMENTS", "callId is missing", null)
            return
        }
        val info = NativeCallRegistry.findByCallId(callId)
        if (active) {
            NativeCallRegistry.setActive(callId)
            if (info != null) callNotifications.showEstablished(info)
        } else {
            val cause = when {
                arguments["rejected"] == true -> DisconnectCause.REJECTED
                arguments["missed"] == true -> DisconnectCause.MISSED
                else -> DisconnectCause.LOCAL
            }
            NativeCallRegistry.end(callId, cause)
            callNotifications.cancel(callId)
            if (!NativeCallRegistry.hasOtherCall(callId)) showOverLockScreen(false)
        }
        result.success(null)
    }

    /**
     * Gelen arama tam ekran bildirimiyle acildiginda etkinlik kilit ekraninin
     * USTUNDE gorunur ve ekrani acar. Bayrak yokken sistem etkinligi kilidin
     * arkasinda baslatiyor, kullanici yalniz kucuk "Elcim aramasi" etiketini
     * goruyordu (QA 2026-10-13 T19). Yalniz arama suresince acik kalir; arama
     * bitince kilit ekrani yeniden uygulamayi gizler.
     */
    private fun showOverLockScreen(enabled: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(enabled)
            setTurnScreenOn(enabled)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (enabled) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private fun setCallSpeaker(arguments: Any?, result: MethodChannel.Result) {
        val values = arguments as? Map<*, *>
        val callId = values?.get("callId")?.toString()
        val enabled = values?.get("enabled") as? Boolean
        if (callId.isNullOrBlank() || enabled == null) {
            result.error("INVALID_ARGUMENTS", "callId or enabled is missing", null)
            return
        }
        NativeCallRegistry.setSpeaker(
            callId = callId,
            enabled = enabled,
            executor = ContextCompat.getMainExecutor(this),
            completion = result::success
        )
    }

    private fun handleCallNotificationIntent(intent: Intent?) {
        if (intent?.action != SecureChatCallNotificationManager.ACTION_NOTIFICATION) return
        val action = intent.getStringExtra(SecureChatCallNotificationManager.EXTRA_ACTION)
        val callId = intent.getStringExtra(SecureChatCallNotificationManager.EXTRA_CALL_ID)
        intent.action = null
        intent.removeExtra(SecureChatCallNotificationManager.EXTRA_ACTION)
        intent.removeExtra(SecureChatCallNotificationManager.EXTRA_CALL_ID)
        if (action.isNullOrBlank() || callId.isNullOrBlank()) return
        val info = NativeCallRegistry.findByCallId(callId)
        when (action) {
            SecureChatCallNotificationManager.ACTION_ANSWER -> {
                showOverLockScreen(true)
                if (info != null) callNotifications.showConnecting(info)
            }
            SecureChatCallNotificationManager.ACTION_END -> {
                // ACTION_END on the incoming CallStyle is its Decline button.
                // Ongoing calls use a separate service hangup action.
                if (NativeCallRegistry.declineFromNotification(callId)) {
                    if (!NativeCallRegistry.hasOtherCall(callId)) showOverLockScreen(false)
                    callNotifications.cancel(callId)
                }
                return
            }
            SecureChatCallNotificationManager.ACTION_OPEN -> showOverLockScreen(true)
            else -> return
        }
        NativeCallRegistry.emit(action, callId)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == contactsPermissionRequest) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingContactsPermission?.success(granted)
            pendingContactsPermission = null
        }
    }

    /**
     * Izin ekrani verilmis izinleri "Izin ver" diye gostermesin diye mevcut
     * durumu SORMADAN okur (QA 2026-10-13 T8).
     */
    private fun permissionStatus(): Map<String, Boolean> {
        fun granted(permission: String) =
            ContextCompat.checkSelfPermission(this, permission) ==
                PackageManager.PERMISSION_GRANTED
        val notifications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            granted(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }
        return mapOf(
            "notifications" to notifications,
            "contacts" to granted(Manifest.permission.READ_CONTACTS),
            "microphone" to granted(Manifest.permission.RECORD_AUDIO),
            "camera" to granted(Manifest.permission.CAMERA),
        )
    }

    private fun requestContactsPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_CONTACTS
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (pendingContactsPermission != null) {
            result.error("REQUEST_IN_PROGRESS", "Contacts permission request in progress", null)
            return
        }
        pendingContactsPermission = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CONTACTS),
            contactsPermissionRequest
        )
    }

    private fun lookupCallContact(phone: String?, result: MethodChannel.Result) {
        if (phone.isNullOrBlank() || ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CONTACTS)
            != PackageManager.PERMISSION_GRANTED) {
            result.success(emptyList<Any>())
            return
        }
        Thread {
            val matches = mutableListOf<Map<String, String>>()
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(phone))
            try {
                contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.NUMBER,
                    ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        matches.add(mapOf("phoneNumber" to cursor.getString(0).orEmpty(),
                            "displayName" to cursor.getString(1).orEmpty()))
                    }
                }
            } catch (_: RuntimeException) {
                // Permission can be revoked between checking and querying.
                matches.clear()
            }
            runOnUiThread { result.success(matches) }
        }.start()
    }

    private fun readContacts(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_CONTACTS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            result.error("PERMISSION_DENIED", "Contacts permission not granted", null)
            return
        }
        Thread {
            try {
                result.success(queryDeviceContacts())
            } catch (error: Exception) {
                result.error("CONTACTS_READ_FAILED", error.message, null)
            }
        }.start()
    }

    private fun queryDeviceContacts(): List<Map<String, Any?>> {
        val contacts = linkedMapOf<String, MutableMap<String, Any?>>()
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )
        contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            projection,
            null,
            null,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE LOCALIZED ASC"
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndexOrThrow(
                ContactsContract.CommonDataKinds.Phone.CONTACT_ID
            )
            val nameIndex = cursor.getColumnIndexOrThrow(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME
            )
            val numberIndex = cursor.getColumnIndexOrThrow(
                ContactsContract.CommonDataKinds.Phone.NUMBER
            )
            while (cursor.moveToNext()) {
                val number = cursor.getString(numberIndex)?.trim().orEmpty()
                if (number.isEmpty()) continue
                val key = "${cursor.getLong(idIndex)}:$number"
                contacts[key] = mutableMapOf(
                    "displayName" to cursor.getString(nameIndex).orEmpty(),
                    "phoneNumber" to number,
                    "avatarUri" to null
                )
            }
        }
        return contacts.values.toList()
    }

    private fun enableScreenProtection() {
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    /**
     * Tek gosterim ekranlari acikken FLAG_SECURE debug istisnasina ragmen
     * zorlanir (QA 2026-10-12 Bulgu 16). Sayac: ic ice ekranlar guvenli.
     */
    private var forcedScreenProtection = 0

    private fun applyScreenProtectionPolicy() {
        if (forcedScreenProtection == 0 && allowsDebugScreenCapture()) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            enableScreenProtection()
        }
    }

    private fun allowsDebugScreenCapture(): Boolean {
        val debuggable = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (!debuggable) return false
        val metadata = packageManager.getApplicationInfo(
            packageName,
            PackageManager.GET_META_DATA
        ).metaData
        return metadata?.getBoolean("com.securechat.DEBUG_ALLOW_SCREEN_CAPTURE") == true
    }

    private fun localVideoThumbnail(arguments: Any?, result: MethodChannel.Result) {
        val values = arguments as? Map<*, *>
        // Fail closed before opening a file or allocating a media decoder.
        if (values == null || values["isViewOnce"] != false) {
            result.success(null)
            return
        }
        val path = values["path"] as? String
        if (path.isNullOrBlank()) {
            result.success(null)
            return
        }
        val maxSize = ((values["maxSize"] as? Number)?.toInt() ?: 320).coerceIn(1, 320)
        try {
            videoThumbnailExecutor.execute {
                val bytes = if (isDestroyed) null else videoThumbnailBytes(path, maxSize)
                runOnUiThread { result.success(bytes) }
            }
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    @Suppress("DEPRECATION")
    private fun videoThumbnailBytes(path: String, maxSize: Int): ByteArray? {
        var retriever: MediaMetadataRetriever? = null
        var frame: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            val file = File(path).canonicalFile
            val root = File(filesDir, "media").canonicalFile
            if (!file.path.startsWith(root.path + File.separator) || !file.isFile) return null
            val decoded = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                val decoder = MediaMetadataRetriever()
                retriever = decoder
                decoder.setDataSource(file.path)
                decoder.getScaledFrameAtTime(
                    0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxSize, maxSize
                )
            } else {
                // API 26 has no scaled retriever API. MINI_KIND bounds this
                // temporary frame; the result below is still capped at 320px.
                ThumbnailUtils.createVideoThumbnail(file.path, MediaStore.Video.Thumbnails.MINI_KIND)
            } ?: return null
            frame = decoded
            val ratio = minOf(1.0, maxSize.toDouble() / maxOf(decoded.width, decoded.height))
            val bounded = if (ratio < 1.0) Bitmap.createScaledBitmap(
                decoded, maxOf(1, (decoded.width * ratio).toInt()),
                maxOf(1, (decoded.height * ratio).toInt()), true
            ) else decoded
            scaled = bounded
            return ByteArrayOutputStream().use { output ->
                if (!bounded.compress(Bitmap.CompressFormat.JPEG, 80, output)) null
                else output.toByteArray()
            }
        } catch (_: Exception) {
            return null
        } finally {
            if (scaled !== frame) scaled?.recycle()
            frame?.recycle()
            try { retriever?.release() } catch (_: Exception) { }
        }
    }

    private fun openLocalFile(arguments: Any?, result: MethodChannel.Result) {
        val file = mediaFile(arguments, result) ?: return
        val mime = (arguments as Map<*, *>)["mimeType"]?.toString()
            ?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
        try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Dosyayı aç"))
            result.success(null)
        } catch (error: Exception) {
            result.error("FILE_OPEN_FAILED", error.message, null)
        }
    }

    private fun shareLocalFile(arguments: Any?, result: MethodChannel.Result) {
        val file = mediaFile(arguments, result) ?: return
        val mime = (arguments as Map<*, *>)["mimeType"]?.toString()
            ?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
        try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Dosyayı paylaş"))
            result.success(null)
        } catch (error: Exception) {
            result.error("FILE_SHARE_FAILED", error.message, null)
        }
    }

    private fun getDiagnosticsMetadata(result: MethodChannel.Result) {
        val packageInfo = packageManager.getPackageInfo(packageName, 0)
        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageInfo.longVersionCode.toString()
        } else {
            @Suppress("DEPRECATION")
            packageInfo.versionCode.toString()
        }
        result.success(
            mapOf(
                "versionName" to (packageInfo.versionName ?: "unknown"),
                "versionCode" to versionCode,
                "operatingSystem" to "android",
                "osVersion" to Build.VERSION.RELEASE,
                "deviceModel" to Build.MODEL,
                "manufacturer" to Build.MANUFACTURER
            )
        )
    }

    private fun mediaFile(
        arguments: Any?,
        result: MethodChannel.Result
    ): File? {
        val path = (arguments as? Map<*, *>)?.get("path")?.toString()
        if (path.isNullOrBlank()) {
            result.error("INVALID_ARGUMENTS", "File path is missing", null)
            return null
        }
        try {
            val file = File(path).canonicalFile
            val roots = listOf(
                File(filesDir, "media"),
                File(filesDir, "crash_logs")
            ).map { it.canonicalFile }
            val allowed = roots.any { root ->
                file.path == root.path || file.path.startsWith(root.path + File.separator)
            }
            if (!allowed || !file.exists() || !file.isFile) {
                result.error(
                    "FILE_NOT_ALLOWED",
                    "Only retained media and local redacted diagnostics may leave private app storage",
                    null
                )
                return null
            }
            return file
        } catch (error: Exception) {
            result.error("FILE_NOT_ALLOWED", error.message, null)
            return null
        }
    }
    private companion object {
        val shareImports = ThreadPoolExecutor(1, 1, 10L, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(4))
    }
}
