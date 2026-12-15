package com.securechat.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver

/** The projection consent must precede the service, which in turn must be
 * foreground before WebRTC obtains the projection token on Android 14+. */
class ScreenShareService : Service() {
    companion object {
        private const val CHANNEL = "elcim_screen_capture"
        fun start(context: Context, complete: (Boolean) -> Unit) {
            val reply = object : ResultReceiver(Handler(Looper.getMainLooper())) {
                override fun onReceiveResult(resultCode: Int, resultData: android.os.Bundle?) {
                    complete(resultCode == 1)
                }
            }
            try {
                context.startForegroundService(Intent(context, ScreenShareService::class.java).putExtra("reply",reply))
            } catch (_: RuntimeException) {
                complete(false)
            }
        }
    }

    override fun onBind(intent: Intent?) = null

    @Suppress("DEPRECATION")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val reply = intent?.getParcelableExtra<ResultReceiver>("reply")
        val title = getString(R.string.screen_sharing)
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL,title,NotificationManager.IMPORTANCE_LOW))
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_menu_share).setOngoing(true)
            .setContentTitle(title).build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(65231,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(65231,notification)
            }
            reply?.send(1,null)
        } catch (_: RuntimeException) {
            reply?.send(0,null)
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
