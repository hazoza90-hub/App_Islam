package com.example.appislam

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheKeyFactory
import androidx.media3.datasource.cache.ContentMetadata
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * Tiny loopback HTTP Range proxy (127.0.0.1) so `just_audio` audio-only
 * recitations share the exact same 128 MB LRU Media3 SimpleCache and
 * archive.org 302 redirect cache as NativeExoVideoPlugin, while keeping
 * `audio_service` lock-screen controls and background playback intact.
 */
@OptIn(UnstableApi::class)
object NativeAudioCacheProxy {
    private const val TAG = "AudioCacheProxy"
    private const val CHANNEL = "com.example.appislam/native_audio_cache_proxy"
    private const val HTTP_CONNECT_TIMEOUT_MS = 20_000
    private const val HTTP_READ_TIMEOUT_MS = 20_000
    private const val BUFFER_BYTES = 16 * 1024

    private val started = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool { r ->
        Thread(r, "AudioCacheProxyWorker").apply { isDaemon = true }
    }

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var port: Int = -1

    @Volatile
    private var methodChannel: MethodChannel? = null

    fun attach(context: Context, flutterEngine: FlutterEngine) {
        appContext = context.applicationContext
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPort" -> {
                    val p = ensureStarted()
                    if (p > 0) {
                        result.success(p)
                    } else {
                        result.error("START_FAILED", "Audio cache proxy unavailable", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Pre-warm socket asynchronously so the first MP3 tap has zero delay.
        executor.execute { ensureStarted() }
    }

    fun detach() {
        // Keep the ServerSocket alive across Activity recreations so background
        // audio_service playback and lock-screen seeks never hit a closed socket.
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
    }

    @Synchronized
    private fun ensureStarted(): Int {
        if (port > 0 && serverSocket?.isClosed == false) {
            return port
        }
        if (started.get() && port > 0) return port
        return try {
            val loopback = InetAddress.getByName("127.0.0.1")
            val socket = ServerSocket(0, 24, loopback)
            serverSocket = socket
            port = socket.localPort
            started.set(true)
            Log.i(TAG, "Started loopback proxy on 127.0.0.1:$port")
            Thread({ acceptLoop(socket) }, "AudioCacheProxyAccept").apply {
                isDaemon = true
                start()
            }
            port
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start loopback proxy: $e")
            -1
        }
    }

    private fun acceptLoop(server: ServerSocket) {
        while (!server.isClosed) {
            try {
                val client = server.accept()
                executor.execute { handleClient(client) }
            } catch (e: Exception) {
                if (!server.isClosed) {
                    Log.w(TAG, "Accept error: $e")
                }
                break
            }
        }
    }

    private fun isSafeRemoteHttpUrl(url: String): Boolean {
        val uri = Uri.parse(url)
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase() ?: return false
        if (host.isEmpty() || host == "127.0.0.1" || host == "localhost" || host == "::1") {
            return false
        }
        return true
    }

    private fun parseQueryParam(query: String, name: String): String? {
        if (query.isEmpty()) return null
        for (pair in query.split('&')) {
            val idx = pair.indexOf('=')
            if (idx <= 0) continue
            val k = pair.substring(0, idx)
            if (k == name) {
                return try {
                    URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
                } catch (_: Exception) {
                    null
                }
            }
        }
        return null
    }

    private fun parseRangeHeader(rawRange: String?): Pair<Long, Long?>? {
        if (rawRange.isNullOrBlank()) return null
        val trimmed = rawRange.trim()
        if (!trimmed.startsWith("bytes=", ignoreCase = true)) return null
        val spec = trimmed.substring(6).substringBefore(',').trim()
        val dashIdx = spec.indexOf('-')
        if (dashIdx < 0) return null
        val startStr = spec.substring(0, dashIdx).trim()
        val endStr = spec.substring(dashIdx + 1).trim()
        val start = startStr.toLongOrNull() ?: return null
        if (start < 0L) return null
        val end = if (endStr.isEmpty()) null else endStr.toLongOrNull()
        if (end != null && end < start) return null
        return start to end
    }

    private fun inferContentType(url: String): String {
        val path = (Uri.parse(url).path ?: "").lowercase()
        return when {
            path.endsWith(".mp3") -> "audio/mpeg"
            path.endsWith(".m4a") || path.endsWith(".mp4") -> "audio/mp4"
            path.endsWith(".aac") -> "audio/aac"
            path.endsWith(".ogg") || path.endsWith(".opus") -> "audio/ogg"
            path.endsWith(".wav") -> "audio/wav"
            path.endsWith(".flac") -> "audio/flac"
            else -> "application/octet-stream"
        }
    }

    private fun notifyRedirect(origUrl: String, resolvedUrl: String) {
        if (origUrl.isBlank() || resolvedUrl.isBlank() || origUrl == resolvedUrl) return
        Log.i(TAG, "redirect -> $resolvedUrl")
        mainHandler.post {
            try {
                methodChannel?.invokeMethod(
                    "onRedirectResolved",
                    mapOf(
                        "originalUrl" to origUrl,
                        "resolvedUrl" to resolvedUrl
                    )
                )
            } catch (_: Exception) {}
        }
    }

    private fun handleClient(client: Socket) {
        val startMs = SystemClock.elapsedRealtime()
        var dataSource: CacheDataSource? = null
        var opened = false
        val cachedBytes = AtomicLong(0L)
        val networkBytes = AtomicLong(0L)
        var logKey = ""
        var rangeStartForLog = 0L

        try {
            client.soTimeout = 30_000
            client.tcpNoDelay = true
            val reader = BufferedReader(InputStreamReader(client.getInputStream(), Charsets.ISO_8859_1))
            val requestLine = reader.readLine() ?: return
            val parts = requestLine.split(' ')
            if (parts.size < 2) return
            val method = parts[0].uppercase()
            val rawTarget = parts[1]
            if (method != "GET" && method != "HEAD") {
                sendSimpleResponse(client, "405 Method Not Allowed")
                return
            }

            var rangeHeader: String? = null
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val headerName = line.substring(0, colon).trim()
                    if (headerName.equals("Range", ignoreCase = true)) {
                        rangeHeader = line.substring(colon + 1).trim()
                    }
                }
            }

            val qIdx = rawTarget.indexOf('?')
            val pathOnly = if (qIdx >= 0) rawTarget.substring(0, qIdx) else rawTarget
            val queryOnly = if (qIdx >= 0) rawTarget.substring(qIdx + 1) else ""
            if (pathOnly != "/stream") {
                sendSimpleResponse(client, "404 Not Found")
                return
            }

            val targetUrl = parseQueryParam(queryOnly, "url")?.trim() ?: ""
            val origUrl = parseQueryParam(queryOnly, "orig")?.trim().takeUnless { it.isNullOrEmpty() } ?: targetUrl
            if (!isSafeRemoteHttpUrl(targetUrl)) {
                sendSimpleResponse(client, "400 Bad Request")
                return
            }

            val ctx = appContext
            val diskCache = if (ctx != null) NativeExoVideoPlugin.getOrCreateDiskCache(ctx) else null
            if (diskCache == null) {
                sendSimpleResponse(client, "503 Service Unavailable")
                return
            }

            val cacheKey = NativeExoVideoPlugin.canonicalCacheKey(Uri.parse(origUrl))
            logKey = cacheKey.takeLast(48)
            val parsedRange = parseRangeHeader(rangeHeader)
            val startPos = parsedRange?.first ?: 0L
            val endPos = parsedRange?.second
            rangeStartForLog = startPos
            val requestedLength = if (endPos != null) (endPos - startPos + 1L) else C.LENGTH_UNSET.toLong()

            val redirectReported = AtomicBoolean(false)
            val activeRequestUrl = AtomicReference(targetUrl)
            val transferListener = object : TransferListener {
                override fun onTransferInitializing(ds: DataSource, spec: DataSpec, isNetwork: Boolean) {}

                override fun onTransferStart(ds: DataSource, spec: DataSpec, isNetwork: Boolean) {
                    if (!isNetwork || redirectReported.get()) return
                    val finalUri = ds.uri?.toString() ?: spec.uri.toString()
                    if (finalUri.isNotBlank() && finalUri != activeRequestUrl.get() && isSafeRemoteHttpUrl(finalUri)) {
                        if (redirectReported.compareAndSet(false, true)) {
                            notifyRedirect(origUrl, finalUri)
                        }
                    }
                }

                override fun onBytesTransferred(ds: DataSource, spec: DataSpec, isNetwork: Boolean, bytes: Int) {
                    if (isNetwork && bytes > 0) {
                        networkBytes.addAndGet(bytes.toLong())
                    }
                }

                override fun onTransferEnd(ds: DataSource, spec: DataSpec, isNetwork: Boolean) {}
            }

            val httpFactory = DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(HTTP_CONNECT_TIMEOUT_MS)
                .setReadTimeoutMs(HTTP_READ_TIMEOUT_MS)
                .setTransferListener(transferListener)

            val eventListener = object : CacheDataSource.EventListener {
                override fun onCachedBytesRead(cacheSizeBytes: Long, cachedBytesRead: Long) {
                    if (cachedBytesRead > 0L) {
                        cachedBytes.addAndGet(cachedBytesRead)
                    }
                }

                override fun onCacheIgnored(reason: Int) {}
            }

            val keyFactory = CacheKeyFactory { cacheKey }
            dataSource = CacheDataSource.Factory()
                .setCache(diskCache)
                .setUpstreamDataSourceFactory(httpFactory)
                .setCacheKeyFactory(keyFactory)
                .setEventListener(eventListener)
                .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                .createDataSource()

            val contentType = inferContentType(origUrl)
            var totalLength = ContentMetadata.getContentLength(diskCache.getContentMetadata(cacheKey))

            // Fast-path cached HEAD without opening HTTP connection.
            if (method == "HEAD" && totalLength > 0L) {
                val out = client.getOutputStream()
                val headers = buildString {
                    append("HTTP/1.1 200 OK\r\n")
                    append("Content-Type: $contentType\r\n")
                    append("Accept-Ranges: bytes\r\n")
                    append("Content-Length: $totalLength\r\n")
                    append("Connection: close\r\n\r\n")
                }
                out.write(headers.toByteArray(Charsets.ISO_8859_1))
                out.flush()
                return
            }

            var dataSpec = DataSpec.Builder()
                .setUri(Uri.parse(targetUrl))
                .setKey(cacheKey)
                .setPosition(startPos)
                .setLength(requestedLength)
                .build()

            val resolvedLength = try {
                dataSource.open(dataSpec)
            } catch (e: java.io.IOException) {
                if (targetUrl != origUrl && isSafeRemoteHttpUrl(origUrl)) {
                    Log.w(TAG, "Cached/prefix URL failed ($targetUrl), falling back to origUrl")
                    try { dataSource.close() } catch (_: Exception) {}
                    activeRequestUrl.set(origUrl)
                    dataSpec = DataSpec.Builder()
                        .setUri(Uri.parse(origUrl))
                        .setKey(cacheKey)
                        .setPosition(startPos)
                        .setLength(requestedLength)
                        .build()
                    dataSource.open(dataSpec)
                } else {
                    throw e
                }
            }
            opened = true

            if (totalLength <= 0L) {
                totalLength = ContentMetadata.getContentLength(diskCache.getContentMetadata(cacheKey))
            }
            if (totalLength <= 0L && startPos == 0L && resolvedLength != C.LENGTH_UNSET.toLong() && resolvedLength > 0L) {
                totalLength = resolvedLength
            }

            val out = client.getOutputStream()
            val headerBytes = if (parsedRange != null) {
                if (totalLength > 0L) {
                    val actualEnd = if (endPos != null) endPos.coerceAtMost(totalLength - 1L) else (totalLength - 1L)
                    if (startPos > actualEnd) {
                        val err = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */$totalLength\r\nConnection: close\r\n\r\n"
                        out.write(err.toByteArray(Charsets.ISO_8859_1))
                        out.flush()
                        return
                    }
                    val respLen = actualEnd - startPos + 1L
                    buildString {
                        append("HTTP/1.1 206 Partial Content\r\n")
                        append("Content-Type: $contentType\r\n")
                        append("Accept-Ranges: bytes\r\n")
                        append("Content-Range: bytes $startPos-$actualEnd/$totalLength\r\n")
                        append("Content-Length: $respLen\r\n")
                        append("Connection: close\r\n\r\n")
                    }
                } else if (resolvedLength != C.LENGTH_UNSET.toLong() && resolvedLength > 0L) {
                    buildString {
                        append("HTTP/1.1 206 Partial Content\r\n")
                        append("Content-Type: $contentType\r\n")
                        append("Accept-Ranges: bytes\r\n")
                        append("Content-Range: bytes $startPos-${startPos + resolvedLength - 1L}/*\r\n")
                        append("Content-Length: $resolvedLength\r\n")
                        append("Connection: close\r\n\r\n")
                    }
                } else {
                    buildString {
                        append("HTTP/1.1 200 OK\r\n")
                        append("Content-Type: $contentType\r\n")
                        append("Connection: close\r\n\r\n")
                    }
                }
            } else {
                buildString {
                    append("HTTP/1.1 200 OK\r\n")
                    append("Content-Type: $contentType\r\n")
                    append("Accept-Ranges: bytes\r\n")
                    if (totalLength > 0L) {
                        append("Content-Length: $totalLength\r\n")
                    }
                    append("Connection: close\r\n\r\n")
                }
            }

            out.write(headerBytes.toByteArray(Charsets.ISO_8859_1))
            out.flush()
            if (method == "HEAD") return

            val buffer = ByteArray(BUFFER_BYTES)
            var remaining = if (resolvedLength != C.LENGTH_UNSET.toLong() && resolvedLength >= 0L) resolvedLength else Long.MAX_VALUE
            while (remaining > 0L) {
                val toRead = if (remaining < buffer.size.toLong()) remaining.toInt() else buffer.size
                val read = dataSource.read(buffer, 0, toRead)
                if (read == C.RESULT_END_OF_INPUT || read <= 0) break
                out.write(buffer, 0, read)
                if (remaining != Long.MAX_VALUE) {
                    remaining -= read.toLong()
                }
            }
            out.flush()
        } catch (e: java.io.IOException) {
            // Normal on seek/stop when ExoPlayer drops the loopback socket.
            if (!opened) {
                Log.w(TAG, "Upstream error key=$logKey: ${e.message}")
                try {
                    sendSimpleResponse(client, "502 Bad Gateway")
                } catch (_: Exception) {}
            }
        } catch (e: Exception) {
            Log.w(TAG, "Proxy error key=$logKey: $e")
            if (!opened) {
                try {
                    sendSimpleResponse(client, "502 Bad Gateway")
                } catch (_: Exception) {}
            }
        } finally {
            try {
                dataSource?.close()
            } catch (_: Exception) {}
            try {
                client.close()
            } catch (_: Exception) {}
            if (logKey.isNotEmpty() && (cachedBytes.get() > 0L || networkBytes.get() > 0L)) {
                val elapsed = SystemClock.elapsedRealtime() - startMs
                Log.i(TAG, "done key=$logKey start=$rangeStartForLog t=${elapsed}ms cached=${cachedBytes.get()}B net=${networkBytes.get()}B")
            }
        }
    }

    private fun sendSimpleResponse(client: Socket, status: String) {
        val out = client.getOutputStream()
        out.write("HTTP/1.1 $status\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.ISO_8859_1))
        out.flush()
    }
}
