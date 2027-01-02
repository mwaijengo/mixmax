package com.mixmax.push

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android FCM bridge exposed on MethodChannel "com.mixmax/push".
 */
class PushHelper(
    private val activity: Activity,
    private val flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private var initialPayload: Map<String, Any?>? = null

    fun attach() {
        MixMaxMessagingService.ensureChannel(activity)
        MixMaxMessagingService.subscribeToDefaultTopic()
        initialPayload = extractPushPayload(activity.intent)

        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        activeInstance = this
    }

    fun detach() {
        if (activeInstance === this) activeInstance = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun handleNewIntent(intent: Intent?) {
        val payload = extractPushPayload(intent) ?: return
        initialPayload = null
        mainHandler.post {
            channel?.invokeMethod("onNotificationTap", payload)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> handleInit(result)
            "getToken" -> fetchToken(result)
            else -> result.notImplemented()
        }
    }

    private fun handleInit(result: MethodChannel.Result) {
        MixMaxMessagingService.ensureChannel(activity)
        MixMaxMessagingService.subscribeToDefaultTopic()
        requestNotificationPermissionIfNeeded()

        val launchPayload = initialPayload
        initialPayload = null

        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                val token = if (task.isSuccessful) task.result else null
                if (!task.isSuccessful) {
                    Log.w(TAG, "Fetching FCM token failed: ${task.exception?.message}")
                }
                result.success(
                    hashMapOf<String, Any?>(
                        "token" to token,
                        "initialPayload" to launchPayload,
                    ),
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "Firebase init failed: ${e.message}")
            result.success(
                hashMapOf<String, Any?>(
                    "token" to null,
                    "initialPayload" to launchPayload,
                ),
            )
        }
    }

    private fun fetchToken(result: MethodChannel.Result) {
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                result.success(if (task.isSuccessful) task.result else null)
            }
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val granted = ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_POST_NOTIFICATIONS,
            )
        }
    }

    private fun extractPushPayload(intent: Intent?): Map<String, Any?>? {
        val extras = intent?.extras ?: return null
        val fromPush = extras.getBoolean("from_push", false)
        val notifId = extras.getString("notificationId")
        val channelId = extras.getString("channelId")
        val hasGoogleMsgId = extras.containsKey("google.message_id")
        if (!fromPush && !hasGoogleMsgId && notifId == null && channelId == null) return null
        return hashMapOf(
            "title" to (extras.getString("title") ?: ""),
            "body" to (extras.getString("body") ?: ""),
            "notificationId" to (notifId ?: ""),
            "channelId" to (channelId ?: ""),
            "audience" to (extras.getString("audience") ?: ""),
        )
    }

    companion object {
        private const val TAG = "MixMaxPushHelper"
        private const val CHANNEL = "com.mixmax/push"
        private const val REQ_POST_NOTIFICATIONS = 9042
        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var activeInstance: PushHelper? = null

        fun notifyTokenRefreshed(token: String) {
            mainHandler.post {
                activeInstance?.channel?.invokeMethod("onToken", token)
            }
        }

        fun notifyForegroundMessage(payload: Map<String, Any?>) {
            mainHandler.post {
                activeInstance?.channel?.invokeMethod("onMessage", payload)
            }
        }
    }
}
