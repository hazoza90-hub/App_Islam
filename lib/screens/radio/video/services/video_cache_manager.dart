// lib/screens/radio/video/services/video_cache_manager.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'smart_video_controller.dart';

typedef SmartVideoControllerFactory =
    SmartVideoController Function(String url, bool isNetwork);

class VideoCacheManager {
  static final VideoCacheManager _instance = VideoCacheManager._internal();
  factory VideoCacheManager() => _instance;
  VideoCacheManager._internal();

  static const int _maxCacheSize = 5;
  /// Stall timeout: fails only if zero new bytes arrive for this duration.
  static const Duration networkInitTimeout = Duration(seconds: 35);
  /// Hard upper bound while bytes keep arriving (e.g. multi-MB moov on slow nodes).
  static const Duration networkInitMaxTimeout = Duration(seconds: 120);
  static const Duration localInitTimeout = Duration(seconds: 20);

  final Map<String, SmartVideoController> _cache = {};
  final Map<String, SmartVideoController> _inFlightControllers = {};
  final Set<String> _initializedUrls = {};
  final Set<String> _initializing = {};
  final Map<String, Completer<void>> _initCompleters = {};
  final List<String> _accessOrder = [];

  // رموز إلغاء لمنع أي محاولة إعادة (zombie retry) في الخلفية بعد disposeAll/disposeUrl
  int _globalGeneration = 0;
  final Map<String, int> _urlGenerations = {};

  SmartVideoControllerFactory? _controllerFactoryForTest;
  Duration _retryDelay = const Duration(milliseconds: 500);
  Duration _networkStallTimeout = networkInitTimeout;
  Duration _networkMaxTimeout = networkInitMaxTimeout;
  Duration _stallPollInterval = const Duration(milliseconds: 500);

