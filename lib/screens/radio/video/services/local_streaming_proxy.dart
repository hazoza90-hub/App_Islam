// lib/screens/radio/video/services/local_streaming_proxy.dart

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// بروكسي محلي على 127.0.0.1 لتقطيع بث الفيديوهات المباشرة (مثل archive.org).
/// يمنع ExoPlayer من سحب 20–30 MB دفعة واحدة عند البداية، ويُرجع 206 Partial Content
/// بقطع صغيرة محكومة (512 KB لأول قطعة و 1024 KB للقطع التالية) مع كاش LRU خفيف 12 MB
/// وحلّ تحويلة 302 مرة واحدة لتسريع البداية والبحث (seek).
class LocalRangeStreamingProxy {
  static final LocalRangeStreamingProxy _instance =
      LocalRangeStreamingProxy._internal();
  factory LocalRangeStreamingProxy() => _instance;
  LocalRangeStreamingProxy._internal();

  static const int firstChunkBytes = 512 * 1024;
  static const int subsequentChunkBytes = 1024 * 1024;
  static const int maxCacheBytes = 12 * 1024 * 1024;
  static const int _maxRedirects = 6;

  static const Map<String, String> _defaultUpstreamHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    'Accept': '*/*',
    'Accept-Encoding': 'identity',
    'Connection': 'keep-alive',
  };

  HttpServer? _server;
  Future<void>? _startFuture;
  int _nextTokenId = 0;

  HttpClient _httpClient = _createHttpClient();
  final Map<String, _ProxyStreamEntry> _entriesByToken = {};
  final Map<String, String> _tokenByRemoteUrl = {};
  final _ChunkLruCache _chunkCache = _ChunkLruCache(maxBytes: maxCacheBytes);

  static HttpClient _createHttpClient() {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30);
    return client;
  }

  @visibleForTesting
  int? get port => _server?.port;

  @visibleForTesting
  int get cachedBytes => _chunkCache.totalBytes;

  Future<void> _ensureServerStarted() {
    if (_server != null) return Future.value();
    return _startFuture ??= _startServer().catchError((Object e, StackTrace st) {
      _startFuture = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<void> _startServer() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(
      (HttpRequest req) {
        unawaited(_handleRequest(req));
      },
      onError: (Object e) {
        debugPrint('⚠️ LocalRangeStreamingProxy server error: $e');
      },
    );
  }

  /// يعيد رابط بروكسي محلي `http://127.0.0.1:<port>/stream?id=<token>` للرابط الشبكي.
  Future<Uri> getProxyUri(
    String remoteUrl, {
    Map<String, String>? headers,
  }) async {
    await _ensureServerStarted();

    final existingToken = _tokenByRemoteUrl[remoteUrl];
    if (existingToken != null && _entriesByToken.containsKey(existingToken)) {
      final entry = _entriesByToken[existingToken]!;
      entry.cancelled = false;
      return Uri.parse(
        'http://127.0.0.1:${_server!.port}/stream?id=$existingToken',
      );
    }

    final token = 's_${++_nextTokenId}';
    final entry = _ProxyStreamEntry(
      token: token,
      remoteUrl: remoteUrl,
      headers: {..._defaultUpstreamHeaders, if (headers != null) ...headers},
    );
    _entriesByToken[token] = entry;
    _tokenByRemoteUrl[remoteUrl] = token;

    return Uri.parse('http://127.0.0.1:${_server!.port}/stream?id=$token');
  }

  /// يوقف فوراً أي اتصال HTTP جاري لهذا الرابط دون انتظار انتهاء القطعة.
  Future<void> cancelStream(String remoteUrl) async {
    final token = _tokenByRemoteUrl[remoteUrl];
    if (token == null) return;
    final entry = _entriesByToken[token];
    if (entry == null) return;

    entry.cancelled = true;
    entry.generation++;
    final pending = entry.activeRequests.toList(growable: false);
    entry.activeRequests.clear();
    for (final req in pending) {
      try {
        req.abort();
      } catch (_) {}
    }
  }

  Future<void> cancelAll() async {
    final urls = _tokenByRemoteUrl.keys.toList(growable: false);
    for (final url in urls) {
      await cancelStream(url);
    }
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    await cancelAll();
    _entriesByToken.clear();
    _tokenByRemoteUrl.clear();
    _chunkCache.clear();
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _startFuture = null;
    _nextTokenId = 0;
    try {
      _httpClient.close(force: true);
    } catch (_) {}
    _httpClient = _createHttpClient();
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      if (req.uri.path != '/stream') {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      final token = req.uri.queryParameters['id'];
      final entry = token != null ? _entriesByToken[token] : null;
      if (entry == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      if (req.method != 'GET' && req.method != 'HEAD') {
        req.response.statusCode = HttpStatus.methodNotAllowed;
        await req.response.close();
        return;
      }

      if (entry.cancelled) {
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        return;
      }

      final gen = entry.generation;

      await _ensureMetadata(entry);
      if (entry.cancelled || gen != entry.generation) {
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        return;
      }

      final totalLength = entry.totalLength;
      if (!entry.supportsRange || totalLength == null || totalLength <= 0) {
        final fallbackTarget =
            (entry.resolvedUri ?? Uri.parse(entry.remoteUrl)).toString();
        req.response.statusCode = HttpStatus.movedTemporarily;
        req.response.headers.set(HttpHeaders.locationHeader, fallbackTarget);
        await req.response.close();
        return;
      }

      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      final hasRangeHeader =
          rangeHeader != null && rangeHeader.trim().isNotEmpty;

      if (req.method == 'HEAD' && !hasRangeHeader) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.headers.contentLength = totalLength;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          entry.contentType,
        );
        await req.response.close();
        return;
      }

      final parsed = _parseRangeHeader(rangeHeader, totalLength);
      if (parsed == null) {
        req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalLength',
        );
        await req.response.close();
        return;
      }

      final start = parsed.start;
      final requestedEnd =
          (parsed.end != null && parsed.end! >= start)
              ? min(totalLength - 1, parsed.end!)
              : (totalLength - 1);
      final responseLength = requestedEnd - start + 1;

      if (req.method == 'HEAD') {
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$requestedEnd/$totalLength',
        );
        req.response.headers.contentLength = responseLength;
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          entry.contentType,
        );
        await req.response.close();
        return;
      }

      if (hasRangeHeader) {
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$requestedEnd/$totalLength',
        );
      } else {
        req.response.statusCode = HttpStatus.ok;
      }
      req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      req.response.headers.contentLength = responseLength;
      req.response.headers.set(
        HttpHeaders.contentTypeHeader,
        entry.contentType,
      );
      req.response.bufferOutput = false;

      var clientClosed = false;
      unawaited(
        req.response.done.then(
          (_) => clientClosed = true,
          onError: (_) => clientClosed = true,
        ),
      );

      const int writeSliceBytes = 64 * 1024;
      int cursor = start;
      while (cursor <= requestedEnd &&
          !clientClosed &&
          !entry.cancelled &&
          gen == entry.generation) {
        final chunkSize = cursor == 0 ? firstChunkBytes : subsequentChunkBytes;
        final chunkEnd = min(requestedEnd, cursor + chunkSize - 1);
        final expectedLen = chunkEnd - cursor + 1;
        final isBoundaryChunk =
            cursor == 0 || chunkEnd >= totalLength - subsequentChunkBytes;

        Uint8List? bytes = _chunkCache.get(entry.remoteUrl, cursor, chunkEnd);
        if (bytes == null) {
          bytes = await _fetchUpstreamRange(
            entry,
            start: cursor,
            end: chunkEnd,
            generation: gen,
          );
          if (bytes == null ||
              bytes.isEmpty ||
              clientClosed ||
              entry.cancelled ||
              gen != entry.generation) {
            break;
          }
          _chunkCache.put(
            entry.remoteUrl,
            cursor,
            cursor + bytes.length - 1,
            bytes,
            pinned: isBoundaryChunk,
          );
        }

        int offset = 0;
        while (offset < bytes.length &&
            !clientClosed &&
            !entry.cancelled &&
            gen == entry.generation) {
          final sliceEnd = min(bytes.length, offset + writeSliceBytes);
          req.response.add(Uint8List.sublistView(bytes, offset, sliceEnd));
          await req.response.flush();
          offset = sliceEnd;
        }

        cursor += bytes.length;
        if (bytes.length < expectedLen) {
          break;
        }
      }

      if (!clientClosed) {
        if (cursor > requestedEnd) {
          try {
            await req.response.close();
          } catch (_) {}
        } else {
          try {
            final sock = await req.response.detachSocket(writeHeaders: false);
            sock.destroy();
          } catch (_) {
            try {
              await req.response.close();
            } catch (_) {}
          }
        }
      }
    } catch (e) {
      // قد يُغلق المشغل الاتصال مبكراً أثناء التمرير أو الـ seek — نتجاهله بهدوء
      try {
        await req.response.close();
      } catch (_) {}
      if (e is! SocketException && e is! HttpException) {
        debugPrint('⚠️ LocalRangeStreamingProxy request error: $e');
      }
    }
  }

  Future<void> _ensureMetadata(_ProxyStreamEntry entry) {
    if (entry.metadataResolved) return Future.value();
    return entry.metadataFuture ??= _resolveMetadata(entry).whenComplete(() {
      entry.metadataFuture = null;
    });
  }

  Future<void> _resolveMetadata(_ProxyStreamEntry entry) async {
    Uri currentUri = Uri.parse(entry.remoteUrl);
    for (int hop = 0; hop <= _maxRedirects; hop++) {
      if (entry.cancelled) return;
      HttpClientRequest? upstreamReq;
      try {
        upstreamReq = await _httpClient.openUrl('GET', currentUri);
        upstreamReq.followRedirects = false;
        entry.headers.forEach((k, v) {
          upstreamReq!.headers.set(k, v);
        });
        upstreamReq.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=0-${firstChunkBytes - 1}',
        );
        entry.activeRequests.add(upstreamReq);

        final response = await upstreamReq.close().timeout(
          const Duration(seconds: 20),
        );

        if (_isRedirect(response.statusCode)) {
          await response.drain<void>().catchError((_) {});
          final loc = response.headers.value(HttpHeaders.locationHeader);
          if (loc == null || loc.isEmpty) break;
          currentUri = currentUri.resolve(loc);
          continue;
        }

        final ct = response.headers.value(HttpHeaders.contentTypeHeader);
        if (ct != null && ct.isNotEmpty) {
          entry.contentType = ct;
        }

        if (response.statusCode == HttpStatus.partialContent) {
          final contentRange = response.headers.value(
            HttpHeaders.contentRangeHeader,
          );
          final parsedTotal = _parseTotalFromContentRange(contentRange);
          if (parsedTotal != null && parsedTotal > 0) {
            final builder = BytesBuilder(copy: false);
            await for (final chunk in response) {
              if (entry.cancelled) {
                try {
                  upstreamReq.abort();
                } catch (_) {}
                return;
              }
              builder.add(chunk);
              if (builder.length >= firstChunkBytes) {
                break;
              }
            }
            if (entry.cancelled) return;

            final rawBytes = builder.takeBytes();
            final cachedBytes =
                rawBytes.length > firstChunkBytes
                    ? Uint8List.sublistView(rawBytes, 0, firstChunkBytes)
                    : rawBytes;

            entry.resolvedUri = currentUri;
            entry.totalLength = parsedTotal;
            entry.supportsRange = true;
            entry.metadataResolved = true;
            if (cachedBytes.isNotEmpty) {
              _chunkCache.put(
                entry.remoteUrl,
                0,
                cachedBytes.length - 1,
                cachedBytes,
                pinned: true,
              );
            }
            return;
          }
        }

        // الخادم لم يدعم 206 Range (مثل 200 OK): ندمّر السوكيت فوراً ونفعّل fallback مباشر
        try {
          final sock = await response.detachSocket();
          sock.destroy();
        } catch (_) {}
        if (entry.cancelled) return;
        entry.resolvedUri = currentUri;
        entry.supportsRange = false;
        entry.totalLength =
            response.contentLength > 0 ? response.contentLength : null;
        entry.metadataResolved = true;
        return;
      } catch (e) {
        if (entry.cancelled) return;
        debugPrint('⚠️ LocalRangeStreamingProxy metadata resolve: $e');
        entry.supportsRange = false;
        entry.metadataResolved = true;
        return;
      } finally {
        if (upstreamReq != null) {
          entry.activeRequests.remove(upstreamReq);
        }
      }
    }

    if (!entry.cancelled) {
      entry.supportsRange = false;
      entry.metadataResolved = true;
    }
  }

  Future<Uint8List?> _fetchUpstreamRange(
    _ProxyStreamEntry entry, {
    required int start,
    required int end,
    required int generation,
  }) async {
    Uri currentUri = entry.resolvedUri ?? Uri.parse(entry.remoteUrl);

    for (int hop = 0; hop <= _maxRedirects; hop++) {
      if (entry.cancelled || generation != entry.generation) return null;
      HttpClientRequest? upstreamReq;
      try {
        upstreamReq = await _httpClient.openUrl('GET', currentUri);
        upstreamReq.followRedirects = false;
        entry.headers.forEach((k, v) {
          upstreamReq!.headers.set(k, v);
        });
        upstreamReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        entry.activeRequests.add(upstreamReq);

        final response = await upstreamReq.close().timeout(
          const Duration(seconds: 25),
        );

        if (_isRedirect(response.statusCode)) {
          await response.drain<void>().catchError((_) {});
          final loc = response.headers.value(HttpHeaders.locationHeader);
          if (loc == null || loc.isEmpty) return null;
          currentUri = currentUri.resolve(loc);
          entry.resolvedUri = currentUri;
          continue;
        }

        if (response.statusCode != HttpStatus.partialContent &&
            !(start == 0 && response.statusCode == HttpStatus.ok)) {
          await response.drain<void>().catchError((_) {});
          return null;
        }

        final builder = BytesBuilder(copy: false);
        final expectedMax = end - start + 1;
        await for (final chunk in response) {
          if (entry.cancelled || generation != entry.generation) {
            return null;
          }
          builder.add(chunk);
          if (builder.length >= expectedMax) {
            break;
          }
        }
        final result = builder.takeBytes();
        if (result.length > expectedMax) {
          return Uint8List.sublistView(result, 0, expectedMax);
        }
        return result;
      } catch (e) {
        if (!entry.cancelled) {
          debugPrint('⚠️ LocalRangeStreamingProxy fetch range $start-$end: $e');
        }
        return null;
      } finally {
        if (upstreamReq != null) {
          entry.activeRequests.remove(upstreamReq);
        }
      }
    }
    return null;
  }

  static bool _isRedirect(int status) =>
      status == HttpStatus.movedPermanently ||
      status == HttpStatus.found ||
      status == HttpStatus.seeOther ||
      status == HttpStatus.temporaryRedirect ||
      status == HttpStatus.permanentRedirect;

  static int? _parseTotalFromContentRange(String? header) {
    if (header == null || header.isEmpty) return null;
    final slashIdx = header.lastIndexOf('/');
    if (slashIdx < 0 || slashIdx + 1 >= header.length) return null;
    final totalStr = header.substring(slashIdx + 1).trim();
    if (totalStr == '*') return null;
    return int.tryParse(totalStr);
  }

  static ({int start, int? end})? _parseRangeHeader(
    String? header,
    int totalLength,
  ) {
    if (header == null || header.trim().isEmpty) {
      return (start: 0, end: null);
    }
    final trimmed = header.trim().toLowerCase();
    if (!trimmed.startsWith('bytes=')) return null;
    final spec = trimmed.substring(6).split(',').first.trim();
    final dashIdx = spec.indexOf('-');
    if (dashIdx < 0) return null;

    final left = spec.substring(0, dashIdx).trim();
    final right = spec.substring(dashIdx + 1).trim();

    if (left.isEmpty) {
      final suffixLen = int.tryParse(right);
      if (suffixLen == null || suffixLen <= 0) return null;
      final start = max(0, totalLength - suffixLen);
      return (start: start, end: totalLength - 1);
    }

    final start = int.tryParse(left);
    if (start == null || start < 0 || start >= totalLength) return null;
    if (right.isEmpty) {
      return (start: start, end: null);
    }
    final end = int.tryParse(right);
    if (end == null || end < start) return null;
    return (start: start, end: min(end, totalLength - 1));
  }
}

