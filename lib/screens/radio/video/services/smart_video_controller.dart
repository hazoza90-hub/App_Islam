// lib/screens/radio/video/services/smart_video_controller.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart' as vp;

import '../../../channels/services/channels_prefetch_service.dart';
import '../../data/recitation_categories_data.dart';
import '../../services/redirect_url_cache.dart';
import '../../widgets_recitations_screen/services/duration_cache_service.dart';
import 'video_size_service.dart';

@immutable
class SmartVideoValue {
  final bool isInitialized;
  final bool isPlaying;
  final bool isBuffering;
  final bool hasError;
  final String? errorDescription;
  final Duration position;
  final Duration duration;
  final Duration bufferedEnd;
  final Size size;
  final int rotationDegrees;
  final double volume;
  final double playbackSpeed;
  final bool isLooping;
  final bool completed;

  const SmartVideoValue({
    this.isInitialized = false,
    this.isPlaying = false,
    this.isBuffering = false,
    this.hasError = false,
    this.errorDescription,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferedEnd = Duration.zero,
    this.size = Size.zero,
    this.rotationDegrees = 0,
    this.volume = 1.0,
    this.playbackSpeed = 1.0,
    this.isLooping = false,
    this.completed = false,
  });

  double get aspectRatio {
    if (size.width <= 0 || size.height <= 0) return 16 / 9;
    final normRot = ((rotationDegrees % 360) + 360) % 360;
    final swapped = normRot == 90 || normRot == 270;
    final w = swapped ? size.height : size.width;
    final h = swapped ? size.width : size.height;
    return h > 0 ? (w / h) : (16 / 9);
  }

  SmartVideoValue copyWith({
    bool? isInitialized,
    bool? isPlaying,
    bool? isBuffering,
    bool? hasError,
    String? errorDescription,
    bool clearErrorDescription = false,
    Duration? position,
    Duration? duration,
    Duration? bufferedEnd,
    Size? size,
    int? rotationDegrees,
    double? volume,
    double? playbackSpeed,
    bool? isLooping,
    bool? completed,
  }) {
    return SmartVideoValue(
      isInitialized: isInitialized ?? this.isInitialized,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      hasError: hasError ?? this.hasError,
      errorDescription:
          clearErrorDescription
              ? null
              : (errorDescription ?? this.errorDescription),
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedEnd: bufferedEnd ?? this.bufferedEnd,
      size: size ?? this.size,
      rotationDegrees: rotationDegrees ?? this.rotationDegrees,
      volume: volume ?? this.volume,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      isLooping: isLooping ?? this.isLooping,
      completed: completed ?? this.completed,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SmartVideoValue &&
        other.isInitialized == isInitialized &&
        other.isPlaying == isPlaying &&
        other.isBuffering == isBuffering &&
        other.hasError == hasError &&
        other.errorDescription == errorDescription &&
        other.position == position &&
        other.duration == duration &&
        other.bufferedEnd == bufferedEnd &&
        other.size == size &&
        other.rotationDegrees == rotationDegrees &&
        other.volume == volume &&
        other.playbackSpeed == playbackSpeed &&
        other.isLooping == isLooping &&
        other.completed == completed;
  }

  @override
  int get hashCode => Object.hash(
    isInitialized,
    isPlaying,
    isBuffering,
    hasError,
    errorDescription,
    position,
    duration,
    bufferedEnd,
    size,
    rotationDegrees,
    volume,
    playbackSpeed,
    isLooping,
    completed,
  );
}

/// Unified video controller backed by `NativeExoVideoPlugin` on Android
/// (Media3 ExoPlayer + SurfaceTextureEntry) with clean `video_player` fallback
/// on other platforms and instant, idempotent disposal.
class SmartVideoController extends ChangeNotifier {
  static const Duration pauseBufferCap = Duration(seconds: 10);
  static const int activeTargetBufferBytes = 4 * 1024 * 1024;

  static const MethodChannel _channel = MethodChannel(
    'com.example.appislam/native_exo_video',
  );
  static const EventChannel _eventsChannel = EventChannel(
    'com.example.appislam/native_exo_video_events',
  );
  static Stream<dynamic>? _sharedEventsStream;
  static Stream<dynamic> get _eventsStream =>
      _sharedEventsStream ??= _eventsChannel.receiveBroadcastStream();

  final String dataSource;
  final bool isNetwork;
  final Map<String, String> httpHeaders;
  final Duration? initialPosition;

