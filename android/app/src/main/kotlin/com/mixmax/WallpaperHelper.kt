package com.mixmax

import android.app.WallpaperManager
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Native Android wallpaper bridge on MethodChannel "com.mixmax/wallpaper".
 * Supports setting Home/Lock/Both wallpapers via WallpaperManager and saving
 * high-resolution images directly to the device gallery via MediaStore.
 */
class WallpaperHelper(
    private val context: Context,
    private val flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    fun attach() {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.mixmax/wallpaper")
            .also { it.setMethodCallHandler(this) }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        executor.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setWallpaper" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val target = call.argument<String>("target")?.trim().orEmpty().ifEmpty { "both" }
                if (url.isEmpty()) {
                    result.error("invalid_url", "Wallpaper URL is missing", null)
                    return
                }
                executor.execute {
                    try {
                        val bytes = downloadBytes(url)
                        val bitmap = decodeSafeBitmap(bytes)
                            ?: throw IllegalStateException("Could not decode image")
                        try {
                            val wm = WallpaperManager.getInstance(context)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                val flags = when (target) {
                                    "home" -> WallpaperManager.FLAG_SYSTEM
                                    "lock" -> WallpaperManager.FLAG_LOCK
                                    else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                                }
                                wm.setBitmap(bitmap, null, true, flags)
                            } else {
                                wm.setBitmap(bitmap)
                            }
                        } finally {
                            bitmap.recycle()
                        }
                        mainHandler.post { result.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("set_failed", e.message ?: "Failed to set wallpaper", null)
                        }
                    }
                }
            }

            "saveWallpaper" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val rawName = call.argument<String>("name")?.trim().orEmpty()
                if (url.isEmpty()) {
                    result.error("invalid_url", "Wallpaper URL is missing", null)
                    return
                }
                executor.execute {
                    try {
                        val bytes = downloadBytes(url)
                        val safeName = rawName
                            .replace(Regex("[^A-Za-z0-9_-]"), "_")
                            .take(40)
                            .ifEmpty { "wallpaper_${System.currentTimeMillis()}" }
                        val isPng = url.lowercase().endsWith(".png")
                        val ext = if (isPng) "png" else "jpg"
                        val mime = if (isPng) "image/png" else "image/jpeg"
                        val fileName = "${safeName}_${System.currentTimeMillis() % 10000}.$ext"

                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val values = ContentValues().apply {
                                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                                put(MediaStore.Images.Media.MIME_TYPE, mime)
                                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/MixMax Wallpapers")
                                put(MediaStore.Images.Media.IS_PENDING, 1)
                            }
                            val resolver = context.contentResolver
                            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                                ?: throw IllegalStateException("Could not create MediaStore entry")
                            resolver.openOutputStream(uri)?.use { out ->
                                out.write(bytes)
                                out.flush()
                            } ?: throw IllegalStateException("Could not open output stream")
                            values.clear()
                            values.put(MediaStore.Images.Media.IS_PENDING, 0)
                            resolver.update(uri, values, null, null)
                        } else {
                            val dir = File(
                                context.getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: context.filesDir,
                                "MixMax Wallpapers",
                            )
                            if (!dir.exists()) dir.mkdirs()
                            val outFile = File(dir, fileName)
                            FileOutputStream(outFile).use { it.write(bytes) }
                        }
                        mainHandler.post { result.success(fileName) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("save_failed", e.message ?: "Failed to save wallpaper", null)
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun downloadBytes(url: String): ByteArray {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", "MixMax-Magazine/1.0")
            .build()
        httpClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw IllegalStateException("Download failed (HTTP ${resp.code})")
            }
            return resp.body?.bytes() ?: throw IllegalStateException("Empty image response")
        }
    }

    private fun decodeSafeBitmap(bytes: ByteArray): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val dm = context.resources.displayMetrics
        val maxDim = maxOf(dm.widthPixels, dm.heightPixels, 1920) * 2
        var sample = 1
        while (bounds.outWidth / sample > maxDim || bounds.outHeight / sample > maxDim) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }
}
