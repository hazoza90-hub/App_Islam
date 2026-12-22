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
import androidx.media3.common.Timeline
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheKeyFactory
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.analytics.PlayerId
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.TrackGroupArray
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.Allocator
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Native video player backed by Android Media3 ExoPlayer rendered into a
 * Flutter SurfaceTextureEntry. Uses a byte-bounded playback buffer (4 MB max)
 * and a 10-second pause buffer cap (stops loading completely after 10s when paused),
 * with instant teardown on dispose().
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
        internal const val PAUSE_BUFFER_CAP_US = 10_000_000L
        internal const val VIDEO_TARGET_BUFFER_BYTES = 4 * 1024 * 1024
        private const val HTTP_CONNECT_TIMEOUT_MS = 20_000
        private const val HTTP_READ_TIMEOUT_MS = 20_000
        private const val DISK_CACHE_MAX_BYTES = 128L * 1024L * 1024L
        private const val DISK_CACHE_DIR_NAME = "exo_video_cache"

        @Volatile
        private var sharedDiskCache: SimpleCache? = null

        @Synchronized
        internal fun getOrCreateDiskCache(context: Context): SimpleCache? {
            sharedDiskCache?.let { return it }
            return try {
                val appCtx = context.applicationContext
                val cacheDir = File(appCtx.cacheDir, DISK_CACHE_DIR_NAME)
                val evictor = LeastRecentlyUsedCacheEvictor(DISK_CACHE_MAX_BYTES)
                val dbProvider = StandaloneDatabaseProvider(appCtx)
                SimpleCache(cacheDir, evictor, dbProvider).also {
                    sharedDiskCache = it
                    Log.i(TAG, "SimpleCache ready (${DISK_CACHE_MAX_BYTES / (1024 * 1024)}MB) at ${cacheDir.absolutePath}")
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed to init SimpleCache; streaming without disk cache: $e")
                null
            }
        }

        private val archiveAwareCacheKeyFactory = CacheKeyFactory { dataSpec ->
            canonicalCacheKey(dataSpec.uri)
        }

        internal fun canonicalCacheKey(uri: Uri): String {
            val host = uri.host?.lowercase() ?: return uri.toString()
            val path = uri.encodedPath ?: return uri.toString()
            if ((host == "archive.org" || host == "www.archive.org") &&
                (path.startsWith("/download/") || path.startsWith("/stream/"))
            ) {
                val after = if (path.startsWith("/download/")) {
                    path.substring("/download/".length)
                } else {
                    path.substring("/stream/".length)
                }
                if (after.contains("/")) return "archive:$after"
            }
            if (host.endsWith(".archive.org") && path.contains("/items/")) {
                val after = path.substringAfter("/items/", "")
                if (after.contains("/")) return "archive:$after"
            }
            return uri.toString()
        }
    }

    private class PauseAwareSlidingLoadControl(
        private val delegate: DefaultLoadControl
    ) : LoadControl {

        @Volatile
        var isPausedByUser: Boolean = false

        override fun onPrepared(playerId: PlayerId) {
            delegate.onPrepared(playerId)
        }

        override fun onTracksSelected(
            parameters: LoadControl.Parameters,
            trackGroups: TrackGroupArray,
            trackSelections: Array<out ExoTrackSelection?>
        ) {
            delegate.onTracksSelected(
                parameters,
                trackGroups,
                @Suppress("UNCHECKED_CAST")
                (trackSelections as Array<ExoTrackSelection?>)
            )
        }

        override fun onStopped(playerId: PlayerId) {
            delegate.onStopped(playerId)
        }

        override fun onReleased(playerId: PlayerId) {
            delegate.onReleased(playerId)
        }

        override fun getAllocator(playerId: PlayerId): Allocator =
            delegate.getAllocator(playerId)

        override fun getBackBufferDurationUs(playerId: PlayerId): Long =
            delegate.getBackBufferDurationUs(playerId)

        override fun retainBackBufferFromKeyframe(playerId: PlayerId): Boolean =
            delegate.retainBackBufferFromKeyframe(playerId)

        override fun shouldContinueLoading(parameters: LoadControl.Parameters): Boolean {
            if (isPausedByUser && parameters.bufferedDurationUs >= PAUSE_BUFFER_CAP_US) {
                return false
            }
            return delegate.shouldContinueLoading(parameters)
        }

        override fun shouldContinuePreloading(
            playerId: PlayerId,
            timeline: Timeline,
            mediaPeriodId: MediaSource.MediaPeriodId,
            bufferedDurationUs: Long
        ): Boolean = delegate.shouldContinuePreloading(
            playerId,
            timeline,
            mediaPeriodId,
            bufferedDurationUs
        )

        override fun shouldStartPlayback(parameters: LoadControl.Parameters): Boolean =
            delegate.shouldStartPlayback(parameters)
    }

    private class PlayerTransferState(
        val originalSource: String,
        @Volatile var resolvedUrl: String? = null,
        @Volatile var bytesTransferred: Long = 0L,
        @Volatile var lastTransferAtMs: Long = android.os.SystemClock.elapsedRealtime(),
        @Volatile var lastInitProgressEmitMs: Long = 0L
    )

    private data class PlayerInstance(
        val playerId: Int,
        val player: ExoPlayer,
        val loadControl: PauseAwareSlidingLoadControl,
        val textureEntry: TextureRegistry.SurfaceTextureEntry,
        val surface: Surface,
        val transferState: PlayerTransferState,
        val originalSource: String = "",
        val createdAtMs: Long = android.os.SystemClock.elapsedRealtime(),
        var listener: Player.Listener? = null,
        @Volatile var resolvedUrl: String? = null,
        @Volatile var videoEnabled: Boolean = true,
        @Volatile var isInitialized: Boolean = false,
        @Volatile var hasError: Boolean = false,
        @Volatile var errorMessage: String? = null,
        @Volatile var videoWidth: Int = 0,
        @Volatile var videoHeight: Int = 0,
        @Volatile var rotationDegrees: Int = 0,
        @Volatile var completed: Boolean = false,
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
                    (inst.player.isPlaying ||
                        inst.player.playbackState == Player.STATE_BUFFERING ||
                        (!inst.isInitialized && !inst.hasError) ||
                        (!inst.loadControl.isPausedByUser && inst.player.playWhenReady))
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
                            inst.completed = false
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
                        inst.completed = false
                        inst.player.seekTo(positionMs)
                        emitState(inst, "seek")
                        updateProgressTicker()
                    }
                    result.success(null)
                }
                "setVolume" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val volume = (call.argument<Number>("volume") ?: 1.0).toFloat().coerceIn(0f, 1f)
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.volume = volume
                        emitState(inst, "volume")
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
                        emitState(inst, "looping")
                    }
                    result.success(null)
                }
                "setPlaybackSpeed" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val speed = (call.argument<Number>("speed") ?: 1.0).toFloat().coerceIn(0.25f, 4.0f)
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.player.setPlaybackSpeed(speed)
                        emitState(inst, "speed")
                    }
                    result.success(null)
                }
                "setVideoEnabled" -> {
                    val playerId = (call.argument<Number>("playerId"))?.toInt()
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val inst = if (playerId != null) players[playerId] else null
                    if (inst != null && !inst.disposed) {
                        inst.videoEnabled = enabled
                        inst.player.trackSelectionParameters = inst.player.trackSelectionParameters
                            .buildUpon()
                            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, !enabled)
                            .build()
                        Log.i(TAG, "setVideoEnabled playerId=$playerId enabled=$enabled")
                        emitState(inst, "videoEnabled")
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
        val videoEnabled = call.argument<Boolean>("videoEnabled") ?: true
        val initialPositionMs = (call.argument<Number>("initialPositionMs") ?: 0L).toLong().coerceAtLeast(0L)
        val rawHeaders = call.argument<Map<*, *>>("headers")

        if (source.isEmpty()) {
            result.error("INVALID_SOURCE", "Empty video source", null)
            return
        }

        // Remove any previously disposed stale entries defensively.
        val staleIds = players.entries.filter { it.value.disposed }.map { it.key }
        for (staleId in staleIds) {
            players.remove(staleId)
        }

        val playerId = nextPlayerId.getAndIncrement()
        val transferState = PlayerTransferState(originalSource = source)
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
                val transferListener = object : TransferListener {
                    override fun onTransferInitializing(
                        dataSource: DataSource,
                        dataSpec: DataSpec,
                        isNetworkTransfer: Boolean
                    ) {
                        // Connection started; final URI becomes known in onTransferStart.
                    }

                    override fun onTransferStart(
                        dataSource: DataSource,
                        dataSpec: DataSpec,
                        isNetworkTransfer: Boolean
                    ) {
                        if (!isNetworkTransfer) return
                        val now = android.os.SystemClock.elapsedRealtime()
                        transferState.lastTransferAtMs = now
                        if (transferState.resolvedUrl != null) return
                        val finalUri = dataSource.uri?.toString() ?: dataSpec.uri.toString()
                        if (finalUri.isNotBlank() &&
                            finalUri != transferState.originalSource &&
                            (finalUri.startsWith("https://") || finalUri.startsWith("http://"))
                        ) {
                            transferState.resolvedUrl = finalUri
                            Log.i(TAG, "redirect playerId=$playerId -> $finalUri")
                            mainHandler.post {
                                val inst = players[playerId]
                                if (inst != null && !inst.disposed) {
                                    inst.resolvedUrl = finalUri
                                    emitState(inst, "redirect")
                                }
                            }
                        }
                    }

                    override fun onBytesTransferred(
                        dataSource: DataSource,
                        dataSpec: DataSpec,
                        isNetworkTransfer: Boolean,
                        bytesTransferred: Int
                    ) {
                        if (!isNetworkTransfer || bytesTransferred <= 0) return
                        val now = android.os.SystemClock.elapsedRealtime()
                        transferState.bytesTransferred += bytesTransferred.toLong()
                        transferState.lastTransferAtMs = now
                        if (now - transferState.lastInitProgressEmitMs >= 500L) {
                            transferState.lastInitProgressEmitMs = now
                            mainHandler.post {
                                val inst = players[playerId]
                                if (inst != null && !inst.disposed && !inst.isInitialized) {
                                    emitState(inst, "initProgress")
                                }
                            }
                        }
                    }

                    override fun onTransferEnd(
                        dataSource: DataSource,
                        dataSpec: DataSpec,
                        isNetworkTransfer: Boolean
                    ) {
                        // No-op: progressive streams capture redirect immediately in onTransferStart.
                    }
                }
                val httpFactory = DefaultHttpDataSource.Factory()
                    .setAllowCrossProtocolRedirects(true)
                    .setConnectTimeoutMs(HTTP_CONNECT_TIMEOUT_MS)
                    .setReadTimeoutMs(HTTP_READ_TIMEOUT_MS)
                    .setTransferListener(transferListener)
                val ua = headers["User-Agent"] ?: headers["user-agent"]
                if (!ua.isNullOrBlank()) {
                    httpFactory.setUserAgent(ua)
                }
                if (headers.isNotEmpty()) {
                    httpFactory.setDefaultRequestProperties(headers)
                }
                val diskCache = getOrCreateDiskCache(context)
                if (diskCache != null) {
                    val cacheFactory = CacheDataSource.Factory()
                        .setCache(diskCache)
                        .setUpstreamDataSourceFactory(httpFactory)
                        .setCacheKeyFactory(archiveAwareCacheKeyFactory)
                        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                    DefaultMediaSourceFactory(cacheFactory)
                } else {
                    DefaultMediaSourceFactory(httpFactory)
                }
            } else {
                DefaultMediaSourceFactory(DefaultDataSource.Factory(context))
            }

            val defaultLoadControl = DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    6_000,   // minBufferMs
                    15_000,  // maxBufferMs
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
                surface = surface,
                transferState = transferState,
                originalSource = source,
                videoEnabled = videoEnabled
            )

            val listener = object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) {
                    if (instance.disposed) return
                    when (playbackState) {
                        Player.STATE_READY -> {
                            val wasInit = instance.isInitialized
                            instance.isInitialized = true
                            instance.hasError = false
                            instance.completed = false
                            // Cap buffer to 10s if player becomes ready while paused.
                            if (!exoPlayer.playWhenReady) {
                                instance.loadControl.isPausedByUser = true
                            }
                            val vSize = exoPlayer.videoSize
                            if (vSize.width > 0 && vSize.height > 0) {
                                instance.videoWidth = vSize.width
                                instance.videoHeight = vSize.height
                                instance.rotationDegrees = vSize.unappliedRotationDegrees
                            }
                            if (!wasInit) {
                                val elapsedMs = android.os.SystemClock.elapsedRealtime() - instance.createdAtMs
                                Log.i(TAG, "ready playerId=${instance.playerId} t=${elapsedMs}ms durMs=${exoPlayer.duration} bufMs=${exoPlayer.bufferedPosition} size=${instance.videoWidth}x${instance.videoHeight} rot=${instance.rotationDegrees}")
                            }
                            emitState(instance, "ready")
                        }
                        Player.STATE_BUFFERING -> {
                            emitState(instance, "buffering")
                        }
                        Player.STATE_ENDED -> {
                            instance.completed = true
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
                    if (isPlaying) {
                        instance.completed = false
                        instance.loadControl.isPausedByUser = false
                    }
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
            if (!videoEnabled) {
                exoPlayer.trackSelectionParameters = exoPlayer.trackSelectionParameters
                    .buildUpon()
                    .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, true)
                    .build()
            }
            exoPlayer.setVideoSurface(surface)
            exoPlayer.repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            exoPlayer.playWhenReady = false

            val uri = if (isNetwork) Uri.parse(source) else Uri.fromFile(File(source))
            val mediaItem = MediaItem.fromUri(uri)
            if (initialPositionMs > 0L) {
                exoPlayer.setMediaItem(mediaItem, initialPositionMs)
            } else {
                exoPlayer.setMediaItem(mediaItem)
            }
            exoPlayer.prepare()

            Log.i(TAG, "create playerId=$playerId isNetwork=$isNetwork videoEnabled=$videoEnabled initPosMs=$initialPositionMs textureId=${textureEntry.id()}")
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
        val bufferedPositionMs = player.bufferedPosition.coerceAtLeast(0L)
        val isLooping = player.repeatMode == Player.REPEAT_MODE_ONE

        val payload = hashMapOf<String, Any?>(
            "playerId" to inst.playerId,
            "eventType" to eventType,
            "isInitialized" to inst.isInitialized,
            "isPlaying" to player.isPlaying,
            "isBuffering" to (player.playbackState == Player.STATE_BUFFERING),
            "positionMs" to positionMs,
            "bufferedPositionMs" to bufferedPositionMs,
            "bufferedEndMs" to bufferedPositionMs,
            "durationMs" to durationMs,
            "videoWidth" to inst.videoWidth,
            "videoHeight" to inst.videoHeight,
            "rotationDegrees" to inst.rotationDegrees,
            "speed" to player.playbackParameters.speed.toDouble(),
            "volume" to player.volume.toDouble(),
            "isLooping" to isLooping,
            "completed" to (inst.completed || player.playbackState == Player.STATE_ENDED),
            "hasError" to inst.hasError,
            "errorMessage" to inst.errorMessage,
            "resolvedUrl" to (inst.resolvedUrl ?: inst.transferState.resolvedUrl),
            "bytesReceived" to inst.transferState.bytesTransferred,
            "lastByteAgeMs" to (android.os.SystemClock.elapsedRealtime() - inst.transferState.lastTransferAtMs).coerceAtLeast(0L),
            "videoEnabled" to inst.videoEnabled
        )
        try {
            sink.success(payload)
        } catch (e: Exception) {
            Log.w(TAG, "Failed emitting video event: $e")
        }
    }

    private fun updateProgressTicker() {
        val hasActive = players.values.any {
            !it.disposed && (it.player.isPlaying ||
                it.player.playbackState == Player.STATE_BUFFERING ||
                (!it.isInitialized && !it.hasError) ||
                (!it.loadControl.isPausedByUser && it.player.playWhenReady))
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
            inst.loadControl.isPausedByUser = true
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
