package com.example.appislam

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * مشغّل فيديو أصلي مبني على Android Media3 ExoPlayer ويعرض عبر Flutter SurfaceTextureEntry.
 * يستخدم نافذة تخزين مؤقت منضبطة (6s–12s وبحد أقصى 4 MB) مع إيقاف التحميل عند Pause
 * بعد هامش أمان 5 ثوانٍ، وقتل الاتصال الشبكي فورياً عند dispose().
 */
@OptIn(UnstableApi::class)
class NativeExoVideoPlugin(
    private val context: Context,
    private val flutterEngine: FlutterEngine
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "NativeExoVideo"
        private const val METHOD_CHANNEL = "com.example.appislam/native_exo_video"
        private const val EVENT_CHANNEL = "com.example.appislam/native_exo_video_events"
        private const val PROGRESS_INTERVAL_MS = 250L
        private const val PAUSE_BUFFER_CAP_US = 5_000_000L
        private const val VIDEO_TARGET_BUFFER_BYTES = 4 * 1024 * 1024
    }

    private class PauseAwareSlidingLoadControl(
        private val delegate: DefaultLoadControl
    ) : LoadControl by delegate {

        @Volatile
        var isPausedByUser: Boolean = false

        override fun shouldContinueLoading(parameters: LoadControl.Parameters): Boolean {
            if (isPausedByUser && parameters.bufferedDurationUs >= PAUSE_BUFFER_CAP_US) {
                return false
            }
            return delegate.shouldContinueLoading(parameters)
        }
    }

    private data class PlayerInstance(
        val playerId: Int,
        val player: ExoPlayer,
        val loadControl: PauseAwareSlidingLoadControl,
        val textureEntry: TextureRegistry.SurfaceTextureEntry,
        val surface: Surface,
        var listener: Player.Listener? = null,
        @Volatile var isInitialized: Boolean = false,
        @Volatile var hasError: Boolean = false,
        @Volatile var errorMessage: String? = null,
        @Volatile var videoWidth: Int = 0,
        @Volatile var videoHeight: Int = 0,
        @Volatile var rotationDegrees: Int = 0,
        @Volatile var disposed: Boolean = false
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
    private val players = ConcurrentHashMap<Int, PlayerInstance>()
    private val nextPlayerId = AtomicInteger(1)

    @Volatile
    private var eventSink: EventChannel.EventSink? = null
    private var isTickerScheduled = false

    private val progressRunnable = object : Runnable {
        override fun run() {
            var anyActive = false
            for (inst in players.values.toList()) {
                if (!inst.disposed &&
                    (inst.player.isPlaying || inst.player.playbackState == Player.STATE_BUFFERING)
                ) {
                    anyActive = true
                    emitState(inst, "progress")
                }
            }
            if (anyActive && eventSink != null) {
                mainHandler.postDelayed(this, PROGRESS_INTERVAL_MS)
            } else {
                isTickerScheduled = false
            }
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        mainHandler.post {
            eventSink = events
            for (inst in players.values.toList()) {
                if (!inst.disposed && (inst.isInitialized || inst.hasError)) {
                    emitState(inst, "sync")
                }
            }
            updateProgressTicker()
        }
    }

    override fun onCancel(arguments: Any?) {
        mainHandler.post {
            eventSink = null
            stopProgressTicker()
        }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        runOnMain {
            when (call.method) {
                "create" -> handleCreate(call, result)
                "play" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        if (inst.player.playbackState == Player.STATE_ENDED) {
                            inst.player.seekTo(0L)
                        }
                        inst.loadControl.isPausedByUser = false
                        inst.player.playWhenReady = true
                        emitState(inst, "playPause")
                        updateProgressTicker()
                    }
                    result.success(null)
                }
                "pause" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.loadControl.isPausedByUser = true
                        inst.player.playWhenReady = false
                        emitState(inst, "playPause")
                        updateProgressTicker()
                    }
                    result.success(null)
                }
                "seekTo" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val positionMs = (call.argument<Number>("positionMs") ?: 0L).toLong().coerceAtLeast(0L)
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.seekTo(positionMs)
                        emitState(inst, "seek")
                    }
                    result.success(null)
                }
                "setVolume" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val volume = (call.argument<Number>("volume") ?: 1.0).toFloat().coerceIn(0f, 1f)
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.volume = volume
                    }
                    result.success(null)
                }
                "setLooping" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val looping = call.argument<Boolean>("looping") ?: false
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.repeatMode =
                            if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                    }
                    result.success(null)
                }
                "setPlaybackSpeed" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val speed = (call.argument<Number>("speed") ?: 1.0).toFloat().coerceAtLeast(0.25f)
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.setPlaybackSpeed(speed)
                    }
                    result.success(null)
                }
                "dispose" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    if (playerId != null) {
                        disposePlayerInternal(playerId)
                    }
                    result.success(null)
                }
                "disposeAll" -> {
                    disposeAllInternal()
                    result.success(null)
                }
                "getState" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        emitState(inst, "sync")
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun handleCreate(call: MethodCall, result: MethodChannel.Result) {
        val source = call.argument<String>("source")?.trim() ?: ""
        val isNetwork = call.argument<Boolean>("isNetwork") ?: false
        val looping = call.argument<Boolean>("looping") ?: false
        val rawHeaders = call.argument<Map<*, *>>("headers")

        if (source.isEmpty()) {
            result.error("INVALID_SOURCE", "Empty video source", null)
            return
        }

        val playerId = nextPlayerId.getAndIncrement()
        var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
        var surface: Surface? = null
        var exoPlayer: ExoPlayer? = null

        try {
            textureEntry = flutterEngine.renderer.createSurfaceTexture()
            surface = Surface(textureEntry.surfaceTexture())

            val mediaSourceFactory = if (isNetwork) {
                val headers = mutableMapOf<String, String>()
                rawHeaders?.forEach { (k, v) ->
                    val key = k?.toString()?.trim()
                    val value = v?.toString()?.trim()
                    if (!key.isNullOrEmpty() && !value.isNullOrEmpty()) {
                        headers[key] = value
                    }
                }
                val httpFactory = DefaultHttpDataSource.Factory()
                    .setAllowCrossProtocolRedirects(true)
                    .setConnectTimeoutMs(15_000)
                    .setReadTimeoutMs(15_000)
                val ua = headers["User-Agent"] ?: headers["user-agent"]
                if (!ua.isNullOrBlank()) {
                    httpFactory.setUserAgent(ua)
                }
                if (headers.isNotEmpty()) {
                    httpFactory.setDefaultRequestProperties(headers)
                }
                DefaultMediaSourceFactory(httpFactory)
            } else {
                DefaultMediaSourceFactory(DefaultDataSource.Factory(context))
            }

            val defaultLoadControl = DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    6_000,   // minBufferMs
                    12_000,  // maxBufferMs
                    800,     // bufferForPlaybackMs
                    1_500    // bufferForPlaybackAfterRebufferMs
                )
                .setBackBuffer(5_000, false)
                .setTargetBufferBytes(VIDEO_TARGET_BUFFER_BYTES)
                .setPrioritizeTimeOverSizeThresholds(false)
                .build()

            val loadControl = PauseAwareSlidingLoadControl(defaultLoadControl)

            exoPlayer = ExoPlayer.Builder(context)
                .setMediaSourceFactory(mediaSourceFactory)
                .setLoadControl(loadControl)
                .build()

            val instance = PlayerInstance(
                playerId = playerId,
                player = exoPlayer,
                loadControl = loadControl,
                textureEntry = textureEntry,
                surface = surface
            )

            val listener = object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) {
                    if (instance.disposed) return
                    when (playbackState) {
                        Player.STATE_READY -> {
                            instance.isInitialized = true
                            instance.hasError = false
                            val vSize = exoPlayer.videoSize
                            if (vSize.width > 0 && vSize.height > 0) {
                                instance.videoWidth = vSize.width
                                instance.videoHeight = vSize.height
                                instance.rotationDegrees = vSize.unappliedRotationDegrees
                            }
                            emitState(instance, "ready")
                        }
                        Player.STATE_BUFFERING -> {
                            emitState(instance, "buffering")
                        }
                        Player.STATE_ENDED -> {
                            emitState(instance, "ended")
                        }
                        else -> {
                            emitState(instance, "state")
                        }
                    }
                    updateProgressTicker()
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    if (instance.disposed) return
                    emitState(instance, "playPause")
                    updateProgressTicker()
                }

                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (instance.disposed) return
                    if (videoSize.width > 0 && videoSize.height > 0) {
                        instance.videoWidth = videoSize.width
                        instance.videoHeight = videoSize.height
                        instance.rotationDegrees = videoSize.unappliedRotationDegrees
                        emitState(instance, "videoSizeChanged")
                    }
                }

                override fun onPlayerError(error: PlaybackException) {
                    if (instance.disposed) return
                    instance.hasError = true
                    instance.errorMessage = "${error.errorCodeName}: ${error.message ?: "Playback error"}"
                    emitState(instance, "error")
                    updateProgressTicker()
                }
            }

            instance.listener = listener
            players[playerId] = instance

            exoPlayer.addListener(listener)
            exoPlayer.setVideoSurface(surface)
            exoPlayer.repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            exoPlayer.playWhenReady = false

            val uri = if (isNetwork) Uri.parse(source) else Uri.fromFile(File(source))
            exoPlayer.setMediaItem(MediaItem.fromUri(uri))
            exoPlayer.prepare()

            result.success(
                mapOf(
                    "playerId" to playerId,
                    "textureId" to textureEntry.id()
                )
            )
        } catch (e: Exception) {
            Log.e(TAG, "Failed to create NativeExoVideo player: $e")
            players.remove(playerId)
            try {
                exoPlayer?.release()
            } catch (_: Exception) {}
            try {
                surface?.release()
            } catch (_: Exception) {}
            try {
                textureEntry?.release()
            } catch (_: Exception) {}
            result.error("CREATE_FAILED", e.message ?: "Failed to create video player", null)
        }
    }

    private fun emitState(inst: PlayerInstance, eventType: String) {
        if (inst.disposed) return
        val sink = eventSink ?: return
        val player = inst.player
        val durationMs = if (player.duration == C.TIME_UNSET || player.duration < 0L) 0L else player.duration
        val positionMs = player.currentPosition.coerceAtLeast(0L)
        val bufferedEndMs = player.bufferedPosition.coerceAtLeast(0L)

        val payload = hashMapOf<String, Any?>(
            "playerId" to inst.playerId,
            "eventType" to eventType,
            "isInitialized" to inst.isInitialized,
            "isPlaying" to player.isPlaying,
            "isBuffering" to (player.playbackState == Player.STATE_BUFFERING),
            "positionMs" to positionMs,
            "bufferedEndMs" to bufferedEndMs,
            "durationMs" to durationMs,
            "videoWidth" to inst.videoWidth,
            "videoHeight" to inst.videoHeight,
            "rotationDegrees" to inst.rotationDegrees,
            "hasError" to inst.hasError,
            "errorMessage" to inst.errorMessage
        )
        try {
            sink.success(payload)
        } catch (e: Exception) {
            Log.w(TAG, "Failed emitting video event: $e")
        }
    }

    private fun updateProgressTicker() {
        val hasActive = players.values.any {
            !it.disposed && (it.player.isPlaying || it.player.playbackState == Player.STATE_BUFFERING)
        }
        if (hasActive && eventSink != null) {
            if (!isTickerScheduled) {
                isTickerScheduled = true
                mainHandler.postDelayed(progressRunnable, PROGRESS_INTERVAL_MS)
            }
        } else {
            stopProgressTicker()
        }
    }

    private fun stopProgressTicker() {
        isTickerScheduled = false
        mainHandler.removeCallbacks(progressRunnable)
    }

    private fun disposePlayerInternal(playerId: Int) {
        val inst = players.remove(playerId) ?: return
        inst.disposed = true
        try {
            inst.listener?.let { inst.player.removeListener(it) }
            inst.player.playWhenReady = false
            inst.player.stop()
            inst.player.clearMediaItems()
            inst.player.clearVideoSurface()
            inst.player.release()
        } catch (e: Exception) {
            Log.w(TAG, "Error releasing ExoPlayer $playerId: $e")
        }
        try {
            inst.surface.release()
        } catch (_: Exception) {}
        try {
            inst.textureEntry.release()
        } catch (_: Exception) {}
        updateProgressTicker()
    }

    private fun disposeAllInternal() {
        val ids = players.keys.toList()
        for (id in ids) {
            disposePlayerInternal(id)
        }
        stopProgressTicker()
    }

    fun disposeAll() {
        runOnMain {
            disposeAllInternal()
        }
    }
}