  final Future<void> Function()? _customOnInitialize;
  final VoidCallback? _customOnDispose;
  final Future<void> Function()? _customOnPlay;
  final Future<void> Function()? _customOnPause;
  final Future<void> Function(Duration)? _customOnSeek;
  final Future<void> Function(bool)? _customOnSetVideoEnabled;

  SmartVideoValue _value;
  int? _playerId;
  int? _textureId;
  StreamSubscription<dynamic>? _eventSub;
  Completer<void>? _initCompleter;
  vp.VideoPlayerController? _fallbackController;
  bool _isDisposed = false;
  bool _hasUserPaused = false;
  bool _usedCachedRedirect = false;
  String? _effectiveNetworkSource;
  bool _videoEnabled;
  int _bytesReceived = 0;
  DateTime? _lastBytesAt;
  final bool _isTestDelegate;

  SmartVideoValue get value => _value;
  bool get isDisposed => _isDisposed;
  int? get textureId => _textureId;
  int? get playerId => _playerId;
  bool get hasUserPaused => _hasUserPaused;
  bool get videoEnabled => _videoEnabled;
  int get bytesReceived => _bytesReceived;
  DateTime? get lastBytesAt => _lastBytesAt;

  SmartVideoController.networkUrl(
    Uri uri, {
    this.httpHeaders = const {},
    bool autoLoop = false,
    bool videoEnabled = true,
    this.initialPosition,
  }) : dataSource = uri.toString(),
       isNetwork = true,
       _videoEnabled = videoEnabled,
       _customOnInitialize = null,
       _customOnDispose = null,
       _customOnPlay = null,
       _customOnPause = null,
       _customOnSeek = null,
       _customOnSetVideoEnabled = null,
       _isTestDelegate = false,
       _value = SmartVideoValue(
         isLooping: autoLoop,
         position: initialPosition ?? Duration.zero,
       );

  SmartVideoController.file(
    File file, {
    bool autoLoop = false,
    bool videoEnabled = true,
    this.initialPosition,
  }) : dataSource = file.path,
       isNetwork = false,
       httpHeaders = const {},
       _videoEnabled = videoEnabled,
       _customOnInitialize = null,
       _customOnDispose = null,
       _customOnPlay = null,
       _customOnPause = null,
       _customOnSeek = null,
       _customOnSetVideoEnabled = null,
       _isTestDelegate = false,
       _value = SmartVideoValue(
         isLooping: autoLoop,
         position: initialPosition ?? Duration.zero,
       );

  @visibleForTesting
  SmartVideoController.testDelegate({
    required String source,
    this.isNetwork = true,
    this.initialPosition,
    bool videoEnabled = true,
    Future<void> Function()? onInitialize,
    VoidCallback? onDispose,
    Future<void> Function()? onPlay,
    Future<void> Function()? onPause,
    Future<void> Function(Duration)? onSeek,
    Future<void> Function(bool)? onSetVideoEnabled,
    bool autoLoop = false,
  }) : dataSource = source,
       httpHeaders = const {},
       _videoEnabled = videoEnabled,
       _customOnInitialize = onInitialize,
       _customOnDispose = onDispose,
       _customOnPlay = onPlay,
       _customOnPause = onPause,
       _customOnSeek = onSeek,
       _customOnSetVideoEnabled = onSetVideoEnabled,
       _isTestDelegate = true,
       _value = SmartVideoValue(
         isLooping: autoLoop,
         position: initialPosition ?? Duration.zero,
       );

