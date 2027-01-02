package com.mixmax.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.mixmax.MainActivity
import com.mixmax.R

class MixMaxMessagingService : FirebaseMessagingService() {

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        Log.d(TAG, "FCM token refreshed")
        subscribeToDefaultTopic()
        PushHelper.notifyTokenRefreshed(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        val data = message.data
        val title = message.notification?.title?.takeIf { it.isNotBlank() }
            ?: data["title"]?.takeIf { it.isNotBlank() }
            ?: "MixMax"
        val body = message.notification?.body?.takeIf { it.isNotBlank() }
            ?: data["body"]?.takeIf { it.isNotBlank() }
            ?: ""

        if (body.isEmpty() && title.isEmpty()) return

        val payload = hashMapOf<String, Any?>(
            "title" to title,
            "body" to body,
            "notificationId" to (data["notificationId"] ?: ""),
            "channelId" to (data["channelId"] ?: ""),
            "audience" to (data["audience"] ?: ""),
        )

        showSystemNotification(this, title, body, data)
        PushHelper.notifyForegroundMessage(payload)
    }

    companion object {
        private const val TAG = "MixMaxFCM"
        const val CHANNEL_ID = "mixmax_alerts"
        private const val CHANNEL_NAME = "MixMax Taarifa"
        private const val CHANNEL_DESC = "Taarifa za mechi, vituo na ofa mpya za MixMax"
        const val ALL_USERS_TOPIC = "all_users"

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            if (mgr.getNotificationChannel(CHANNEL_ID) != null) return
            val channel = NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_HIGH).apply {
                description = CHANNEL_DESC
                enableVibration(true)
                enableLights(true)
            }
            mgr.createNotificationChannel(channel)
        }

        fun subscribeToDefaultTopic() {
            try {
                FirebaseMessaging.getInstance().subscribeToTopic(ALL_USERS_TOPIC)
            } catch (e: Exception) {
                Log.w(TAG, "subscribeToTopic failed: ${e.message}")
            }
        }

        fun showSystemNotification(context: Context, title: String, body: String, data: Map<String, String>) {
            ensureChannel(context)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val granted = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) == PackageManager.PERMISSION_GRANTED
                if (!granted) return
            }

            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("from_push", true)
                putExtra("title", title)
                putExtra("body", body)
                data["notificationId"]?.let { putExtra("notificationId", it) }
                data["channelId"]?.let { putExtra("channelId", it) }
                data["audience"]?.let { putExtra("audience", it) }
            }

            val notifId = data["notificationId"]?.toIntOrNull()
                ?: (System.currentTimeMillis() and 0x7FFFFFFF).toInt()

            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val pendingIntent = PendingIntent.getActivity(context, notifId, intent, pendingFlags)

            val accent = ContextCompat.getColor(context, R.color.ic_launcher_background)
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setColor(accent)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)

            try {
                NotificationManagerCompat.from(context).notify(notifId, builder.build())
            } catch (e: SecurityException) {
                Log.w(TAG, "Notification permission denied: ${e.message}")
            }
        }
    }
}
