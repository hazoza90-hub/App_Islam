// lib/screens/prayer/more/services/radio_services.dart

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../../radio/models/radio_station.dart';
import '../../../radio/services/Radio_Intillegence.dart';
import '../../../radio/services/audio_coordinator.dart';

/// Unified facade for the Prayer screen Quran Radio card.
/// All playback goes through [AudioCoordinator] / [RadioIntillegence] so
/// Home radio card, ModernBottomPlayer, GlobalRadioMiniBarOverlay, and the
/// lock-screen notification stay automatically synchronized.
class RadioService {
  static const int quranRadioStationId = RadioIntillegence.quranRadioStationId;

  // Pure HTTPS failover streams (AndroidManifest sets usesCleartextTraffic="false").
  static const List<String> radioStreamUrls = [
    'https://backup.qurango.net/radio/mahmoud_khalil_alhussary_warsh',
    'https://live.kwikmotion.com/sbrksaquranradiolive/ksaquranradio/chunks.m3u8',
    'https://radio.xecod.com/station/quran-cairo',
    'https://backup.qurango.net/radio/mahmoud_khalil_alhussary',
  ];

  static const Duration failoverTimeoutPerUrl = Duration(seconds: 6);

  static final IslamicRadioStation quranRadioStation = IslamicRadioStation(
    id: quranRadioStationId,
    name: 'إذاعة القرآن الكريم',
    nameEn: 'Holy Quran Radio',
    url: radioStreamUrls.first,
    category: 'بث مباشر',
    categoryEn: 'Live Broadcast',
    description: 'بث مباشر متواصل لإذاعة القرآن الكريم',
    descriptionEn: 'Continuous live broadcast of Holy Quran Radio',
    iconEmoji: '📻',
  );

  static final ValueNotifier<bool> isLoading = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> hasError = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> isPlaying = ValueNotifier<bool>(false);

  static bool _initialized = false;
  static VoidCallback? _coordinatorListener;

  static AudioPlayer get player => AudioCoordinator().onlineRadio.player;

  static bool get _isThisStationActive {
    final coordinator = AudioCoordinator();
    return coordinator.activePlayer == ActivePlayer.online &&
        coordinator.onlineRadio.currentStation?.id == quranRadioStationId;
  }

  static Future<void> initRadio() async {
    if (_initialized) return;
    _initialized = true;

    _coordinatorListener = _syncFromCoordinator;
    AudioCoordinator().addListener(_coordinatorListener!);
    _syncFromCoordinator();
  }

  static void _syncFromCoordinator() {
    if (!_isThisStationActive) {
      if (isLoading.value) isLoading.value = false;
      if (isPlaying.value) isPlaying.value = false;
      if (hasError.value) hasError.value = false;
      return;
    }
    final radio = AudioCoordinator().onlineRadio;
    final nextLoading = radio.isLoading || (radio.isBuffering && !radio.isPlaying && radio.error == null);
    final nextError = radio.error != null;
    final nextPlaying = radio.isPlaying;

    if (isLoading.value != nextLoading) isLoading.value = nextLoading;
    if (hasError.value != nextError) hasError.value = nextError;
    if (isPlaying.value != nextPlaying) isPlaying.value = nextPlaying;
  }

  static Future<void> stopRadio() async {
    if (_isThisStationActive) {
      await AudioCoordinator().stopAll();
    }
    isLoading.value = false;
    isPlaying.value = false;
    hasError.value = false;
  }

  static Future<void> toggleRadio() async {
    await initRadio();
    if (_isThisStationActive && (isPlaying.value || isLoading.value)) {
      await stopRadio();
      return;
    }

    hasError.value = false;
    isLoading.value = true;

    await AudioCoordinator().playLiveRadioWithFailover(
      station: quranRadioStation,
      urls: radioStreamUrls,
      perUrlTimeout: failoverTimeoutPerUrl,
    );
    _syncFromCoordinator();
  }

  /// Helper for testing failover logic deterministically without live HTTP calls.
  @visibleForTesting
  static Future<String?> selectFirstWorkingStream({
    required List<String> urls,
    required Future<void> Function(String url) tryConnect,
    Duration perUrlTimeout = failoverTimeoutPerUrl,
  }) async {
    for (final url in urls) {
      try {
        await tryConnect(url).timeout(perUrlTimeout);
        return url;
      } catch (_) {
        // Try next failover stream.
      }
    }
    return null;
  }

  static Future<void> dispose() async {
    final listener = _coordinatorListener;
    if (listener != null) {
      AudioCoordinator().removeListener(listener);
      _coordinatorListener = null;
    }
    _initialized = false;
  }
}