class _ProxyStreamEntry {
  final String token;
  final String remoteUrl;
  final Map<String, String> headers;
  Uri? resolvedUri;
  int? totalLength;
  String contentType = 'video/mp4';
  bool supportsRange = true;
  bool metadataResolved = false;
  Future<void>? metadataFuture;
  bool cancelled = false;
  int generation = 0;
  final Set<HttpClientRequest> activeRequests = {};

  _ProxyStreamEntry({
    required this.token,
    required this.remoteUrl,
    required this.headers,
  });
}

class _CachedChunk {
  final String url;
  final int start;
  final int end;
  final Uint8List bytes;
  final bool pinned;

  _CachedChunk({
    required this.url,
    required this.start,
    required this.end,
    required this.bytes,
    required this.pinned,
  });
}

class _ChunkLruCache {
  final int maxBytes;
  final LinkedHashMap<String, _CachedChunk> _entries = LinkedHashMap();
  int _totalBytes = 0;

  _ChunkLruCache({required this.maxBytes});

  int get totalBytes => _totalBytes;

  String _key(String url, int start, int end) => '$url|$start-$end';

  Uint8List? get(String url, int start, int end) {
    final exactKey = _key(url, start, end);
    final exact = _entries.remove(exactKey);
    if (exact != null) {
      _entries[exactKey] = exact;
      return exact.bytes;
    }

    // فحص إذا كان هناك جزء مخزّن يغطي النطاق المطلوب
    String? coveringKey;
    _CachedChunk? covering;
    for (final entry in _entries.entries) {
      final c = entry.value;
      if (c.url == url && c.start <= start && c.end >= end) {
        coveringKey = entry.key;
        covering = c;
        break;
      }
    }
    if (covering != null && coveringKey != null) {
      _entries.remove(coveringKey);
      _entries[coveringKey] = covering;
      final offset = start - covering.start;
      final len = end - start + 1;
      return Uint8List.sublistView(covering.bytes, offset, offset + len);
    }
    return null;
  }