  @visibleForTesting
  void configureForTest({
    SmartVideoControllerFactory? controllerFactory,
    Duration? retryDelay,
    Duration? networkStallTimeout,
    Duration? networkMaxTimeout,
    Duration? stallPollInterval,
  }) {
    _controllerFactoryForTest = controllerFactory;
    if (retryDelay != null) {
      _retryDelay = retryDelay;
    }
    if (networkStallTimeout != null) {
      _networkStallTimeout = networkStallTimeout;
    }
    if (networkMaxTimeout != null) {
      _networkMaxTimeout = networkMaxTimeout;
    }
    if (stallPollInterval != null) {
      _stallPollInterval = stallPollInterval;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    disposeAll();
    _controllerFactoryForTest = null;
    _retryDelay = const Duration(milliseconds: 500);
    _networkStallTimeout = networkInitTimeout;
    _networkMaxTimeout = networkInitMaxTimeout;
    _stallPollInterval = const Duration(milliseconds: 500);
    _urlGenerations.clear();
  }

  SmartVideoController? getController(String url) => _cache[url];

  bool isInitialized(String url) => _initializedUrls.contains(url);

  static bool isNetworkUrl(String url) =>
      url.startsWith('http://') || url.startsWith('https://');

  bool _isCancelled(String url, int capturedGlobal, int capturedUrlGen) {
    return capturedGlobal != _globalGeneration ||
        (_urlGenerations[url] ?? 0) != capturedUrlGen;
  }

  void _touchUrl(String url) {
    _accessOrder.remove(url);
    _accessOrder.add(url);
  }

  void _evictIfNeeded() {
    while (_cache.length > _maxCacheSize && _accessOrder.isNotEmpty) {
      final oldest = _accessOrder.removeAt(0);
      if (_cache.containsKey(oldest)) {
        try {
          unawaited(_cache[oldest]!.dispose());
        } catch (_) {}
        _cache.remove(oldest);
        _initializedUrls.remove(oldest);
        _savedPositions.remove(oldest);
      }
    }
  }

  /// يضمن عدم بقاء أكثر من SmartVideoController شبكي واحد مفتوحاً في نفس اللحظة،
  /// ويلغي فوراً أي تهيئة شبكية معلّقة لغير [exceptUrl].
  void disposeNetworkControllers({String? exceptUrl}) {
    if (exceptUrl == null) {
      _globalGeneration++;
    }

    final keysToRemove = _cache.keys
        .where((key) => isNetworkUrl(key) && key != exceptUrl)
        .toList(growable: false);

    for (final key in keysToRemove) {
      _urlGenerations[key] = (_urlGenerations[key] ?? 0) + 1;
      final controller = _cache.remove(key);
      _initializedUrls.remove(key);
      _initializing.remove(key);
      final completer = _initCompleters.remove(key);
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
      _accessOrder.remove(key);
      if (controller != null) {
        try {
          unawaited(controller.dispose());
        } catch (_) {}
      }
    }

    final inFlightKeys = _inFlightControllers.keys
        .where((key) => isNetworkUrl(key) && key != exceptUrl)
        .toList(growable: false);
    for (final key in inFlightKeys) {
      _urlGenerations[key] = (_urlGenerations[key] ?? 0) + 1;
      final inFlight = _inFlightControllers.remove(key);
      _initializing.remove(key);
      final completer = _initCompleters.remove(key);
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
      if (inFlight != null) {
        try {
          unawaited(inFlight.dispose());
        } catch (_) {}
      }
    }

    final remainingInitializing = _initializing
        .where((key) => isNetworkUrl(key) && key != exceptUrl)
        .toList(growable: false);
    for (final key in remainingInitializing) {
      _urlGenerations[key] = (_urlGenerations[key] ?? 0) + 1;
      _initializing.remove(key);
      final completer = _initCompleters.remove(key);
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
  }

  SmartVideoController _createController(
    String url, {
    bool isNetworkOverride = true,
    bool videoEnabled = true,
    Duration? initialPosition,
  }) {
    final isNet = isNetworkOverride && isNetworkUrl(url);
    final testFactory = _controllerFactoryForTest;
    if (testFactory != null) {
      return testFactory(url, isNet);
    }

    if (!isNet) {
      return SmartVideoController.file(
        File(url),
        autoLoop: true,
        videoEnabled: videoEnabled,
        initialPosition: initialPosition,
      );
    }

    return SmartVideoController.networkUrl(
      Uri.parse(url),
      autoLoop: true,
      videoEnabled: videoEnabled,
      initialPosition: initialPosition,
      httpHeaders: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        'Accept': '*/*',
        'Accept-Encoding': 'identity',
        'Connection': 'keep-alive',
      },
    );
  }

  /// Removes a live controller from cache WITHOUT disposing it so ownership
  /// can move seamlessly to [DirectVideoPlayerSession].
  SmartVideoController? takeController(String url) {
    final controller = _cache.remove(url);
    _initializedUrls.remove(url);
    _accessOrder.remove(url);
    return controller;
  }

  /// Adopts a live, already-initialized controller transferred back from
  /// [DirectVideoPlayerSession] without recreating or reloading it.
  void adoptController(String url, SmartVideoController controller) {
    if (controller.isDisposed) return;
    final prev = _cache.remove(url);
    if (prev != null && !identical(prev, controller) && !prev.isDisposed) {
      unawaited(prev.dispose());
    }
    _cache[url] = controller;
    if (controller.value.isInitialized) {
      _initializedUrls.add(url);
    }
    _touchUrl(url);
  }

  Future<void> _awaitNetworkInitWithStallGuard({
    required SmartVideoController controller,
    required String url,
    required int capturedGlobal,
    required int capturedUrlGen,
  }) {
    final completer = Completer<void>();
    final startedAt = DateTime.now();
    var lastProgressAt = startedAt;
    var lastBytes = controller.bytesReceived;

    final pollTimer = Timer.periodic(_stallPollInterval, (t) {
      if (completer.isCompleted) {
        t.cancel();
        return;
      }
      if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
        t.cancel();
        completer.completeError(
          StateError('Video initialization cancelled for $url'),
        );
        return;
      }
      final now = DateTime.now();
      final currentBytes = controller.bytesReceived;
      if (currentBytes > lastBytes) {
        lastBytes = currentBytes;
        lastProgressAt = now;
      }
      if (now.difference(startedAt) >= _networkMaxTimeout) {
        t.cancel();
        completer.completeError(
          TimeoutException(
            'Video init exceeded max timeout after $lastBytes bytes',
            _networkMaxTimeout,
          ),
        );
      } else if (now.difference(lastProgressAt) >= _networkStallTimeout) {
        t.cancel();
        completer.completeError(
          TimeoutException(
            'Video init stalled (no new bytes) after $lastBytes bytes',
            _networkStallTimeout,
          ),
        );
      }
    });

    controller.initialize().then(
      (_) {
        pollTimer.cancel();
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      onError: (Object e, StackTrace st) {
        pollTimer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      },
    );

    return completer.future;
  }

  Future<SmartVideoController> ensureController(
    String url, {
    Duration? initialPosition,
    bool videoEnabled = true,
  }) async {
    final isNetwork = isNetworkUrl(url);

    if (_cache.containsKey(url) && _initializedUrls.contains(url)) {
      if (isNetwork) {
        disposeNetworkControllers(exceptUrl: url);
      }
      _touchUrl(url);
      return _cache[url]!;
    }

    if (isNetwork) {
      disposeNetworkControllers(exceptUrl: url);
    }

    final capturedGlobal = _globalGeneration;
    final capturedUrlGen = _urlGenerations[url] ?? 0;

    if (_initializing.contains(url)) {
      final existingCompleter = _initCompleters[url];
      if (existingCompleter != null) {
        try {
          await existingCompleter.future.timeout(
            _networkMaxTimeout + const Duration(seconds: 5),
          );
        } catch (_) {}
      }
      if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
        throw StateError('Video initialization cancelled for $url');
      }
      if (_cache.containsKey(url) && _initializedUrls.contains(url)) {
        return _cache[url]!;
      }
    }

    final existingUninit = _cache.remove(url);
    if (existingUninit != null) {
      _initializedUrls.remove(url);
      _accessOrder.remove(url);
      try {
        unawaited(existingUninit.dispose());
      } catch (_) {}
    }

    _initializing.add(url);
    final completer = Completer<void>();
    _initCompleters[url] = completer;

    final maxAttempts = isNetwork ? 2 : 1;
    Object? lastError;

    try {
      for (int attempt = 0; attempt < maxAttempts; attempt++) {
        if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
          throw StateError('Video initialization cancelled for $url');
        }

        final controller = _createController(
          url,
          isNetworkOverride: isNetwork,
          videoEnabled: videoEnabled,
          initialPosition: initialPosition,
        );
        _inFlightControllers[url] = controller;

        try {
          if (isNetwork) {
            await _awaitNetworkInitWithStallGuard(
              controller: controller,
              url: url,
              capturedGlobal: capturedGlobal,
              capturedUrlGen: capturedUrlGen,
            );
          } else {
            await controller.initialize().timeout(localInitTimeout);
          }

          if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
            _inFlightControllers.remove(url);
            try {
              unawaited(controller.dispose());
            } catch (_) {}
            throw StateError('Video initialization cancelled for $url');
          }

          await controller.setLooping(true);

          if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
            _inFlightControllers.remove(url);
            try {
              unawaited(controller.dispose());
            } catch (_) {}
            throw StateError('Video initialization cancelled for $url');
          }

          _inFlightControllers.remove(url);
          _evictIfNeeded();
          _cache[url] = controller;
          _initializedUrls.add(url);
          _touchUrl(url);
          return controller;
        } catch (e) {
          lastError = e;
          final receivedBytes = controller.bytesReceived;
          _inFlightControllers.remove(url);
          try {
            unawaited(controller.dispose());
          } catch (_) {}

          if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
            throw StateError('Video initialization cancelled for $url');
          }

