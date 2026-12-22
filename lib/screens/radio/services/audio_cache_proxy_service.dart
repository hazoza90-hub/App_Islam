// lib/screens/radio/services/audio_cache_proxy_service.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'redirect_url_cache.dart';

/// Bridges audio-only non-live streams (primarily `just_audio` `.mp3`/`.m4a`
/// recitations) through a tiny loopback HTTP Range proxy backed by the shared
/// 128 MB LRU Media3 `SimpleCache` on Android.
///
/// Benefits:
/// - Instant reopen (<300ms) for previously played audio recitations without
///   re-downloading the file from byte 0.
/// - Captures HTTP 302 redirects (e.g. `archive.org` -> `dn*.archive.org`) and
///   populates [RedirectUrlCache] (including item-prefix caching).
/// - Keeps `just_audio` + `audio_service` lock-screen controls and background
///   playback 100% intact.
/// - Automatically falls back to the direct HTTPS URL on any error or on
///   non-Android platforms, and never proxies live radio streams.
class AudioCacheProxyService {
  static final AudioCacheProxyService _instance =
      AudioCacheProxyService._internal();
  factory AudioCacheProxyService() => _instance;
  AudioCacheProxyService._internal();

  static const MethodChannel _channel = MethodChannel(
    'com.example.appislam/native_audio_cache_proxy',
  );

  bool _handlerRegistered = false;
  int? _cachedPort;
  String? Function(String url)? _proxyUrlBuilderForTest;

  @visibleForTesting
  void configureForTest({String? Function(String url)? proxyUrlBuilder}) {
    _proxyUrlBuilderForTest = proxyUrlBuilder;
  }

  @visibleForTesting
  void resetForTesting() {
    _proxyUrlBuilderForTest = null;
    _cachedPort = null;
  }

  void ensureInitialized() {
    if (_handlerRegistered) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onRedirectResolved') {
      final args = call.arguments;
      if (args is Map) {
        final orig = args['originalUrl']?.toString() ?? '';
        final resolved = args['resolvedUrl']?.toString() ?? '';
        if (orig.isNotEmpty && resolved.isNotEmpty) {
          RedirectUrlCache().put(orig, resolved);
        }
      }
    }
    return null;
  }

  /// Returns true only for finite, cacheable HTTP(S) audio URLs (never live
  /// radio streams, local files, or loopback URLs).
  static bool isCacheableAudioUrl(String url, {required bool isLive}) {
    if (isLive) return false;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty || host == '127.0.0.1' || host == 'localhost') {
      return false;
    }
    final path = uri.path.toLowerCase();
    return path.endsWith('.mp3') ||
        path.endsWith('.m4a') ||
        path.endsWith('.aac') ||
        path.endsWith('.ogg') ||
        path.endsWith('.opus') ||
        path.endsWith('.wav') ||
        path.endsWith('.flac') ||
        RedirectUrlCache.isCacheableRedirectSource(trimmed);
  }

  /// Resolves a loopback proxy URL backed by the shared 128 MB `SimpleCache`,
  /// returning null if caching should be skipped or native proxy is unavailable.
  Future<String?> getProxyUrl(
    String originalUrl, {
    required String effectiveUrl,
    required bool isLive,
  }) async {
    if (!isCacheableAudioUrl(originalUrl, isLive: isLive)) return null;

    final testBuilder = _proxyUrlBuilderForTest;
    if (testBuilder != null) {
      return testBuilder(effectiveUrl);
    }

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    ensureInitialized();

    try {
      final port = _cachedPort ?? await _channel.invokeMethod<int>('getPort');
      if (port == null || port <= 0) return null;
      _cachedPort = port;
      final encodedUrl = Uri.encodeQueryComponent(effectiveUrl);
      final encodedOrig = Uri.encodeQueryComponent(originalUrl);
      return 'http://127.0.0.1:$port/stream?url=$encodedUrl&orig=$encodedOrig';
    } catch (e) {
      debugPrint('⚠️ AudioCacheProxyService unavailable, using direct URL: $e');
      return null;
    }
  }
}
