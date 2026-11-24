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

    fun register(context: Context) {
        SecureChatCallNotificationManager(context.applicationContext).ensureChannels()
        val account = PhoneAccount.builder(accountHandle(context), "Elçim")
            .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
            .setSupportedUriSchemes(listOf(PhoneAccount.SCHEME_SIP, "securechat"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            account.setExtras(Bundle().apply {
                putBoolean(PhoneAccount.EXTRA_LOG_SELF_MANAGED_CALLS, true)
            })
        }
        context.getSystemService(TelecomManager::class.java).registerPhoneAccount(account.build())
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
            register(appContext)
            appContext.getSystemService(TelecomManager::class.java)
                .addNewIncomingCall(accountHandle(appContext), callExtras(appContext, info).apply {
                    putParcelable(TelecomManager.EXTRA_INCOMING_CALL_ADDRESS, info.telecomAddress())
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
        register(appContext)
        NativeCallRegistry.remember(
            info.callId,
            info.peerId,
            info.peerName,
            info.hasVideo,
            info.redactIdentity,
            info.unlockedPeerName
        )
        appContext.getSystemService(TelecomManager::class.java).placeCall(
            info.telecomAddress(),
            Bundle().apply {
                putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, accountHandle(appContext))
                putBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS, callExtras(appContext, info))
            }
        )
        SecureChatCallNotificationManager(appContext).showConnecting(info)
    }

    private fun accountHandle(context: Context) = PhoneAccountHandle(
        ComponentName(context, SecureChatConnectionService::class.java),
        ACCOUNT_ID
    )

    private fun callExtras(context: Context, info: NativeCallInfo) = Bundle().apply {
        putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, accountHandle(context))
        putString(SecureChatConnectionService.EXTRA_CALL_ID, info.callId)
        putString(SecureChatConnectionService.EXTRA_PEER_ID, info.peerId)
        putString(SecureChatConnectionService.EXTRA_PEER_NAME, info.peerName)
        putBoolean(SecureChatConnectionService.EXTRA_HAS_VIDEO, info.hasVideo)
        putBoolean(SecureChatConnectionService.EXTRA_REDACT_IDENTITY, info.redactIdentity)
    }
}