          debugPrint(
            '❌ VideoCacheManager init attempt ${attempt + 1} (bytes=$receivedBytes): $e',
          );
          // Do not throw away multi-MB partial progress by retrying from byte 0
          // when bytes actually flowed before a stall or max-timeout ceiling.
          if (e is TimeoutException && receivedBytes > 0) {
            break;
          }
          if (attempt + 1 < maxAttempts) {
            await Future.delayed(_retryDelay);
            if (_isCancelled(url, capturedGlobal, capturedUrlGen)) {
              throw StateError('Video initialization cancelled for $url');
            }
          }
        }
      }
      throw lastError ?? Exception('Failed to initialize video controller');
    } finally {
      _inFlightControllers.remove(url);
      _initializing.remove(url);
      if (identical(_initCompleters[url], completer)) {
        _initCompleters.remove(url);
      }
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
  Future<SmartVideoController> ensureLocalController(
    String localPath, {
    Duration? restorePosition,
    bool videoEnabled = true,
  }) async {
    final capturedGlobal = _globalGeneration;
    final capturedUrlGen = _urlGenerations[localPath] ?? 0;

    if (_cache.containsKey(localPath) && _initializedUrls.contains(localPath)) {
      _touchUrl(localPath);
      final controller = _cache[localPath]!;
      if (restorePosition != null && restorePosition.inSeconds > 0) {
        await controller.seekTo(restorePosition);
      }
      return controller;
    }

    final staleExisting = _cache.remove(localPath);
    if (staleExisting != null) {
      _initializedUrls.remove(localPath);
      _accessOrder.remove(localPath);
      try {
        unawaited(staleExisting.dispose());
      } catch (_) {}
    }

    final controller = _createController(
      localPath,
      isNetworkOverride: false,
      videoEnabled: videoEnabled,
      initialPosition: restorePosition,
    );
    _inFlightControllers[localPath] = controller;

    try {
      await controller.initialize().timeout(localInitTimeout);
      if (_isCancelled(localPath, capturedGlobal, capturedUrlGen)) {
        _inFlightControllers.remove(localPath);
        try {
          unawaited(controller.dispose());
        } catch (_) {}
        throw StateError('Local video initialization cancelled for $localPath');
      }

      await controller.setLooping(true);
      if (_controllerFactoryForTest != null &&
          restorePosition != null &&
          restorePosition.inSeconds > 0) {
        await controller.seekTo(restorePosition);
      }
      if (_isCancelled(localPath, capturedGlobal, capturedUrlGen)) {
        _inFlightControllers.remove(localPath);
        try {
          unawaited(controller.dispose());
        } catch (_) {}
        throw StateError('Local video initialization cancelled for $localPath');
      }

      _inFlightControllers.remove(localPath);
      _evictIfNeeded();
      _cache[localPath] = controller;
      _initializedUrls.add(localPath);
      _touchUrl(localPath);
      return controller;
    } catch (e) {
      _inFlightControllers.remove(localPath);
      debugPrint('❌ ensureLocalController init: $e');
      _cache.remove(localPath);
      _initializedUrls.remove(localPath);
      _accessOrder.remove(localPath);
      try {
        unawaited(controller.dispose());
      } catch (_) {}
      rethrow;
    }
  }

  Duration? getSavedPosition(String url) => _savedPositions[url];

  void pauseAll() {
    for (final c in _cache.values) {
      try {
        unawaited(c.pause());
      } catch (_) {}
    }
  }

  void disposeUrl(String url) {
    _urlGenerations[url] = (_urlGenerations[url] ?? 0) + 1;

    final inFlight = _inFlightControllers.remove(url);
    if (inFlight != null) {
      try {
        unawaited(inFlight.dispose());
      } catch (_) {}
    }

    final completer = _initCompleters.remove(url);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }

    final cached = _cache.remove(url);
    _initializedUrls.remove(url);
    _initializing.remove(url);
    _accessOrder.remove(url);
    _savedPositions.remove(url);

    if (cached != null) {
      try {
        unawaited(cached.dispose());
      } catch (_) {}
    }
  }

  void disposeAll() {
    _globalGeneration++;

    for (final c in _inFlightControllers.values.toList(growable: false)) {
      try {
        unawaited(c.dispose());
      } catch (_) {}
    }
    _inFlightControllers.clear();

    for (final c in _cache.values.toList(growable: false)) {
      try {
        unawaited(c.dispose());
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
