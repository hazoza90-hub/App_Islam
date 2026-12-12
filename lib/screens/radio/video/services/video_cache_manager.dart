// lib/screens/radio/video/services/video_cache_manager.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';
import 'local_streaming_proxy.dart';

class VideoCacheManager {
  static final VideoCacheManager _instance = VideoCacheManager._internal();
  factory VideoCacheManager() => _instance;
  VideoCacheManager._internal();

  static const int _maxCacheSize = 5;
  static const Duration networkInitTimeout = Duration(seconds: 35);
  static const Duration localInitTimeout = Duration(seconds: 20);

  final Map<String, VideoPlayerController> _cache = {};
  final Set<String> _initializedUrls = {};
  final Set<String> _initializing = {};
  final Map<String, Completer<void>> _initCompleters = {};
  final List<String> _accessOrder = [];

  VideoPlayerController? getController(String url) => _cache[url];

  bool isInitialized(String url) => _initializedUrls.contains(url);

  static bool isNetworkUrl(String url) =>
      url.startsWith('http://') || url.startsWith('https://');

  void _touchUrl(String url) {
    _accessOrder.remove(url);
    _accessOrder.add(url);
  }

  void _evictIfNeeded() {
    while (_cache.length > _maxCacheSize && _accessOrder.isNotEmpty) {
      final oldest = _accessOrder.removeAt(0);
      if (_cache.containsKey(oldest)) {
        try {
          _cache[oldest]!.dispose();
        } catch (_) {}
        _cache.remove(oldest);
        _initializedUrls.remove(oldest);
        _savedPositions.remove(oldest);
      }
    }
  }

  /// يضمن عدم بقاء أكثر من VideoPlayerController شبكي واحد مفتوحاً في نفس اللحظة.
  void disposeNetworkControllers({String? exceptUrl}) {
    final keysToRemove = _cache.keys
        .where((key) => isNetworkUrl(key) && key != exceptUrl)
        .toList(growable: false);

    for (final key in keysToRemove) {
      final controller = _cache.remove(key);
      _initializedUrls.remove(key);
      _initializing.remove(key);
      final completer = _initCompleters.remove(key);
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
      _accessOrder.remove(key);
      unawaited(LocalRangeStreamingProxy().cancelStream(key));
      if (controller != null) {
        try {
          controller.pause();
        } catch (_) {}
        try {
          controller.dispose();
        } catch (_) {}
      }
    }
  }

