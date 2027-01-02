package com.mixmax.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Lightweight audio-only Media3 ExoPlayer backed by OkHttp for live Tanzania FM / Icecast /
 * Shoutcast / HLS radio streams. Emits playback state + live ICY song/show metadata.
 */
@OptIn(UnstableApi::class)
class NativeRadioPlayer(
    private val context: Context,
    flutterEngine: FlutterEngine,
) : MethodChannel.MethodCallHandler, Player.Listener {

    private val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD)
    private val eventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var eventSink: EventChannel.EventSink? = null
    private var exoPlayer: ExoPlayer? = null
    private var currentUrl = ""
    private var currentStationId = ""
    private var nowPlayingTitle = ""
    private var triedHlsFallback = false
    private var hasStarted = false
    private var recoveries = 0
    private var released = false

    fun attach() {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
                emitState()
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    fun detach() {
        released = true
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        releasePlayer()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "playUrl" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val stationId = call.argument<String>("stationId")?.trim().orEmpty()
                if (url.isEmpty()) {
                    result.error("empty_url", "URL ya redio haipo", null)
                    return
                }
                try {
                    playUrl(url, stationId)
                    result.success(null)
                } catch (e: Exception) {
                    Log.e(TAG, "playUrl failed", e)
                    result.error("radio_failed", e.message ?: "Imeshindwa kucheza redio", null)
                }
            }
            "play" -> {
                exoPlayer?.playWhenReady = true
                emitState()
                result.success(null)
            }
            "pause" -> {
                exoPlayer?.playWhenReady = false
                emitState()
                result.success(null)
            }
            "stop" -> {
                releasePlayer()
                currentUrl = ""
                currentStationId = ""
                nowPlayingTitle = ""
                emit(mapOf("type" to "state", "playing" to false, "buffering" to false, "stopped" to true))
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun playUrl(url: String, stationId: String) {
        releasePlayer()
        currentUrl = url
        currentStationId = stationId
        nowPlayingTitle = ""
        triedHlsFallback = false
        hasStarted = false
        recoveries = 0

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(15_000, 45_000, 800, 2_000)
            .build()

        val player = ExoPlayer.Builder(context)
            .setLoadControl(loadControl)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .setHandleAudioBecomingNoisy(true)
            .build()

        player.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                .build(),
            /* handleAudioFocus = */ true,
        )
        player.addListener(this)
        exoPlayer = player

        val isHls = url.lowercase().contains(".m3u8")
        loadStream(player, url, isHls)
        emit(
            mapOf(
                "type" to "state",
                "stationId" to currentStationId,
                "playing" to false,
                "buffering" to true,
                "title" to "",
            ),
        )
    }

    private fun loadStream(player: ExoPlayer, url: String, useHls: Boolean) {
        val headers = linkedMapOf(
            "User-Agent" to PlaybackHttpHeaders.USER_AGENT,
            "Accept" to "*/*",
            "Icy-MetaData" to "1",
            "Connection" to "keep-alive",
        )
        val dataSourceFactory = StreamHttpClient.dataSourceFactory(headers)
        val mediaItem = MediaItem.Builder().setUri(url).build()
        val mediaSource = if (useHls) {
            HlsMediaSource.Factory(dataSourceFactory)
                .setLoadErrorHandlingPolicy(DefaultLoadErrorHandlingPolicy(4))
                .createMediaSource(mediaItem)
        } else {
            ProgressiveMediaSource.Factory(dataSourceFactory)
                .setLoadErrorHandlingPolicy(DefaultLoadErrorHandlingPolicy(4))
                .createMediaSource(mediaItem)
        }
        player.setMediaSource(mediaSource)
        player.prepare()
        player.playWhenReady = true
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        val player = exoPlayer
        if (playbackState == Player.STATE_ENDED && player != null && player.playWhenReady &&
            hasStarted && currentUrl.isNotEmpty() && recoveries < 6
        ) {
            recoveries++
            val useHls = currentUrl.lowercase().contains(".m3u8") != triedHlsFallback
            Log.w(TAG, "radio ended unexpectedly, reconnecting #$recoveries")
            mainHandler.postDelayed({
                if (!released && exoPlayer === player && currentUrl.isNotEmpty()) {
                    loadStream(player, currentUrl, useHls)
                }
            }, (recoveries * 800L).coerceAtMost(3_000L))
            return
        }
        emitState()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying) {
            hasStarted = true
            recoveries = 0
        }
        emitState()
    }

    override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) {
        val title = listOfNotNull(
            mediaMetadata.title?.toString()?.trim()?.takeIf { it.isNotEmpty() },
            mediaMetadata.artist?.toString()?.trim()?.takeIf { it.isNotEmpty() },
        ).joinToString(" · ")
        if (title.isNotEmpty() && title != nowPlayingTitle) {
            nowPlayingTitle = title
            emitState()
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        val player = exoPlayer
        if (player != null && hasStarted && currentUrl.isNotEmpty() && recoveries < 6) {
            recoveries++
            val useHls = currentUrl.lowercase().contains(".m3u8") != triedHlsFallback
            Log.w(TAG, "radio mid-stream error (${error.errorCode}), reconnecting #$recoveries")
            mainHandler.postDelayed({
                if (!released && exoPlayer === player && currentUrl.isNotEmpty()) {
                    loadStream(player, currentUrl, useHls)
                }
            }, (recoveries * 800L).coerceAtMost(3_000L))
            return
        }
        if (player != null && !triedHlsFallback && currentUrl.isNotEmpty()) {
            triedHlsFallback = true
            val wasHls = currentUrl.lowercase().contains(".m3u8")
            Log.w(TAG, "radio error (${error.errorCode}), retrying as ${if (wasHls) "progressive" else "hls"}")
            loadStream(player, currentUrl, !wasHls)
            return
        }
        Log.e(TAG, "radio playback failed: ${error.errorCode}", error)
        emit(
            mapOf(
                "type" to "error",
                "stationId" to currentStationId,
                "message" to "Kituo hiki cha redio hakipatikani kwa sasa. Jaribu kingine.",
            ),
        )
    }

    private fun emitState() {
        val player = exoPlayer ?: return
        val buffering = player.playbackState == Player.STATE_BUFFERING && !player.isPlaying
        emit(
            mapOf(
                "type" to "state",
                "stationId" to currentStationId,
                "playing" to player.isPlaying,
                "buffering" to buffering,
                "stopped" to false,
                "title" to nowPlayingTitle,
            ),
        )
    }

    private fun emit(payload: Map<String, Any?>) {
        if (released) return
        val sink = eventSink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    private fun releasePlayer() {
        mainHandler.removeCallbacksAndMessages(null)
        exoPlayer?.removeListener(this)
        exoPlayer?.stop()
        exoPlayer?.release()
        exoPlayer = null
    }

    companion object {
        private const val TAG = "MixMaxRadio"
        private const val METHOD = "mixmax/radio_player"
        private const val EVENTS = "mixmax/radio_player_events"
    }
}