  void put(
    String url,
    int start,
    int end,
    Uint8List bytes, {
    bool pinned = false,
  }) {
    if (bytes.length > maxBytes) return;
    final key = _key(url, start, end);
    final old = _entries.remove(key);
    if (old != null) {
      _totalBytes -= old.bytes.length;
    }

    _entries[key] = _CachedChunk(
      url: url,
      start: start,
      end: end,
      bytes: bytes,
      pinned: pinned,
    );
    _totalBytes += bytes.length;
    _evictIfNeeded();
  }

  void _evictIfNeeded() {
    if (_totalBytes <= maxBytes) return;

    // 1. احذف القطع غير المثبتة أولاً (LRU)
    final unpinnedKeys = _entries.entries
        .where((e) => !e.value.pinned)
        .map((e) => e.key)
        .toList(growable: false);
    for (final k in unpinnedKeys) {
      if (_totalBytes <= maxBytes) return;
      final removed = _entries.remove(k);
      if (removed != null) _totalBytes -= removed.bytes.length;
    }

    // 2. إذا استمر تجاوز الحد، احذف أقدم القطع
    while (_totalBytes > maxBytes && _entries.isNotEmpty) {
      final firstKey = _entries.keys.first;
      final removed = _entries.remove(firstKey);
      if (removed != null) _totalBytes -= removed.bytes.length;
    }
  }

  void clear() {
    _entries.clear();
    _totalBytes = 0;
  }
}
