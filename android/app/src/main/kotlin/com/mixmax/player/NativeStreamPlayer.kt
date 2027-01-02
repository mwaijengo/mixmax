package com.mixmax.player

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.HttpMediaDrmCallback
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLDecoder

/**
 * Impeller-safe Texture-backed Media3 ExoPlayer.
 *
 * Designed for continuous live TV playback over mobile networks:
 * - Uses Flutter's `SurfaceProducer` with lifecycle callbacks so Impeller/Vulkan surface
 *   recreation never crashes MediaCodec.
 * - Uses bounded RAM buffering (`DefaultLoadControl`) without disk `SimpleCache` on live
 *   streams, preventing OOM crashes, stale live manifests, and cyclic segment freezes.
 * - Automatically recovers from live window drift, `PlaylistStuckException`, server EOF
 *   (`STATE_ENDED`), transient 404/5xx/IO drops, decoder glitches, and silent stalls.
 * - Flags mid-stream HTTP 401/403/410 with `needsRefresh=true` so Flutter fetches a fresh
 *   stream token/URL cleanly instead of retrying an expired link.
 */
@OptIn(UnstableApi::class)
class NativeStreamPlayer(
    private val context: Context,
    flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler, Player.Listener {

    private val textureRegistry: TextureRegistry = flutterEngine.renderer
    private val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD)
    private val eventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var eventSink: EventChannel.EventSink? = null
    private var exoPlayer: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var surfaceProducer: TextureRegistry.SurfaceProducer? = null
    private var activeTextureId: Long = -1
    private var session = 0
    private var recoveries = 0
    private var recoveryPending = false
    private var hasStartedPlayback = false
    private var liveStreamHint = true
    private var lastPositionMs = C.TIME_UNSET
    private var lastProgressAtMs = 0L
    private var bufferingStartedAtMs = 0L
    private var playingSinceMs = 0L
    private var pendingLanguage = "sw"
    private var pendingQuality = "Auto"
    private var lastHeightsKey = ""
    private var released = false
    private var currentUrl = ""
    private var currentHeaders: Map<String, String> = emptyMap()
    private var currentFormat = Format.HLS
    private var currentDrm = ""
    private var currentClearKey = ""
    private var currentLicenseUrl = ""
    private var triedPageHeaders = false
    private var triedBareHeaders = false
    private var triedOtherFormat = false

    private val tick = object : Runnable {
        override fun run() {
            if (released) return
            checkPlaybackHealth()
            emitState(force = false)
            mainHandler.postDelayed(this, 800)
        }
    }

    fun attach() {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    fun detach() {
        released = true
        mainHandler.removeCallbacksAndMessages(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        releasePlayer()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                try {
                    val id = open(call)
                    result.success(id)
                } catch (e: Exception) {
                    Log.e(TAG, "open failed", e)
                    result.error("open_failed", e.message ?: "Imeshindwa kufungua stream", null)
                }
            }
            "play" -> {
                val player = exoPlayer
                if (player != null) {
                    if (player.playbackState == Player.STATE_ENDED || player.playbackState == Player.STATE_IDLE) {
                        player.seekToDefaultPosition()
                        player.prepare()
                    }
                    player.playWhenReady = true
                    lastProgressAtMs = SystemClock.elapsedRealtime()
                }
                result.success(null)
            }
            "pause" -> {
                exoPlayer?.playWhenReady = false
                bufferingStartedAtMs = 0L
                playingSinceMs = 0L
                result.success(null)
            }
            "seek" -> {
                val seconds = call.argument<Number>("seconds")?.toDouble() ?: 0.0
                val targetMs = if (seconds.isFinite() && seconds >= 0) (seconds * 1000).toLong() else 0L
                exoPlayer?.seekTo(targetMs)
                lastProgressAtMs = SystemClock.elapsedRealtime()
                result.success(null)
            }
            "setMuted" -> {
                val muted = call.argument<Boolean>("muted") ?: false
                exoPlayer?.volume = if (muted) 0f else 1f
                result.success(null)
            }
            "setSpeed" -> {
                val rate = call.argument<Number>("rate")?.toFloat() ?: 1.0f
                exoPlayer?.playbackParameters = PlaybackParameters(rate.coerceIn(0.25f, 4.0f))
                result.success(null)
            }
            "setQuality" -> {
                val quality = call.argument<String>("quality") ?: "Auto"
                pendingQuality = quality
                applyQuality(quality)
                result.success(null)
            }
            "setLanguage" -> {
                val language = call.argument<String>("language") ?: "sw"
                pendingLanguage = if (language.lowercase().startsWith("en")) "en" else "sw"
                applyLanguage(pendingLanguage)
                result.success(null)
            }
            "dispose" -> {
                val textureId = call.argument<Number>("textureId")?.toLong()
                if (textureId == null || textureId == activeTextureId) {
                    session++
                    releasePlayer()
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun decodeSafe(value: String): String {
        return try {
            URLDecoder.decode(value, "UTF-8")
        } catch (_: Exception) {
            value
        }
    }

    private fun extractInlineHeaders(raw: String): Pair<String, Map<String, String>> {
        val trimmed = raw.trim()
        if (!trimmed.contains('|')) return Pair(trimmed, emptyMap())
        val parts = trimmed.split('|')
        val cleanUrl = parts[0].trim()
        val headers = LinkedHashMap<String, String>()
        for (i in 1 until parts.size) {
            val segment = parts[i].trim()
            val pairs = segment.split('&')
            for (pair in pairs) {
                val idx = pair.indexOf('=')
                if (idx > 0) {
                    val k = decodeSafe(pair.substring(0, idx).trim())
                    val v = decodeSafe(pair.substring(idx + 1).trim())
                    if (k.isNotEmpty() && v.isNotEmpty()) {
                        headers[k] = v
                    }
                }
            }
        }
        return Pair(cleanUrl, headers)
    }

    private fun open(call: MethodCall): Long {
        val mine = ++session
        val rawUrl = call.argument<String>("url")?.trim().orEmpty()
        if (rawUrl.isEmpty()) throw IllegalArgumentException("URL is empty")
        val (url, inlineHeaders) = extractInlineHeaders(rawUrl)
        @Suppress("UNCHECKED_CAST")
        val incoming = (call.argument<Map<String, Any?>>("headers") ?: emptyMap())
            .mapNotNull { (key, value) ->
                val text = value?.toString()?.trim().orEmpty()
                if (key.isBlank() || text.isEmpty()) null else key to text
            }
            .toMap()
        val allIncoming = LinkedHashMap<String, String>().apply {
            putAll(inlineHeaders)
            putAll(incoming)
        }
        val headers = PlaybackHttpHeaders.merge(allIncoming, url)
        val drm = call.argument<String>("drm")?.lowercase().orEmpty()
        val clearKey = call.argument<String>("clearKey").orEmpty()
        val licenseUrl = call.argument<String>("licenseUrl").orEmpty()
        val formatHint = call.argument<String>("format")?.lowercase().orEmpty()
        liveStreamHint = call.argument<Boolean>("liveStream") ?: true
        pendingQuality = call.argument<String>("quality")?.takeIf { it.isNotBlank() } ?: "Auto"
        pendingLanguage = if ((call.argument<String>("language") ?: "sw").lowercase().startsWith("en")) {
            "en"
        } else {
            "sw"
        }

        // Bounded, mobile-safe buffer settings: avoids both instant underruns (500ms) and
        // OOM crashes / aggressive server rate-limiting from huge 60–90s unbounded buffers.
        val minBuf = (call.argument<Number>("minBufferMs")?.toInt() ?: MIN_BUFFER_MS).coerceIn(10_000, 30_000)
        val maxBuf = (call.argument<Number>("maxBufferMs")?.toInt() ?: MAX_BUFFER_MS).coerceIn(minBuf, 45_000)
        val playBuf = (call.argument<Number>("bufferForPlaybackMs")?.toInt() ?: BUFFER_FOR_PLAYBACK_MS)
            .coerceIn(1_000, minOf(4_000, minBuf))
        val rebuf = (call.argument<Number>("bufferForPlaybackAfterRebufferMs")?.toInt()
            ?: BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS)
            .coerceIn(2_000, minOf(8_000, minBuf))

        currentUrl = url
        currentHeaders = headers
        currentFormat = when (formatHint) {
            "dash" -> Format.DASH
            "hls" -> Format.HLS
            "other", "progressive" -> Format.PROGRESSIVE
            else -> classify(url)
        }
        currentDrm = drm
        currentClearKey = clearKey
        currentLicenseUrl = licenseUrl
        triedPageHeaders = headers.keys.any { it.equals("Referer", ignoreCase = true) }
        triedBareHeaders = !triedPageHeaders
        triedOtherFormat = false
        hasStartedPlayback = false
        recoveries = 0
        recoveryPending = false
        lastPositionMs = C.TIME_UNSET
        lastProgressAtMs = SystemClock.elapsedRealtime()
        bufferingStartedAtMs = 0L
        playingSinceMs = 0L
        lastHeightsKey = ""
        Log.i(TAG, "open format=$currentFormat live=$liveStreamHint headerKeys=${headers.keys.sorted()}")

        releasePlayer()
        if (mine != session) return -1

        val producer = textureRegistry.createSurfaceProducer()
        producer.setSize(1920, 1080)
        surfaceProducer = producer
        activeTextureId = producer.id()

        val selector = DefaultTrackSelector(
            context,
            AdaptiveTrackSelection.Factory(
                /* minDurationForQualityIncreaseMs = */ 12_000,
                /* maxDurationForQualityDecreaseMs = */ 8_000,
                /* minDurationToRetainAfterDiscardMs = */ 15_000,
                /* bandwidthFraction = */ 0.7f,
            ),
        )
        selector.parameters = selector.buildUponParameters()
            .setForceHighestSupportedBitrate(false)
            .setTunnelingEnabled(false)
            .setPreferredAudioLanguages(*audioAliases(pendingLanguage))
            .build()
        trackSelector = selector

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(minBuf, maxBuf, playBuf, rebuf)
            .setTargetBufferBytes(TARGET_BUFFER_BYTES)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBackBuffer(BACK_BUFFER_MS, false)
            .build()

        val renderers = DefaultRenderersFactory(context).apply {
            setEnableDecoderFallback(true)
            setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        }

        val player = ExoPlayer.Builder(context)
            .setRenderersFactory(renderers)
            .setTrackSelector(selector)
            .setLoadControl(loadControl)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .setHandleAudioBecomingNoisy(true)
            .build()

        producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                if (mine == session && !released) {
                    exoPlayer?.setVideoSurface(producer.surface)
                }
            }

            override fun onSurfaceCleanup() {
                if (mine == session) {
                    exoPlayer?.clearVideoSurface()
                }
            }
        })

        player.setVideoSurface(producer.surface)
        player.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            /* handleAudioFocus = */ true,
        )
        player.videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
        player.addListener(this)
        player.playWhenReady = true
        exoPlayer = player

        if (mine != session) {
            releasePlayer()
            return -1
        }

        applyQuality(pendingQuality)
        applyLanguage(pendingLanguage)
        loadSource(player, currentHeaders, currentFormat)
        mainHandler.removeCallbacks(tick)
        mainHandler.postDelayed(tick, 800)
        emitState(force = true)
        return producer.id()
    }

    private fun buildMediaItem(
        url: String,
        format: Format,
        drm: String,
        clearKey: String,
        licenseUrl: String,
        headers: Map<String, String>,
    ): MediaItem {
        val builder = MediaItem.Builder().setUri(url)
        when (format) {
            Format.HLS -> {
                builder.setMimeType("application/x-mpegurl")
                // Let ExoPlayer compute live target offset from the stream's own sliding window
                // instead of forcing 15s (which overflows 10–15s live playlists and causes
                // BehindLiveWindowException after a few seconds).
                builder.setLiveConfiguration(
                    MediaItem.LiveConfiguration.Builder()
                        .setMinPlaybackSpeed(0.97f)
                        .setMaxPlaybackSpeed(1.03f)
                        .build(),
                )
            }
            Format.DASH -> {
                builder.setMimeType("application/dash+xml")
                builder.setLiveConfiguration(
                    MediaItem.LiveConfiguration.Builder()
                        .setMinPlaybackSpeed(0.97f)
                        .setMaxPlaybackSpeed(1.03f)
                        .build(),
                )
            }
            Format.PROGRESSIVE -> {
                val path = url.substringBefore('?').substringBefore('#').lowercase()
                when {
                    path.endsWith(".ts") || path.endsWith(".js") || path.endsWith(".pdf") -> builder.setMimeType("video/mp2t")
                    path.endsWith(".mp3") -> builder.setMimeType("audio/mpeg")
                    path.endsWith(".aac") -> builder.setMimeType("audio/aac")
                    path.endsWith(".m4a") -> builder.setMimeType("audio/mp4")
                    path.endsWith(".mp4") || path.endsWith(".m4v") -> builder.setMimeType("video/mp4")
                    path.endsWith(".webm") -> builder.setMimeType("video/webm")
                    path.endsWith(".mkv") -> builder.setMimeType("video/x-matroska")
                }
            }
        }
        if (drm == "clearkey" || drm == "clear_key") {
            val json = clearKeyLicense(clearKey)
            if (json != null) {
                builder.setDrmConfiguration(
                    MediaItem.DrmConfiguration.Builder(C.CLEARKEY_UUID)
                        .setMultiSession(false)
                        .build(),
                )
            }
        } else if (drm.startsWith("widevine") && licenseUrl.isNotBlank()) {
            builder.setDrmConfiguration(
                MediaItem.DrmConfiguration.Builder(C.WIDEVINE_UUID)
                    .setLicenseUri(licenseUrl)
                    .setLicenseRequestHeaders(headers)
                    .setMultiSession(false)
                    .build(),
            )
        }
        return builder.build()
    }

    private fun attachDrm(
        factory: androidx.media3.exoplayer.source.MediaSource.Factory,
        drm: String,
        clearKey: String,
        licenseUrl: String,
        headers: Map<String, String>,
    ) {
        val manager = when {
            drm == "clearkey" || drm == "clear_key" -> {
                val json = clearKeyLicense(clearKey) ?: return
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(LocalMediaDrmCallback(json))
            }
            drm.startsWith("widevine") && licenseUrl.isNotBlank() -> {
                val callback = HttpMediaDrmCallback(
                    licenseUrl,
                    StreamHttpClient.dataSourceFactory(headers),
                )
                headers.forEach { (name, value) ->
                    if (value.isNotBlank()) callback.setKeyRequestProperty(name, value)
                }
                DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.WIDEVINE_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .setPlayClearSamplesWithoutKeys(true)
                    .build(callback)
            }
            else -> return
        }
        factory.setDrmSessionManagerProvider { manager }
    }

    private enum class Format { DASH, HLS, PROGRESSIVE }

    private fun classify(url: String): Format {
        val trimmed = url.trim()
        val path = trimmed.substringBefore('?').substringBefore('#').lowercase()
        return when {
            path.endsWith(".mpd") -> Format.DASH
            path.endsWith(".m3u8") || path.endsWith(".m3u") -> Format.HLS
            path.endsWith(".mp4") || path.endsWith(".m4v") || path.endsWith(".webm") ||
                path.endsWith(".mkv") || path.endsWith(".ts") || path.endsWith(".pdf") ||
                path.endsWith(".js") || path.endsWith(".bin") || path.endsWith(".dat") ||
                path.endsWith(".mp3") || path.endsWith(".aac") || path.endsWith(".flac") ||
                path.endsWith(".wav") || path.endsWith(".m4a") || path.endsWith(".ogg") -> Format.PROGRESSIVE
            trimmed.contains(".mpd", ignoreCase = true) &&
                !trimmed.contains(".m3u8", ignoreCase = true) -> Format.DASH
            trimmed.contains(".m3u8", ignoreCase = true) ||
                trimmed.contains(".m3u", ignoreCase = true) -> Format.HLS
            isRawTransportStream(trimmed) -> Format.PROGRESSIVE
            else -> Format.HLS
        }
    }

    /** Xtream and extension-less HTTP links are raw TS, not an HLS playlist. */
    private fun isRawTransportStream(url: String): Boolean {
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return false
        val path = uri.path?.lowercase().orEmpty()
        if (uri.scheme.equals("http", ignoreCase = true) && !path.contains('.')) return true
        return Regex(
            """^https?://[^/]+/(live|stream)/[^/]+/[^/]+/[^/?#]+$""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(url.substringBefore('#'))
    }

    private fun loadSource(player: ExoPlayer, headers: Map<String, String>, format: Format) {
        val dataSource = StreamHttpClient.dataSourceFactory(headers)
        val mediaItem = buildMediaItem(
            currentUrl,
            format,
            currentDrm,
            currentClearKey,
            currentLicenseUrl,
            headers,
        )
        val factory = when (format) {
            Format.DASH -> DashMediaSource.Factory(dataSource)
                .setLoadErrorHandlingPolicy(adaptiveRetryPolicy())
            Format.HLS -> HlsMediaSource.Factory(dataSource)
                .setAllowChunklessPreparation(false)
                .setLoadErrorHandlingPolicy(adaptiveRetryPolicy())
            Format.PROGRESSIVE -> ProgressiveMediaSource.Factory(dataSource)
                .setLoadErrorHandlingPolicy(adaptiveRetryPolicy())
        }
        attachDrm(factory, currentDrm, currentClearKey, currentLicenseUrl, headers)
        player.setMediaSource(factory.createMediaSource(mediaItem))
        player.prepare()
        player.playWhenReady = true
    }

    private fun pageHeaders(headers: Map<String, String>, url: String): Map<String, String>? {
        if (headers.keys.any { it.equals("Referer", ignoreCase = true) }) return null
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return null
        if (uri.scheme.isNullOrBlank() || uri.host.isNullOrBlank()) return null
        val port = when (uri.port) {
            -1, 80, 443 -> ""
            else -> ":${uri.port}"
        }
        val origin = "${uri.scheme}://${uri.host}$port"
        return LinkedHashMap(headers).apply {
            put("Origin", origin)
            put("Referer", "$origin/")
        }
    }

    private fun bareHeaders(headers: Map<String, String>): Map<String, String>? {
        val hasOriginOrRef = headers.keys.any {
            it.equals("Referer", ignoreCase = true) || it.equals("Origin", ignoreCase = true)
        }
        if (!hasOriginOrRef) return null
        return LinkedHashMap<String, String>().apply {
            headers.forEach { (k, v) ->
                if (!k.equals("Referer", ignoreCase = true) && !k.equals("Origin", ignoreCase = true)) {
                    put(k, v)
                }
            }
        }
    }

    private fun applyQuality(quality: String) {
        val selector = trackSelector ?: return
        val builder = selector.parameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
            .clearVideoSizeConstraints()
            .setMinVideoSize(0, 0)
            .setMinVideoBitrate(0)
        when {
            quality.equals("Auto", ignoreCase = true) -> {
                builder
                    .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .setForceHighestSupportedBitrate(false)
            }
            quality.equals("High", ignoreCase = true) -> {
                builder
                    .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .setForceHighestSupportedBitrate(true)
            }
            else -> {
                val height = quality.filter { it.isDigit() }.toIntOrNull() ?: DEFAULT_MAX_HEIGHT
                val bitrate = when {
                    height <= 240 -> 500_000
                    height <= 360 -> 1_100_000
                    height <= 480 -> 1_800_000
                    height <= 540 -> 2_400_000
                    height <= 720 -> 4_000_000
                    else -> Int.MAX_VALUE
                }
                builder
                    .setMaxVideoSize(Int.MAX_VALUE, height)
                    .setMaxVideoBitrate(bitrate)
                    .setForceHighestSupportedBitrate(false)
            }
        }
        selector.parameters = builder.build()
    }

    private fun applyLanguage(language: String) {
        val selector = trackSelector ?: return
        selector.parameters = selector.parameters.buildUpon()
            .setPreferredAudioLanguages(*audioAliases(language))
            .build()
    }

    private fun audioAliases(language: String): Array<String> {
        return if (language.lowercase().startsWith("en")) {
            arrayOf("en", "eng", "en-us", "en-gb")
        } else {
            arrayOf("sw", "swa", "swh", "sw-tz", "sw-ke")
        }
    }

    /**
     * Context-aware retry policy:
     * - Before playback starts: fail fast on 401/403/404/410 so header/format fallback runs quickly.
     * - During active playback: tolerate transient 404s (live CDN segment propagation lag) and
     *   mobile network blips up to 6 retries, while failing fast on 401/403/410 so Flutter can
     *   immediately refresh an expired stream token.
     */
    private fun adaptiveRetryPolicy(): LoadErrorHandlingPolicy {
        return object : DefaultLoadErrorHandlingPolicy(6) {
            override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                val code = (loadErrorInfo.exception as? HttpDataSource.InvalidResponseCodeException)?.responseCode
                if (code == 401 || code == 403 || code == 410) {
                    return C.TIME_UNSET
                }
                if (code == 404) {
                    if (!hasStartedPlayback) return C.TIME_UNSET
                    // Live edge segments sometimes 404 momentarily before origin-to-edge propagation.
                    return if (loadErrorInfo.errorCount <= 3) {
                        (loadErrorInfo.errorCount * 700L).coerceAtMost(2_500L)
                    } else {
                        C.TIME_UNSET
                    }
                }
                val maxRetries = if (hasStartedPlayback) 6 else 3
                if (loadErrorInfo.errorCount > maxRetries) return C.TIME_UNSET
                return (loadErrorInfo.errorCount * 800L).coerceAtMost(4_000L)
            }

            override fun getMinimumLoadableRetryCount(dataType: Int): Int {
                return if (hasStartedPlayback) 6 else 3
            }
        }
    }

    private fun isLikelyLive(player: ExoPlayer): Boolean {
        val dur = player.duration
        return liveStreamHint ||
            player.isCurrentMediaItemLive ||
            !player.isCurrentMediaItemSeekable ||
            dur == C.TIME_UNSET ||
            dur <= 0L
    }

    private fun checkPlaybackHealth() {
        val player = exoPlayer ?: return
        if (recoveryPending || !player.playWhenReady) return
        val now = SystemClock.elapsedRealtime()
        val pos = player.currentPosition

        if (player.isPlaying) {
            if (!hasStartedPlayback && (pos > 0L || player.playbackState == Player.STATE_READY)) {
                hasStartedPlayback = true
            }
            if (pos != lastPositionMs) {
                lastPositionMs = pos
                lastProgressAtMs = now
                bufferingStartedAtMs = 0L
                if (playingSinceMs == 0L) playingSinceMs = now
                if (recoveries > 0 && (now - playingSinceMs) >= HEALTHY_RESET_MS) {
                    recoveries = 0
                }
            } else if (hasStartedPlayback && isLikelyLive(player) && lastProgressAtMs > 0L &&
                (now - lastProgressAtMs) >= POSITION_FREEZE_MS
            ) {
                Log.w(TAG, "watchdog: live position frozen for ${now - lastProgressAtMs}ms, recovering")
                scheduleLiveRecovery(reloadSource = true, reason = "position_frozen")
            }
        } else if (player.playbackState == Player.STATE_BUFFERING) {
            playingSinceMs = 0L
            if (bufferingStartedAtMs == 0L) bufferingStartedAtMs = now
            if (hasStartedPlayback && isLikelyLive(player) &&
                (now - bufferingStartedAtMs) >= BUFFER_STALL_MS
            ) {
                Log.w(TAG, "watchdog: live buffering stalled for ${now - bufferingStartedAtMs}ms, recovering")
                scheduleLiveRecovery(reloadSource = true, reason = "buffer_stall")
            }
        }
    }

    private fun scheduleLiveRecovery(reloadSource: Boolean, reason: String) {
        val player = exoPlayer ?: return
        if (recoveryPending) return
        if (recoveries >= MAX_LIVE_RECOVERIES) {
            Log.e(TAG, "live recovery exhausted ($reason)")
            emitError("Mtandao umekatika. Tafadhali jaribu tena.", code = -1, needsRefresh = true)
            return
        }
        val mine = session
        recoveries++
        recoveryPending = true
        bufferingStartedAtMs = 0L
        playingSinceMs = 0L
        val delayMs = if (!reloadSource && recoveries == 1) 150L else (recoveries * 700L).coerceAtMost(3_000L)
        Log.w(TAG, "recover live playback #$recoveries reason=$reason reload=$reloadSource delay=${delayMs}ms")
        emit(
            mapOf(
                "type" to "state",
                "textureId" to activeTextureId,
                "playing" to false,
                "buffering" to true,
                "position" to (player.currentPosition.coerceAtLeast(0L) / 1000.0),
                "duration" to 0.0,
                "force" to true,
            ),
        )
        mainHandler.postDelayed(
            {
                recoveryPending = false
                if (released || mine != session) return@postDelayed
                val active = exoPlayer ?: return@postDelayed
                lastProgressAtMs = SystemClock.elapsedRealtime()
                lastPositionMs = C.TIME_UNSET
                if (reloadSource) {
                    loadSource(active, currentHeaders, currentFormat)
                } else {
                    active.seekToDefaultPosition()
                    active.prepare()
                    active.playWhenReady = true
                }
            },
            delayMs,
        )
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        val player = exoPlayer
        val now = SystemClock.elapsedRealtime()
        when (playbackState) {
            Player.STATE_READY -> {
                bufferingStartedAtMs = 0L
                if (player != null && player.playWhenReady) {
                    hasStartedPlayback = true
                    lastProgressAtMs = now
                }
            }
            Player.STATE_BUFFERING -> {
                if (bufferingStartedAtMs == 0L) bufferingStartedAtMs = now
            }
            Player.STATE_ENDED -> {
                if (player != null && player.playWhenReady && hasStartedPlayback && isLikelyLive(player)) {
                    // Live IPTV / HLS / TS servers often send a clean TCP EOF after 15–60s;
                    // automatically reconnect instead of freezing on the last frame.
                    scheduleLiveRecovery(reloadSource = true, reason = "state_ended")
                    return
                }
            }
        }
        emitState(force = true)
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        val now = SystemClock.elapsedRealtime()
        if (isPlaying) {
            hasStartedPlayback = true
            bufferingStartedAtMs = 0L
            lastProgressAtMs = now
            if (playingSinceMs == 0L) playingSinceMs = now
        } else {
            playingSinceMs = 0L
        }
        emitState(force = true)
    }

    override fun onTracksChanged(tracks: Tracks) {
        val heights = linkedSetOf<Int>()
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_VIDEO) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val height = group.getTrackFormat(i).height
                if (height > 0) heights.add(height)
            }
        }
        val key = heights.sorted().joinToString(",")
        if (key == lastHeightsKey) return
        lastHeightsKey = key
        val qualities = heights.sorted().map { "${it}p" } + "Auto"
        emit(
            mapOf(
                "type" to "tracks",
                "textureId" to activeTextureId,
                "qualities" to qualities,
                "languages" to listOf("sw", "en"),
                "activeQuality" to pendingQuality,
                "activeLanguage" to pendingLanguage,
            ),
        )
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        if (videoSize.width <= 0 || videoSize.height <= 0) return
        surfaceProducer?.setSize(videoSize.width, videoSize.height)
        emit(
            mapOf(
                "type" to "videoSize",
                "textureId" to activeTextureId,
                "width" to videoSize.width,
                "height" to videoSize.height,
            ),
        )
    }

    override fun onPlayerError(error: PlaybackException) {
        val player = exoPlayer
        val code = httpStatus(error)
        val causeNames = generateSequence(error as Throwable) { it.cause }
            .map { it.javaClass.simpleName }
            .toSet()

        // 1. Live window drift / playlist reset / playlist stuck: always recover live playback.
        val isLiveWindowOrPlaylist =
            error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW ||
                "PlaylistResetException" in causeNames ||
                "PlaylistStuckException" in causeNames
        if (player != null && isLiveWindowOrPlaylist) {
            val needReload = "PlaylistStuckException" in causeNames || recoveries >= 2
            scheduleLiveRecovery(reloadSource = needReload, reason = "live_playlist_${error.errorCode}")
            return
        }

        // 2. Mid-stream failures (stream ALREADY played well before failing):
        // NEVER scramble headers or flip HLS <-> Progressive on a stream that already worked!
        if (player != null && hasStartedPlayback) {
            if (code == 401 || code == 403 || code == 410) {
                // Token or signed URL expired mid-stream -> tell Flutter to fetch a fresh stream URL.
                Log.w(TAG, "mid-stream HTTP $code -> requesting fresh stream token")
                emitError(error.message ?: "Stream token expired ($code)", code = code, needsRefresh = true)
                return
            }
            val isMidStreamRecoverable =
                error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_UNSPECIFIED ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE ||
                    error.errorCode == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ||
                    error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED ||
                    error.errorCode == PlaybackException.ERROR_CODE_DECODING_FAILED ||
                    error.errorCode == PlaybackException.ERROR_CODE_AUDIO_TRACK_WRITE_FAILED ||
                    error.errorCode == PlaybackException.ERROR_CODE_VIDEO_FRAME_PROCESSING_FAILED ||
                    code == 404 ||
                    (code != null && code >= 500)
            if (isMidStreamRecoverable) {
                scheduleLiveRecovery(reloadSource = true, reason = "mid_stream_${code ?: error.errorCode}")
                return
            }
        }

        // 3. Initial startup probing (only BEFORE playback has started):
        if (player != null && !hasStartedPlayback && (code == 403 || code == 404) && !triedPageHeaders) {
            val withPage = pageHeaders(currentHeaders, currentUrl)
            if (withPage != null) {
                triedPageHeaders = true
                currentHeaders = withPage
                Log.i(TAG, "retry with page headers after HTTP $code keys=${withPage.keys.sorted()}")
                loadSource(player, withPage, currentFormat)
                return
            }
        }
        if (player != null && !hasStartedPlayback && code == 403 && !triedBareHeaders) {
            val stripped = bareHeaders(currentHeaders)
            if (stripped != null) {
                triedBareHeaders = true
                currentHeaders = stripped
                Log.i(TAG, "retry without Origin/Referer after HTTP 403 keys=${stripped.keys.sorted()}")
                loadSource(player, stripped, currentFormat)
                return
            }
        }
        val badContainer = error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED ||
            error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED ||
            error.errorCode == PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED ||
            code == 404
        if (player != null && !hasStartedPlayback && badContainer && !triedOtherFormat && currentFormat != Format.DASH) {
            triedOtherFormat = true
            currentFormat = if (currentFormat == Format.HLS) Format.PROGRESSIVE else Format.HLS
            Log.i(TAG, "retry format=$currentFormat after ${code ?: error.errorCode}")
            loadSource(player, currentHeaders, currentFormat)
            return
        }

        Log.e(TAG, "playback failed code=$code errorCode=${error.errorCode}", error)
        emitError(
            error.message ?: "Video haikuweza kuchezwa.",
            code = code ?: error.errorCode,
            needsRefresh = hasStartedPlayback || code == 401 || code == 403 || code == 410,
        )
    }

    private fun emitError(message: String, code: Int, needsRefresh: Boolean) {
        emit(
            mapOf(
                "type" to "error",
                "textureId" to activeTextureId,
                "message" to message,
                "code" to code,
                "needsRefresh" to needsRefresh,
            ),
        )
    }

    private fun httpStatus(error: PlaybackException): Int? {
        return generateSequence(error as Throwable) { it.cause }
            .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
            .firstOrNull()
            ?.responseCode
    }

    private fun emitState(force: Boolean) {
        val player = exoPlayer ?: return
        val buffering = recoveryPending || (player.playbackState == Player.STATE_BUFFERING && !player.isPlaying)
        emit(
            mapOf(
                "type" to "state",
                "textureId" to activeTextureId,
                "playing" to player.isPlaying,
                "buffering" to buffering,
                "position" to (player.currentPosition.coerceAtLeast(0L) / 1000.0),
                "duration" to if (player.duration > 0 && player.duration != C.TIME_UNSET) {
                    player.duration / 1000.0
                } else {
                    0.0
                },
                "force" to force,
            ),
        )
    }

    private fun emit(payload: Map<String, Any?>) {
        val sink = eventSink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    private fun releasePlayer() {
        mainHandler.removeCallbacksAndMessages(null)
        recoveryPending = false
        exoPlayer?.removeListener(this)
        exoPlayer?.clearVideoSurface()
        exoPlayer?.release()
        exoPlayer = null
        trackSelector = null
        surfaceProducer?.setCallback(null)
        surfaceProducer?.release()
        surfaceProducer = null
        activeTextureId = -1
    }

    private fun clearKeyLicense(raw: String): ByteArray? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        // Already JWK JSON format
        if (trimmed.startsWith("{")) {
            return runCatching {
                val obj = JSONObject(trimmed)
                if (obj.has("keys")) {
                    obj.toString().toByteArray(Charsets.UTF_8)
                } else {
                    val keys = JSONArray()
                    val iter = obj.keys()
                    while (iter.hasNext()) {
                        val kidHex = iter.next()
                        val keyHex = obj.optString(kidHex)
                        val kid = hexToBase64Url(kidHex)
                        val key = hexToBase64Url(keyHex)
                        if (kid != null && key != null) {
                            keys.put(JSONObject().put("kty", "oct").put("kid", kid).put("k", key))
                        }
                    }
                    if (keys.length() == 0) null else JSONObject().put("keys", keys).put("type", "temporary").toString().toByteArray(Charsets.UTF_8)
                }
            }.getOrNull()
        }
        val keys = JSONArray()
        for (pair in trimmed.split(Regex("""[\s,;|]+"""))) {
            val parts = pair.trim().split(':')
            if (parts.size != 2) continue
            val kid = hexToBase64Url(parts[0]) ?: continue
            val key = hexToBase64Url(parts[1]) ?: continue
            keys.put(JSONObject().put("kty", "oct").put("kid", kid).put("k", key))
        }
        if (keys.length() == 0) return null
        return JSONObject()
            .put("keys", keys)
            .put("type", "temporary")
            .toString()
            .toByteArray(Charsets.UTF_8)
    }

    private fun hexToBase64Url(raw: String): String? {
        val hex = raw.trim().replace("-", "")
        if (hex.length < 2 || hex.length % 2 != 0) return null
        return try {
            val bytes = ByteArray(hex.length / 2)
            for (i in bytes.indices) {
                bytes[i] = hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
            }
            Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        private const val TAG = "MixMaxPlayer"
        private const val METHOD = "mixmax/native_player"
        private const val EVENTS = "mixmax/native_player_events"
        private const val MIN_BUFFER_MS = 15_000
        private const val MAX_BUFFER_MS = 30_000
        private const val BUFFER_FOR_PLAYBACK_MS = 1_500
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 2_500
        private const val BACK_BUFFER_MS = 5_000
        private const val TARGET_BUFFER_BYTES = 16 * 1024 * 1024 // 16 MB heap cap
        private const val DEFAULT_MAX_HEIGHT = 480
        private const val MAX_LIVE_RECOVERIES = 8
        private const val BUFFER_STALL_MS = 12_000L
        private const val POSITION_FREEZE_MS = 10_000L
        private const val HEALTHY_RESET_MS = 8_000L
    }
}