  bool get _usesNativeAndroid =>
      !_isTestDelegate &&
      _customOnInitialize == null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  static Future<void> disposeAllNative() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('disposeAll');
    } catch (_) {}
  }

  @visibleForTesting
  void applyNativeEventForTest(Map<dynamic, dynamic> raw, {int playerId = 1}) {
    _playerId ??= playerId;
    _onNativeEvent(raw);
  }

  Future<void> initialize() async {
    if (_isDisposed) {
      throw StateError('SmartVideoController has already been disposed');
    }

    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();

    if (_isTestDelegate) {
      if (_customOnInitialize != null) {
        await _customOnInitialize();
        if (_isDisposed) {
          throw StateError('SmartVideoController disposed during initialize');
        }
      }
      _value = _value.copyWith(isInitialized: true, clearErrorDescription: true);
      _safeNotify();
      return;
    }

    if (_usesNativeAndroid) {
      await _initializeNativeAndroid();
      return;
    }

    await _initializeFallback();
  }

  Future<void> _initializeNativeAndroid() async {
    final initCompleter = Completer<void>();
    _initCompleter = initCompleter;

    _eventSub = _eventsStream.listen(
      _onNativeEvent,
      onError: _onNativeError,
    );

    final initPosMs =
        (initialPosition != null && initialPosition!.inMilliseconds > 0)
            ? initialPosition!.inMilliseconds
            : 0;

    final effectiveSource =
        isNetwork
            ? RedirectUrlCache().resolveForRequest(dataSource)
            : dataSource;
    _effectiveNetworkSource = effectiveSource;
    _usedCachedRedirect = isNetwork && effectiveSource != dataSource;

    Map<dynamic, dynamic>? createResult;
    try {
      createResult = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'create',
        <String, dynamic>{
          'source': effectiveSource,
          'isNetwork': isNetwork,
          'headers': httpHeaders,
          'looping': _value.isLooping,
          'videoEnabled': _videoEnabled,
          if (initPosMs > 0) 'initialPositionMs': initPosMs,
        },
      );
    } catch (_) {
      if (_usedCachedRedirect) {
        RedirectUrlCache().invalidateIfMatches(
          dataSource,
          _effectiveNetworkSource ?? '',
        );
      }
      // Nobody awaits initCompleter.future on rethrow; clean up without causing an unhandled async error.
      _initCompleter = null;
      final sub = _eventSub;
      _eventSub = null;
      if (sub != null) {
        unawaited(sub.cancel().catchError((_) {}));
      }
      rethrow;
    }

    final createdPlayerId = (createResult?['playerId'] as num?)?.toInt();
    final createdTextureId = (createResult?['textureId'] as num?)?.toInt();

    if (_isDisposed) {
      if (createdPlayerId != null) {
        unawaited(
          _channel
              .invokeMethod<void>('dispose', <String, dynamic>{
                'playerId': createdPlayerId,
              })
              .catchError((_) {}),
        );
      }
      throw StateError('SmartVideoController disposed during create');
    }

    if (createdPlayerId == null || createdTextureId == null) {
      throw StateError('NativeExoVideo create returned invalid handles');
    }

    _playerId = createdPlayerId;
    _textureId = createdTextureId;

    // Explicit sync request avoids timing races before EventChannel delivers ready state.
    unawaited(
      _channel
          .invokeMethod<void>('getState', <String, dynamic>{
            'playerId': createdPlayerId,
          })
          .catchError((_) {}),
    );

    await initCompleter.future;
    if (_isDisposed) {
      throw StateError('SmartVideoController disposed before ready');
    }
  }

  Future<void> _initializeFallback() async {
    final fb =
        isNetwork
            ? vp.VideoPlayerController.networkUrl(
              Uri.parse(dataSource),
              httpHeaders: httpHeaders,
            )
            : vp.VideoPlayerController.file(File(dataSource));
    _fallbackController = fb;
    await fb.initialize();
    if (_isDisposed) {
      unawaited(fb.dispose().catchError((_) {}));
      _fallbackController = null;
      throw StateError('SmartVideoController disposed during initialize');
    }
    if (_value.isLooping) {
      await fb.setLooping(true);
    }
    if (initialPosition != null && initialPosition!.inMilliseconds > 0) {
      await fb.seekTo(initialPosition!);
    }
    fb.addListener(_onFallbackUpdate);
    _syncFromFallback(fb.value);
  }

  void _onFallbackUpdate() {
    final fb = _fallbackController;
    if (_isDisposed || fb == null) return;
    _syncFromFallback(fb.value);
  }

  void _syncFromFallback(vp.VideoPlayerValue v) {
    Duration bufferedEnd = Duration.zero;
    for (final range in v.buffered) {
      if (range.end > bufferedEnd) {
        bufferedEnd = range.end;
      }
    }
    final next = _value.copyWith(
      isInitialized: v.isInitialized,
      isPlaying: v.isPlaying,
      isBuffering: v.isBuffering,
      hasError: v.hasError,
      errorDescription: v.errorDescription,
      clearErrorDescription: !v.hasError,
      position: v.position,
      duration: v.duration,
      bufferedEnd: bufferedEnd,
      size: v.size,
      rotationDegrees: v.rotationCorrection,
      volume: v.volume,
      playbackSpeed: v.playbackSpeed,
      isLooping: v.isLooping,
      completed: v.isCompleted,
    );
    if (next != _value) {
      _value = next;
      _safeNotify();
    }
  }

  void _onNativeEvent(dynamic raw) {
    if (_isDisposed || raw is! Map) return;
    final pid = (raw['playerId'] as num?)?.toInt();
    if (pid == null || pid != _playerId) return;

    final isInit = raw['isInitialized'] == true;
    final isPlaying = raw['isPlaying'] == true;
    final isBuffering = raw['isBuffering'] == true;
    final hasError = raw['hasError'] == true;
    final errorMsg = raw['errorMessage']?.toString();
    final resolvedUrl = raw['resolvedUrl']?.toString();
    final rawBytes = (raw['bytesReceived'] as num?)?.toInt();
    if (rawBytes != null && rawBytes > _bytesReceived) {
      _bytesReceived = rawBytes;
      _lastBytesAt = DateTime.now();
    }
    if (raw.containsKey('videoEnabled')) {
      _videoEnabled = raw['videoEnabled'] == true;
    }
    if (isNetwork &&
        resolvedUrl != null &&
        resolvedUrl.isNotEmpty &&
        !hasError) {
      RedirectUrlCache().put(dataSource, resolvedUrl);
    }
    if (hasError && _usedCachedRedirect) {
      RedirectUrlCache().invalidateIfMatches(
        dataSource,
        _effectiveNetworkSource ?? '',
      );
    }
    final posMs = ((raw['positionMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      0x7fffffff,
    );
    final rawBuf = raw['bufferedPositionMs'] ?? raw['bufferedEndMs'];
    final bufMs = ((rawBuf as num?)?.toInt() ?? 0).clamp(0, 0x7fffffff);
    final durMs = ((raw['durationMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      0x7fffffff,
    );
    final vw = (raw['videoWidth'] as num?)?.toInt() ?? 0;
    final vh = (raw['videoHeight'] as num?)?.toInt() ?? 0;
    final rot =
        (raw['rotationDegrees'] as num?)?.toInt() ?? _value.rotationDegrees;
    final speed =
        (raw['speed'] as num?)?.toDouble().clamp(0.25, 4.0) ??
        _value.playbackSpeed;
    final volume =
        (raw['volume'] as num?)?.toDouble().clamp(0.0, 1.0) ?? _value.volume;
    final isLooping =
        raw.containsKey('isLooping')
            ? raw['isLooping'] == true
            : _value.isLooping;
    final completed =
        raw.containsKey('completed')
            ? raw['completed'] == true
            : _value.completed;

    final nextSize =
        (vw > 0 && vh > 0) ? Size(vw.toDouble(), vh.toDouble()) : _value.size;

    final next = _value.copyWith(
      isInitialized: isInit || _value.isInitialized,
      isPlaying: isPlaying,
      isBuffering: isBuffering,
      hasError: hasError,
      errorDescription: hasError ? (errorMsg ?? 'Playback error') : null,
      clearErrorDescription: !hasError,
      position: Duration(milliseconds: posMs),
      bufferedEnd: Duration(milliseconds: bufMs),
      duration: durMs > 0 ? Duration(milliseconds: durMs) : _value.duration,
      size: nextSize,
      rotationDegrees: rot,
      playbackSpeed: speed,
      volume: volume,
      isLooping: isLooping,
      completed: completed,
    );

    if (next != _value) {
      _value = next;
      _safeNotify();
    }

    final completer = _initCompleter;
    if (completer != null && !completer.isCompleted) {
      if (hasError) {
        completer.completeError(
          Exception(errorMsg ?? 'NativeExoVideo playback error'),
        );
      } else if (isInit) {
        completer.complete();
      }
    }
  }

  void _onNativeError(Object error) {
    if (_isDisposed) return;
    final completer = _initCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(error);
    }
    _value = _value.copyWith(
      hasError: true,
      errorDescription: error.toString(),
    );
    _safeNotify();
  }

  Future<void> play() async {
    if (_isDisposed) return;
    _hasUserPaused = false;
    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    _value = _value.copyWith(isPlaying: true, completed: false);
    _safeNotify();
    if (_customOnPlay != null) {
      await _customOnPlay();
      return;
    }
    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('play', <String, dynamic>{
          'playerId': _playerId,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.play();
    } catch (_) {}
  }

  Future<void> pause({bool userInitiated = true}) async {
    if (_isDisposed) return;
    if (userInitiated) {
      _hasUserPaused = true;
    }
    _value = _value.copyWith(isPlaying: false);
    _safeNotify();
    if (_customOnPause != null) {
      await _customOnPause();
      return;
    }
    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('pause', <String, dynamic>{
          'playerId': _playerId,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.pause();
    } catch (_) {}
  }

  Future<void> seekTo(Duration position) async {
    if (_isDisposed) return;
    final clampedMs =
        _value.duration.inMilliseconds > 0
            ? position.inMilliseconds.clamp(0, _value.duration.inMilliseconds)
            : position.inMilliseconds.clamp(0, 0x7fffffff);
    final target = Duration(milliseconds: clampedMs);
    _value = _value.copyWith(position: target, completed: false);
    _safeNotify();

    if (_customOnSeek != null) {
      await _customOnSeek(target);
      return;
    }
    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('seekTo', <String, dynamic>{
          'playerId': _playerId,
          'positionMs': clampedMs,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.seekTo(target);
    } catch (_) {}
  }

  Future<void> setVolume(double volume) async {
    if (_isDisposed) return;
    final v = volume.clamp(0.0, 1.0);
    _value = _value.copyWith(volume: v);
    _safeNotify();

    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('setVolume', <String, dynamic>{
          'playerId': _playerId,
          'volume': v,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.setVolume(v);
    } catch (_) {}
  }

  Future<void> setLooping(bool looping) async {
    if (_isDisposed) return;
    _value = _value.copyWith(isLooping: looping);
    _safeNotify();

    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('setLooping', <String, dynamic>{
          'playerId': _playerId,
          'looping': looping,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.setLooping(looping);
    } catch (_) {}
  }

  Future<void> setPlaybackSpeed(double speed) async {
    if (_isDisposed) return;
    final s = speed.clamp(0.25, 4.0);
    _value = _value.copyWith(playbackSpeed: s);
    _safeNotify();

    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('setPlaybackSpeed', <String, dynamic>{
          'playerId': _playerId,
          'speed': s,
        });
      } catch (_) {}
      return;
    }
    try {
      await _fallbackController?.setPlaybackSpeed(s);
    } catch (_) {}
  }

  /// Enables or disables the hardware video track without tearing down or
  /// re-buffering the underlying ExoPlayer instance.
  Future<void> setVideoEnabled(bool enabled) async {
    if (_isDisposed) return;
    _videoEnabled = enabled;
    _safeNotify();

    if (_customOnSetVideoEnabled != null) {
      await _customOnSetVideoEnabled(enabled);
      return;
    }
    if (_usesNativeAndroid && _playerId != null) {
      try {
        await _channel.invokeMethod<void>('setVideoEnabled', <String, dynamic>{
          'playerId': _playerId,
          'enabled': enabled,
        });
      } catch (_) {}
    }
  }

  Widget buildTextureWidget() {
    if (_usesNativeAndroid) {
      final tid = _textureId;
      if (tid == null) return const SizedBox.shrink();
      final normRot = ((_value.rotationDegrees % 360) + 360) % 360;
      final turns = (normRot ~/ 90) % 4;
      final tex = Texture(textureId: tid);
      return turns == 0 ? tex : RotatedBox(quarterTurns: turns, child: tex);
    }

    final fb = _fallbackController;
    if (fb != null) {
      return vp.VideoPlayer(fb);
    }
    return const SizedBox.shrink();
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;

    final initCompleter = _initCompleter;
    _initCompleter = null;
    if (initCompleter != null && !initCompleter.isCompleted) {
      initCompleter.completeError(
        StateError('SmartVideoController disposed before ready'),
      );
    }
    if (!_value.isInitialized && _usedCachedRedirect) {
      // If caller disposed us on timeout before reaching ready, clear cached
      // redirect so the retry goes straight back to the original archive.org URL.
      RedirectUrlCache().invalidateIfMatches(
        dataSource,
        _effectiveNetworkSource ?? '',
      );
    }

    final sub = _eventSub;
    _eventSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }

    final pid = _playerId;
    _playerId = null;
    _textureId = null;

    if (_customOnDispose != null) {
      _customOnDispose();
    }

    final fb = _fallbackController;
    _fallbackController = null;
    if (fb != null) {
      fb.removeListener(_onFallbackUpdate);
      unawaited(fb.dispose().catchError((_) {}));
    }

    if (pid != null && _usesNativeAndroid) {
      unawaited(
        _channel
            .invokeMethod<void>('dispose', <String, dynamic>{'playerId': pid})
            .catchError((_) {}),
      );
    }

    super.dispose();
  }
}
