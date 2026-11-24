package com.securechat.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person

internal class SecureChatCallNotificationManager(
    private val context: Context
) {
    companion object {
        const val NOTIFICATION_ID = 1200
        // Channel sound is immutable after creation. The v2 id replaces the
        // previously deployed silent channel on existing installations.
        const val INCOMING_CHANNEL_ID = "incoming_call_channel_v2"
        const val ONGOING_CHANNEL_ID = "call_channel"
        const val ACTION_NOTIFICATION = "com.securechat.app.CALL_NOTIFICATION_ACTION"
        const val EXTRA_ACTION = "securechat.notification_call_action"
        const val EXTRA_CALL_ID = "securechat.notification_call_id"

        const val ACTION_ANSWER = "answer"
        const val ACTION_END = "end"
        const val ACTION_OPEN = "open"
    }

    fun ensureChannels() {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(INCOMING_CHANNEL_ID) == null) {
            val ringtone = Uri.parse(
                "android.resource://${context.packageName}/${R.raw.elcim_bell}"
            )
            val ringtoneAttributes = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .build()
            manager.createNotificationChannel(
                NotificationChannel(
                    INCOMING_CHANNEL_ID,
                    context.getString(R.string.incoming_call_channel_name),
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = context.getString(R.string.incoming_call_channel_description)
                    setSound(ringtone, ringtoneAttributes)
                    enableLights(true)
                    enableVibration(true)
                    setShowBadge(false)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
            )
        }
        if (manager.getNotificationChannel(ONGOING_CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    ONGOING_CHANNEL_ID,
                    context.getString(R.string.ongoing_call_channel_name),
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
            )
        }
    }

    fun showIncoming(info: NativeCallInfo) {
        ensureChannels()
        val unlockedName = info.unlockedPeerName.takeIf { it.isNotBlank() } ?: info.peerName
        val privateLockscreen = info.redactIdentity && unlockedName != info.peerName
        val publicVersion = if (privateLockscreen) {
            buildIncoming(
                info = info,
                displayName = info.peerName,
                visibility = NotificationCompat.VISIBILITY_PUBLIC,
                publicVersion = null
            )
        } else {
            null
        }
        val notification = buildIncoming(
            info = info,
            displayName = if (privateLockscreen) unlockedName else info.peerName,
            visibility = if (privateLockscreen) {
                NotificationCompat.VISIBILITY_PRIVATE
            } else {
                NotificationCompat.VISIBILITY_PUBLIC
            },
            publicVersion = publicVersion
        )
        notify(info.callId, notification)
    }

    private fun buildIncoming(
        info: NativeCallInfo,
        displayName: String,
        visibility: Int,
        publicVersion: Notification?
    ): Notification {
        val person = person(displayName)
        return NotificationCompat.Builder(context, INCOMING_CHANNEL_ID)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    person,
                    actionPendingIntent(ACTION_END, info.callId, 1201),
                    actionPendingIntent(ACTION_ANSWER, info.callId, 1202)
                ).setIsVideo(info.hasVideo)
            )
            .setSmallIcon(R.drawable.notification_icon)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setAutoCancel(false)
            .setVisibility(visibility)
            .apply {
                if (publicVersion != null) setPublicVersion(publicVersion)
            }
            .setContentTitle(context.getString(R.string.incoming_call_title))
            .setContentText(displayName)
            .setContentIntent(actionPendingIntent(ACTION_OPEN, info.callId, 1203))
            .setFullScreenIntent(actionPendingIntent(ACTION_OPEN, info.callId, 1204), true)
            .setTimeoutAfter(60_000)
            .addPerson(person)
            .build()
            .apply {
                flags = flags or Notification.FLAG_INSISTENT
            }
    }

    fun showConnecting(info: NativeCallInfo) {
        dismissRing(info.callId)
        SecureChatCallService.start(context, info, connecting = true)
    }

    fun showEstablished(info: NativeCallInfo) {
        dismissRing(info.callId)
        SecureChatCallService.start(context, info, connecting = false)
    }

    private fun dismissRing(callId: String) {
        NotificationManagerCompat.from(context).cancel(callId, NOTIFICATION_ID)
    }

    fun cancel(callId: String) {
        dismissRing(callId)
        SecureChatCallService.stop(context, callId)
    }

    fun buildOngoing(info: NativeCallInfo, connecting: Boolean): android.app.Notification {
        ensureChannels()
        val unlockedName = info.unlockedPeerName.takeIf { it.isNotBlank() } ?: info.peerName
        val privateLockscreen = info.redactIdentity && unlockedName != info.peerName
        val publicVersion = if (privateLockscreen) {
            buildOngoingNotification(
                info = info,
                connecting = connecting,
                displayName = info.peerName,
                visibility = NotificationCompat.VISIBILITY_PUBLIC,
                publicVersion = null
            )
        } else {
            null
        }
        return buildOngoingNotification(
            info = info,
            connecting = connecting,
            displayName = if (privateLockscreen) unlockedName else info.peerName,
            visibility = if (privateLockscreen) {
                NotificationCompat.VISIBILITY_PRIVATE
            } else {
                NotificationCompat.VISIBILITY_PUBLIC
            },
            publicVersion = publicVersion
        )
    }

    private fun buildOngoingNotification(
        info: NativeCallInfo,
        connecting: Boolean,
        displayName: String,
        visibility: Int,
        publicVersion: Notification?
    ): android.app.Notification {
        val person = person(displayName)
        return NotificationCompat.Builder(context, ONGOING_CHANNEL_ID)
            .setStyle(
                NotificationCompat.CallStyle.forOngoingCall(
                    person,
                    SecureChatCallService.hangupPendingIntent(context, info.callId)
                ).setIsVideo(info.hasVideo)
            )
            .setSmallIcon(R.drawable.notification_icon)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setAutoCancel(false)
            .setVisibility(visibility)
            .apply {
                if (publicVersion != null) setPublicVersion(publicVersion)
            }
            .setContentTitle(
                context.getString(
                    if (connecting) R.string.call_connecting_title
                    else R.string.call_in_progress_title
                )
            )
            .setContentText(displayName)
            .setContentIntent(actionPendingIntent(ACTION_OPEN, info.callId, 1206))
            .addPerson(person)
            .build()
    }

    private fun person(displayName: String) = Person.Builder()
        .setName(displayName)
        .setImportant(true)
        .build()

    private fun actionPendingIntent(action: String, callId: String, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            this.action = ACTION_NOTIFICATION
            data = Uri.fromParts("securechat-call", callId, null)
            putExtra(EXTRA_ACTION, action)
            putExtra(EXTRA_CALL_ID, callId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun notify(callId: String, notification: android.app.Notification) {
        try {
            val manager = NotificationManagerCompat.from(context)
            if (!manager.areNotificationsEnabled()) {
                Log.w("SecureChatNativeCall", "call_notifications_disabled")
            }
            manager.notify(callId, NOTIFICATION_ID, notification)
            Log.i("SecureChatNativeCall", "incoming_notification_posted")
        } catch (_: SecurityException) {
            // Telecom remains usable when notification permission is denied.
            Log.w("SecureChatNativeCall", "call_notification_permission_denied")
        }
    }
}
