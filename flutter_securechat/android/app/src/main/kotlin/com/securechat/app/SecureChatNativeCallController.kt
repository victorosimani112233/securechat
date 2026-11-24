package com.securechat.app

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.util.Log

/** Application-scoped native call entry point; it does not require an Activity. */
internal object SecureChatNativeCallController {
    private const val ACCOUNT_ID = "elcim_self_managed"

    private const val HISTORY_PREF = "system_call_history_enabled"

    // The FCM receiver can register Telecom before Flutter starts.
    private fun preferences(context: Context) =
        context.getSharedPreferences("elcim_call_preferences", Context.MODE_PRIVATE)

    fun systemCallHistoryEnabled(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && preferences(context).getBoolean(HISTORY_PREF, false)

    fun setSystemCallHistoryEnabled(context: Context, enabled: Boolean): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && preferences(context).edit()
            .putBoolean(HISTORY_PREF, enabled).commit()

    fun register(context: Context): Boolean {
        val includeInHistory = systemCallHistoryEnabled(context)
        SecureChatCallNotificationManager(context.applicationContext).ensureChannels()
        val account = PhoneAccount.builder(accountHandle(context), "Elçim")
            .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
            .setSupportedUriSchemes(listOf(PhoneAccount.SCHEME_SIP, "securechat"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            account.setExtras(Bundle().apply {
                putBoolean(PhoneAccount.EXTRA_LOG_SELF_MANAGED_CALLS, includeInHistory)
            })
        }
        context.getSystemService(TelecomManager::class.java).registerPhoneAccount(account.build())
        return includeInHistory
    }

    fun reportIncoming(context: Context, info: NativeCallInfo, fromPushHint: Boolean) {
        val appContext = context.applicationContext
        val notifications = SecureChatCallNotificationManager(appContext)
        if (!fromPushHint) {
            if (NativeCallRegistry.isEndedOffer(info.callId)) {
                NativeCallRegistry.emitResolved("end", info.callId)
                return
            }
            val promotion = NativeCallRegistry.promoteHint(info)
            if (promotion != null) {
                if (promotion.hintId != info.callId) notifications.cancel(promotion.hintId)
                when (promotion.action) {
                    "answer" -> {
                        notifications.showConnecting(info)
                        NativeCallRegistry.emitResolved("answer", info.callId)
                    }
                    "end" -> {
                        notifications.cancel(info.callId)
                        NativeCallRegistry.emitResolved("end", info.callId)
                    }
                    else -> notifications.showIncoming(info)
                }
                return
            }
            NativeCallRegistry.remember(
                info.callId,
                info.peerId,
                info.peerName,
                info.hasVideo,
                info.redactIdentity,
                info.unlockedPeerName
            )
        } else if (!NativeCallRegistry.rememberHint(info, notifications::cancel)) {
            return
        } else {
            NativeCallRegistry.scheduleHintExpiry(appContext, info.callId)
        }

        try {
            val includeInHistory = register(appContext)
            appContext.getSystemService(TelecomManager::class.java)
                .addNewIncomingCall(accountHandle(appContext), callExtras(appContext, info, includeInHistory).apply {
                    putParcelable(TelecomManager.EXTRA_INCOMING_CALL_ADDRESS, info.telecomAddress(includeInHistory))
                })
        } catch (error: Exception) {
            // The full-screen notification remains a valid fallback on devices
            // that reject self-managed Telecom registration.
            Log.w("SecureChatNativeCall", "incoming_telecom_unavailable:${error.javaClass.simpleName}")
        }
        notifications.showIncoming(info)
    }

    fun reportOutgoing(context: Context, info: NativeCallInfo) {
        val appContext = context.applicationContext
        val includeInHistory = register(appContext)
        NativeCallRegistry.remember(
            info.callId,
            info.peerId,
            info.peerName,
            info.hasVideo,
            info.redactIdentity,
            info.unlockedPeerName
        )
        appContext.getSystemService(TelecomManager::class.java).placeCall(
            info.telecomAddress(includeInHistory),
            Bundle().apply {
                putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, accountHandle(appContext))
                putBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS, callExtras(appContext, info, includeInHistory))
            }
        )
        SecureChatCallNotificationManager(appContext).showConnecting(info)
    }

    private fun accountHandle(context: Context) = PhoneAccountHandle(
        ComponentName(context, SecureChatConnectionService::class.java),
        ACCOUNT_ID
    )

    private fun callExtras(context: Context, info: NativeCallInfo, includeInHistory: Boolean) = Bundle().apply {
        putBoolean(SecureChatConnectionService.EXTRA_INCLUDE_IN_HISTORY, includeInHistory)
        putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, accountHandle(context))
        putString(SecureChatConnectionService.EXTRA_CALL_ID, info.callId)
        putString(SecureChatConnectionService.EXTRA_PEER_ID, info.peerId)
        putString(SecureChatConnectionService.EXTRA_PEER_NAME, info.peerName)
        putBoolean(SecureChatConnectionService.EXTRA_HAS_VIDEO, info.hasVideo)
        putBoolean(SecureChatConnectionService.EXTRA_REDACT_IDENTITY, info.redactIdentity)
    }
}
