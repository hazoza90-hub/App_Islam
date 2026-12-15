// lib/screens/radio/video/services/smart_video_controller.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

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
        other.isLooping == isLooping;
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
  );
}

/// متحكم فيديو موحّد مبني على `media_kit` + `media_kit_video` (libmpv)
/// مع تخزين مؤقت منضبط قطعة بقطعة (12s / 4MiB وهامش 5s عند الإيقاف المؤقت)
/// وإغلاق فوري للاتصال عند `dispose()`.
class SmartVideoController extends ChangeNotifier {
  static const int _playerBufferBytes = 4 * 1024 * 1024;

  static const Map<String, String> _initialMpvProperties = <String, String>{
    'cache': 'yes',
    'cache-secs': '12',
    'demuxer-readahead-secs': '12',
    'demuxer-max-bytes': '4MiB',
    'demuxer-max-back-bytes': '2MiB',
    'cache-pause': 'yes',
    'cache-pause-wait': '1',
    'network-timeout': '15',
    'hwdec': 'auto-safe',
  };

  static const List<String> _fatalErrorPatterns = <String>[
    'failed to open',
    'could not open',
    'cannot open',
    'failed to recognize file format',
    'unrecognized file format',
    'no video or audio streams',
    'loading failed',
    'http error',
    '403',
    '404',
    '410',
    '500',
    '502',
    '503',
    'connection refused',
    'connection reset',
    'no route to host',
    'timed out',
    'timeout',
    'network is unreachable',
    'name or service not known',
    'unable to resolve host',
  ];

  @visibleForTesting
  static bool isFatalMediaKitError(String message) {
    final lower = message.toLowerCase();
    for (final pattern in _fatalErrorPatterns) {
      if (lower.contains(pattern)) {
        return true;
      }
    }
    return false;
  }

  final String dataSource;
  final bool isNetwork;
  final Map<String, String> httpHeaders;

  final Future<void> Function()? _customOnInitialize;
  final VoidCallback? _customOnDispose;