  Future<VideoPlayerController> _createController(String url) async {
    if (!isNetworkUrl(url)) {
      return VideoPlayerController.file(File(url));
    }
    Uri playUri = Uri.parse(url);
    try {
      playUri = await LocalRangeStreamingProxy().getProxyUri(url);
    } catch (e) {
      debugPrint('⚠️ LocalRangeStreamingProxy fallback to direct URL: $e');
    }
    return VideoPlayerController.networkUrl(
      playUri,
      httpHeaders: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        'Accept': '*/*',
        'Accept-Encoding': 'identity',
        'Connection': 'keep-alive',
      },
    );
  }

  Future<VideoPlayerController> ensureController(String url) async {
    if (_cache.containsKey(url) && _initializedUrls.contains(url)) {
      if (isNetworkUrl(url)) {
        disposeNetworkControllers(exceptUrl: url);
      }
      _touchUrl(url);
      return _cache[url]!;
    }

    if (_initializing.contains(url)) {
      final completer = _initCompleters[url];
      if (completer != null) {
        try {
          await completer.future.timeout(networkInitTimeout + const Duration(seconds: 5));
        } catch (_) {
          _initializing.remove(url);
          _initCompleters.remove(url);
        }
      }
      if (_cache.containsKey(url) && _initializedUrls.contains(url)) {
        return _cache[url]!;
      }
    }

    final isNetwork = isNetworkUrl(url);
    if (isNetwork) {
      disposeNetworkControllers(exceptUrl: url);
    }

    final existingUninit = _cache.remove(url);
    if (existingUninit != null) {
      _initializedUrls.remove(url);
      _accessOrder.remove(url);
      try {
        existingUninit.dispose();
      } catch (_) {}
    }

    _initializing.add(url);
    final completer = Completer<void>();
    _initCompleters[url] = completer;
    _evictIfNeeded();

    final timeout = isNetwork ? networkInitTimeout : localInitTimeout;
    final maxAttempts = isNetwork ? 2 : 1;
    Object? lastError;

    try {
      for (int attempt = 0; attempt < maxAttempts; attempt++) {
        final controller = await _createController(url);
        _cache[url] = controller;
        try {
          await controller.initialize().timeout(timeout);
          controller.setLooping(true);
          _initializedUrls.add(url);
          _touchUrl(url);
          return controller;
        } catch (e) {
          lastError = e;
          debugPrint('❌ VideoCacheManager init attempt ${attempt + 1}: $e');
          _cache.remove(url);
          _initializedUrls.remove(url);
          _accessOrder.remove(url);
          try {
            controller.dispose();
          } catch (_) {}
          if (attempt + 1 < maxAttempts) {
            await Future.delayed(const Duration(milliseconds: 500));
          }
        }
      }
      throw lastError ?? Exception('Failed to initialize video controller');
    } finally {
      _initializing.remove(url);
      _initCompleters.remove(url);
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  // حفظ مواضع التوقف
  final Map<String, Duration> _savedPositions = {};

  void savePosition(String url, Duration pos) {
    if (url.isNotEmpty && pos.inSeconds > 0) {
      _savedPositions[url] = pos;
    }
  }

  /// نقل controller من مفتاح قديم (شبكي) إلى مفتاح جديد (محلي)
  void transferController(String oldUrl, String newUrl) {
    if (!_cache.containsKey(oldUrl)) return;
    if (_cache.containsKey(newUrl)) return;

    final controller = _cache.remove(oldUrl);
    if (controller == null) return;

    _cache[newUrl] = controller;
    _touchUrl(newUrl);
    _accessOrder.remove(oldUrl);

    if (_initializedUrls.remove(oldUrl)) {
      _initializedUrls.add(newUrl);
    }

    final savedPos = _savedPositions.remove(oldUrl);
    if (savedPos != null) {
      _savedPositions[newUrl] = savedPos;
    }
  }

  /// أنشئ Controller محلي إذا كان الفيديو محمّلاً
  Future<VideoPlayerController> ensureLocalController(
    String localPath, {
    Duration? restorePosition,
  }) async {
    if (_cache.containsKey(localPath) && _initializedUrls.contains(localPath)) {
      _touchUrl(localPath);
      final controller = _cache[localPath]!;
      if (restorePosition != null && restorePosition.inSeconds > 0) {
        await controller.seekTo(restorePosition);
      }
      return controller;
    }

    if (_cache.containsKey(localPath)) {
      final existing = _cache[localPath]!;
      try {
        await existing.initialize().timeout(localInitTimeout);
        existing.setLooping(true);
        _initializedUrls.add(localPath);
        _touchUrl(localPath);

        if (restorePosition != null && restorePosition.inSeconds > 0) {
          await existing.seekTo(restorePosition);
        }
        return existing;
      } catch (e) {
        debugPrint('❌ ensureLocalController reinit: $e');
        _cache.remove(localPath);
        _initializedUrls.remove(localPath);
        _accessOrder.remove(localPath);
        try {
          existing.dispose();
        } catch (_) {}
        rethrow;
      }
    }

    final controller = VideoPlayerController.file(File(localPath));
    _cache[localPath] = controller;
    _evictIfNeeded();

    try {
      await controller.initialize().timeout(localInitTimeout);
      controller.setLooping(true);

      if (restorePosition != null && restorePosition.inSeconds > 0) {
        await controller.seekTo(restorePosition);
      }

      _initializedUrls.add(localPath);
      _touchUrl(localPath);
      return controller;
    } catch (e) {
      debugPrint('❌ ensureLocalController init: $e');
      _cache.remove(localPath);
      _initializedUrls.remove(localPath);
      _accessOrder.remove(localPath);
      try {
        controller.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Duration? getSavedPosition(String url) => _savedPositions[url];

  void pauseAll() {
    for (final c in _cache.values) {
      try {
        c.pause();
      } catch (_) {}
    }
  }

  void disposeUrl(String url) {
    if (isNetworkUrl(url)) {
      unawaited(LocalRangeStreamingProxy().cancelStream(url));
    }
    if (!_cache.containsKey(url)) return;
    try {
      _cache[url]!.dispose();
    } catch (_) {}
    _cache.remove(url);
    _initializedUrls.remove(url);
    _initializing.remove(url);
    final completer = _initCompleters.remove(url);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _accessOrder.remove(url);
    _savedPositions.remove(url);
  }

  void disposeAll() {
    unawaited(LocalRangeStreamingProxy().cancelAll());
    for (final c in _cache.values) {
      try {
        c.dispose();
      } catch (_) {}
    }
    _cache.clear();
    _initializedUrls.clear();
    _initializing.clear();
    for (final completer in _initCompleters.values) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
    _initCompleters.clear();
    _accessOrder.clear();
    _savedPositions.clear();
  }

  int get cachedCount => _cache.length;
}
