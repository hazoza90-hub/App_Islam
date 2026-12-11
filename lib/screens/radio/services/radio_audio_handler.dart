// lib/screens/radio/services/radio_audio_handler.dart

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import 'audio_coordinator.dart';

class RadioAudioHandler extends BaseAudioHandler with SeekHandler {
  static RadioAudioHandler? _instance;
  static Future<RadioAudioHandler?>? _initFuture;

  RadioAudioHandler._();

  AudioCoordinator? _coordinator;
  bool _listenerAttached = false;
  DateTime _lastStateSync = DateTime.fromMillisecondsSinceEpoch(0);
  bool? _lastPlaying;
  AudioProcessingState? _lastProcessingState;
  bool? _lastCanGoNext;
  bool? _lastCanGoPrevious;
  double? _lastSpeed;

  static Future<RadioAudioHandler?> ensureInitialized() {
    if (_instance != null) return Future.value(_instance);
    if (_initFuture != null) return _initFuture!;
    _initFuture = _initInternal();
    return _initFuture!;
  }

  static Future<RadioAudioHandler?> _initInternal() async {
    try {
      final handler = await AudioService.init(
        builder: RadioAudioHandler._,
        config: const AudioServiceConfig(
          androidNotificationChannelId:
              'com.example.appislam.channel.radio_audio',
          androidNotificationChannelName: 'تشغيل الراديو والتلاوات',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
          androidNotificationIcon: 'mipmap/ic_launcher',
        ),
      );
      _instance = handler;
      return handler;
    } catch (e) {
      debugPrint('❌ RadioAudioHandler init error: $e');
      _initFuture = null;
      return null;
    }
  }

  void attachCoordinator(AudioCoordinator coordinator) {
    _coordinator = coordinator;
    if (!_listenerAttached) {
      _listenerAttached = true;
      coordinator.addListener(_onCoordinatorChanged);
    }
    syncFromCoordinator(coordinator);
  }

  void _onCoordinatorChanged() {
    final coordinator = _coordinator;
    if (coordinator != null) {
      syncFromCoordinator(coordinator);
    }
  }

  void syncFromCoordinator(AudioCoordinator coordinator) {
    final snapshot = coordinator.snapshot;
    if (coordinator.activePlayer == ActivePlayer.none ||
        !snapshot.hasActivePlayer) {
      if (playbackState.value.processingState != AudioProcessingState.idle ||
          playbackState.value.playing) {
        _lastPlaying = false;
        _lastProcessingState = AudioProcessingState.idle;
        _lastCanGoNext = false;
        _lastCanGoPrevious = false;
        _lastSpeed = coordinator.playbackSpeed;
        playbackState.add(
          playbackState.value.copyWith(
            controls: const [],
            systemActions: const {},
            androidCompactActionIndices: const [],
            processingState: AudioProcessingState.idle,
            playing: false,
            updatePosition: Duration.zero,
          ),
        );
      }
      return;
    }

    Uri? artUri;
    final imgUrl = snapshot.imageUrl;
    if (imgUrl != null && imgUrl.isNotEmpty && !imgUrl.contains('hozifa460')) {
      final parsed = Uri.tryParse(imgUrl);
      if (parsed != null &&
          (parsed.scheme == 'http' || parsed.scheme == 'https')) {
        artUri = parsed;
      }
    }

    final dur =
        coordinator.duration > Duration.zero ? coordinator.duration : null;
    final itemId = '${snapshot.sourceKey}:${snapshot.name}:${snapshot.subtitle}';
    final artist = snapshot.subtitle.isNotEmpty ? snapshot.subtitle : null;
    final prevItem = mediaItem.value;

    final itemChanged =
        prevItem == null ||
        prevItem.id != itemId ||
        prevItem.title != snapshot.name ||
        prevItem.artist != artist ||
        prevItem.duration != dur ||
        prevItem.artUri != artUri;

    if (itemChanged) {
      mediaItem.add(
        MediaItem(
          id: itemId,
          title: snapshot.name,
          artist: artist,
          duration: dur,
          artUri: artUri,
        ),
      );
    }

    final procState =
        snapshot.isBuffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready;
    final speed = coordinator.playbackSpeed;
    final now = DateTime.now();

    final stateChanged =
        itemChanged ||
        _lastPlaying != snapshot.isPlaying ||
        _lastProcessingState != procState ||
        _lastCanGoNext != snapshot.canGoNext ||
        _lastCanGoPrevious != snapshot.canGoPrevious ||
        _lastSpeed != speed;

    if (!stateChanged &&
        now.difference(_lastStateSync).inMilliseconds < 950) {
      return;
    }

    _lastStateSync = now;
    _lastPlaying = snapshot.isPlaying;
    _lastProcessingState = procState;
    _lastCanGoNext = snapshot.canGoNext;
    _lastCanGoPrevious = snapshot.canGoPrevious;
    _lastSpeed = speed;

    final controls = <MediaControl>[
      if (snapshot.canGoPrevious) MediaControl.skipToPrevious,
      snapshot.isPlaying ? MediaControl.pause : MediaControl.play,
      if (snapshot.canGoNext) MediaControl.skipToNext,
      MediaControl.stop,
    ];
    final compactCount = controls.length >= 3 ? 3 : controls.length;
    final compactIndices = List<int>.generate(compactCount, (i) => i);

    final systemActions = <MediaAction>{
      if (dur != null) MediaAction.seek,
      MediaAction.setSpeed,
    };

    playbackState.add(
      playbackState.value.copyWith(
        controls: controls,
        androidCompactActionIndices: compactIndices,
        systemActions: systemActions,
        processingState: procState,
        playing: snapshot.isPlaying,
        updatePosition: coordinator.position,
        speed: speed,
      ),
    );
  }

  @override
  Future<void> play() async {
    await (_coordinator ?? AudioCoordinator()).resumeActive();
  }

  @override
  Future<void> pause() async {
    await (_coordinator ?? AudioCoordinator()).pauseActive();
  }

  @override
  Future<void> stop() async {
    await (_coordinator ?? AudioCoordinator()).stopAll();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    await (_coordinator ?? AudioCoordinator()).playNext();
  }

  @override
  Future<void> skipToPrevious() async {
    await (_coordinator ?? AudioCoordinator()).playPrevious();
  }

  @override
  Future<void> seek(Duration position) async {
    await (_coordinator ?? AudioCoordinator()).seek(position);
  }

  @override
  Future<void> setSpeed(double speed) async {
    await (_coordinator ?? AudioCoordinator()).setSpeed(speed);
  }
}
