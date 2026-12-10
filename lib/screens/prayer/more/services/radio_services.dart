import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../../radio/services/audio_coordinator.dart';

class RadioService {
  static final AudioPlayer player = AudioPlayer();

  // Pure HTTPS failover streams (AndroidManifest sets usesCleartextTraffic="false").
  static const List<String> radioStreamUrls = [
    'https://backup.qurango.net/radio/mahmoud_khalil_alhussary_warsh',
    'https://live.kwikmotion.com/sbrksaquranradiolive/ksaquranradio/chunks.m3u8',
    'https://radio.xecod.com/station/quran-cairo',
    'https://backup.qurango.net/radio/mahmoud_khalil_alhussary',
  ];

  static final ValueNotifier<bool> isLoading = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> hasError = ValueNotifier<bool>(false);

  static bool _initialized = false;
  static String? _activeUrl;
  static int _requestId = 0;
  static AudioSession? _audioSession;

  static StreamSubscription<void>? _noisySub;
  static StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  static StreamSubscription<PlayerState>? _playerStateSub;
  static StreamSubscription<PlaybackEvent>? _playbackEventSub;

  static Future<void> initRadio() async {
    if (_initialized) return;
    _initialized = true;

    final session = await AudioSession.instance;
    _audioSession = session;
    await session.configure(const AudioSessionConfiguration.music());

    _noisySub = session.becomingNoisyEventStream.listen((_) {
      if (player.playing || isLoading.value) {
        unawaited(stopRadio());
      }
    });

    _interruptionSub = session.interruptionEventStream.listen((event) {
      if (event.begin && (player.playing || isLoading.value)) {
        unawaited(stopRadio());
      }
    });

    _playerStateSub = player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.ready && state.playing) {
        isLoading.value = false;
        hasError.value = false;
      } else if (state.processingState == ProcessingState.idle &&
          !state.playing &&
          _activeUrl != null) {
        _activeUrl = null;
        isLoading.value = false;
      }
    });

    _playbackEventSub = player.playbackEventStream.listen(
      (_) {},
      onError: (Object error, StackTrace stack) {
        debugPrint('Radio playback error: $error');
        if (_activeUrl != null) {
          _activeUrl = null;
          isLoading.value = false;
          hasError.value = true;
        }
      },
    );
  }

  static Future<void> stopRadio() async {
    _requestId++;
    _activeUrl = null;
    isLoading.value = false;
    hasError.value = false;
    try {
      await player.stop();
    } catch (_) {}
  }

  static Future<void> toggleRadio() async {
    await initRadio();
    if (player.playing || isLoading.value) {
      await stopRadio();
      return;
    }

    final reqId = ++_requestId;
    hasError.value = false;
    isLoading.value = true;

    try {
      await AudioCoordinator()
          .stopAll(includeMiniRadio: false)
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    if (reqId != _requestId) return;

    try {
      final session = _audioSession ?? await AudioSession.instance;
      _audioSession = session;
      await session.setActive(true);
    } catch (_) {}

    if (reqId != _requestId) return;

    for (final url in radioStreamUrls) {
      if (reqId != _requestId) return;
      try {
        try {
          await player.stop();
        } catch (_) {}
        if (reqId != _requestId) return;

        await player.setUrl(url).timeout(const Duration(seconds: 8));
        if (reqId != _requestId) {
          try {
            await player.stop();
          } catch (_) {}
          return;
        }

        _activeUrl = url;
        isLoading.value = false;
        hasError.value = false;

        // Do not await player.play() on infinite live streams; it never resolves until stopped.
        unawaited(
          player.play().catchError((Object error) {
            debugPrint('Radio play error ($url): $error');
            if (reqId == _requestId) {
              _activeUrl = null;
              isLoading.value = false;
              hasError.value = true;
            }
          }),
        );
        return;
      } catch (error) {
        _activeUrl = null;
        debugPrint('Radio URL failed ($url): $error');
      }
    }

    if (reqId == _requestId) {
      _activeUrl = null;
      isLoading.value = false;
      hasError.value = true;
    }
  }

  static Future<void> dispose() async {
    await _noisySub?.cancel();
    await _interruptionSub?.cancel();
    await _playerStateSub?.cancel();
    await _playbackEventSub?.cancel();
    await player.dispose();
    hasError.dispose();
    isLoading.dispose();
  }
}