  SmartVideoValue _value;
  Player? _player;
  VideoController? _videoController;
  Completer<void>? _initCompleter;
  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];
  int _knownWidth = 0;
  int _knownHeight = 0;
  bool _isDisposed = false;

  SmartVideoValue get value => _value;
  bool get isDisposed => _isDisposed;
  int? get textureId => _videoController?.id.value;

  SmartVideoController.networkUrl(
    Uri uri, {
    this.httpHeaders = const {},
    bool autoLoop = false,
  }) : dataSource = uri.toString(),
       isNetwork = true,
       _customOnInitialize = null,
       _customOnDispose = null,
       _value = SmartVideoValue(isLooping: autoLoop);

  SmartVideoController.file(File file, {bool autoLoop = false})
    : dataSource = file.path,
      isNetwork = false,
      httpHeaders = const {},
      _customOnInitialize = null,
      _customOnDispose = null,
      _value = SmartVideoValue(isLooping: autoLoop);

  @visibleForTesting
  SmartVideoController.testDelegate({
    required String source,
    this.isNetwork = true,
    Future<void> Function()? onInitialize,
    VoidCallback? onDispose,
    bool autoLoop = false,
  }) : dataSource = source,
       httpHeaders = const {},
       _customOnInitialize = onInitialize,
       _customOnDispose = onDispose,
       _value = SmartVideoValue(isLooping: autoLoop);

  Future<void> initialize() async {
    if (_isDisposed) {
      throw StateError('SmartVideoController has already been disposed');
    }

    if (_customOnInitialize != null) {
      await _customOnInitialize();
      if (_isDisposed) {
        throw StateError('SmartVideoController disposed during initialize');
      }
      _value = _value.copyWith(isInitialized: true, clearErrorDescription: true);
      _safeNotify();
      return;
    }

    await _initializeMediaKit();
  }

  Future<void> _initializeMediaKit() async {
    final initCompleter = Completer<void>();
    _initCompleter = initCompleter;

    final player = Player(
      configuration: const PlayerConfiguration(bufferSize: _playerBufferBytes),
    );
    _player = player;
    _videoController = VideoController(player);

    _bindPlayerStreams(player);

    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        for (final entry in _initialMpvProperties.entries) {
          if (_isDisposed) {
            throw StateError('SmartVideoController disposed during configure');
          }
          await platform.setProperty(entry.key, entry.value);
        }
      }

      if (_isDisposed) {
        throw StateError('SmartVideoController disposed before open');
      }

      await player.open(
        Media(dataSource, httpHeaders: isNetwork ? httpHeaders : null),
        play: false,
      );

      if (_isDisposed) {
        throw StateError('SmartVideoController disposed during open');
      }

      if (_value.isLooping) {
        await player.setPlaylistMode(PlaylistMode.single);
      }

      // في حال كانت الأبعاد أو المدة قد وصلت بالفعل أثناء الفتح
      final stateDur = player.state.duration;
      final stateW = player.state.width ?? 0;
      final stateH = player.state.height ?? 0;
      if (stateDur > Duration.zero || (stateW > 0 && stateH > 0)) {
        final nextSize =
            (stateW > 0 && stateH > 0)
                ? Size(stateW.toDouble(), stateH.toDouble())
                : _value.size;
        _updateValue(
          _value.copyWith(
            isInitialized: true,
            clearErrorDescription: true,
            duration: stateDur > Duration.zero ? stateDur : _value.duration,
            size: nextSize,
          ),
        );
        _completeInitReady();
      }

      await initCompleter.future;
      if (_isDisposed) {
        throw StateError('SmartVideoController disposed before ready');
      }
    } catch (e) {
      if (!initCompleter.isCompleted) {
        initCompleter.completeError(e);
      }
      rethrow;
    }
  }

  void _bindPlayerStreams(Player player) {
    _subs.add(
      player.stream.playing.listen((playing) {
        if (_isDisposed) return;
        _updateValue(
          _value.copyWith(
            isPlaying: playing,
            hasError: playing ? false : _value.hasError,
            clearErrorDescription: playing,
          ),
        );
      }),
    );

    _subs.add(
      player.stream.buffering.listen((buffering) {
        if (_isDisposed) return;
        _updateValue(_value.copyWith(isBuffering: buffering));
      }),
    );

    _subs.add(
      player.stream.position.listen((position) {
        if (_isDisposed) return;
        _updateValue(_value.copyWith(position: position));
      }),
    );

    _subs.add(
      player.stream.duration.listen((duration) {
        if (_isDisposed) return;
        final readyNow = duration > Duration.zero;
        _updateValue(
          _value.copyWith(
            duration: duration,
            isInitialized: readyNow || _value.isInitialized,
            hasError: readyNow ? false : _value.hasError,
            clearErrorDescription: readyNow,
          ),
        );
        if (readyNow) {
          _completeInitReady();
        }
      }),
    );

    _subs.add(
      player.stream.buffer.listen((bufferedEnd) {
        if (_isDisposed) return;
        _updateValue(_value.copyWith(bufferedEnd: bufferedEnd));
      }),
    );

    _subs.add(
      player.stream.width.listen((w) {
        if (_isDisposed) return;
        _knownWidth = w ?? 0;
        _syncDimensions();
      }),
    );

    _subs.add(
      player.stream.height.listen((h) {
        if (_isDisposed) return;
        _knownHeight = h ?? 0;
        _syncDimensions();
      }),
    );

    _subs.add(
      player.stream.completed.listen((completed) {
        if (_isDisposed || !completed) return;
        if (!_value.isLooping) {
          _updateValue(
            _value.copyWith(
              isPlaying: false,
              isBuffering: false,
              position:
                  _value.duration > Duration.zero
                      ? _value.duration
                      : _value.position,
            ),
          );
        }
      }),
    );

    _subs.add(
      player.stream.error.listen((error) {
        if (_isDisposed) return;
        final message = error.trim();
        if (message.isEmpty) return;
        debugPrint('⚠️ media_kit error: $message');

        if (!isFatalMediaKitError(message)) {
          return;
        }

        if (_value.isInitialized &&
            (player.state.playing || _value.isPlaying)) {
          return;
        }

        _updateValue(
          _value.copyWith(
            hasError: true,
            isBuffering: false,
            errorDescription: message,
          ),
        );
        final completer = _initCompleter;
        if (completer != null && !completer.isCompleted) {
          completer.completeError(Exception(message));
        }
      }),
    );
  }

  void _syncDimensions() {
    if (_knownWidth <= 0 || _knownHeight <= 0) return;
    _updateValue(
      _value.copyWith(
        isInitialized: true,
        hasError: false,
        clearErrorDescription: true,
        size: Size(_knownWidth.toDouble(), _knownHeight.toDouble()),
      ),
    );
    _completeInitReady();
  }

  void _completeInitReady() {
    final completer = _initCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void _updateValue(SmartVideoValue next) {
    if (_isDisposed || next == _value) return;
    _value = next;
    _safeNotify();
  }

  Future<void> _setNativeBufferSeconds(int seconds) async {
    final platform = _player?.platform;
    if (platform is NativePlayer && !_isDisposed) {
      final value = seconds.toString();
      try {
        await platform.setProperty('cache-secs', value);
        await platform.setProperty('demuxer-readahead-secs', value);
      } catch (_) {}
    }
  }

  Future<void> play() async {
    if (_isDisposed) return;
    await _setNativeBufferSeconds(12);
    if (_isDisposed) return;

    if (!_value.isLooping &&
        _value.duration > Duration.zero &&
        _value.position >= _value.duration - const Duration(milliseconds: 300)) {
      await seekTo(Duration.zero);
      if (_isDisposed) return;
    }

    _updateValue(_value.copyWith(isPlaying: true));
    try {
      await _player?.play();
    } catch (_) {}
  }

  Future<void> pause() async {
    if (_isDisposed) return;
    await _setNativeBufferSeconds(5);
    if (_isDisposed) return;

    _updateValue(_value.copyWith(isPlaying: false));
    try {
      await _player?.pause();
    } catch (_) {}
  }

  Future<void> seekTo(Duration position) async {
    if (_isDisposed) return;
    final clampedMs =
        _value.duration.inMilliseconds > 0
            ? position.inMilliseconds.clamp(0, _value.duration.inMilliseconds)
            : position.inMilliseconds.clamp(0, 0x7fffffff);
    final target = Duration(milliseconds: clampedMs);
    _updateValue(_value.copyWith(position: target));

    try {
      await _player?.seek(target);
    } catch (_) {}
  }

  Future<void> setVolume(double volume) async {
    if (_isDisposed) return;
    final v = volume.clamp(0.0, 1.0);
    _updateValue(_value.copyWith(volume: v));

    try {
      await _player?.setVolume((v * 100.0).clamp(0.0, 100.0));
    } catch (_) {}
  }

  Future<void> setLooping(bool looping) async {
    if (_isDisposed) return;
    _updateValue(_value.copyWith(isLooping: looping));

    try {
      await _player?.setPlaylistMode(
        looping ? PlaylistMode.single : PlaylistMode.none,
      );
    } catch (_) {}
  }

  Future<void> setPlaybackSpeed(double speed) async {
    if (_isDisposed) return;
    final s = speed.clamp(0.25, 4.0);
    _updateValue(_value.copyWith(playbackSpeed: s));

    try {
      await _player?.setRate(s);
    } catch (_) {}
  }

  Widget buildTextureWidget() {
    final vc = _videoController;
    if (vc == null) return const SizedBox.shrink();
    return Video(
      controller: vc,
      controls: NoVideoControls,
      fill: Colors.black,
      fit: BoxFit.contain,
    );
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

    for (final sub in _subs) {
      unawaited(sub.cancel().catchError((_) {}));
    }
    _subs.clear();

    if (_customOnDispose != null) {
      _customOnDispose();
    }

    final player = _player;
    _player = null;
    _videoController = null;
    if (player != null) {
      unawaited(
        player
            .stop()
            .catchError((_) {})
            .whenComplete(() => player.dispose().catchError((_) {})),
      );
    }

    super.dispose();
  }
}
