// lib/screens/radio/services/audio_player_factory.dart

import 'package:just_audio/just_audio.dart';

enum AudioBufferProfile {
  /// مخصص للمحطات والـ MP3 المباشرة (quranicaudio, mp3quran, راديو حي): بداية فورية ~350ms
  fastMp3,

  /// مخصص لملفات archive.org وروابط .mp4/.m4v/.mkv/.webm الصوتية: بافر محكوم بحد أقصى 3 MB
  archiveSafe,
}

/// مصنع مشترك لضبط مخزون التشغيل المؤقت (ExoPlayer / AVPlayer) حسب مصدر الصوت.
class AudioPlayerFactory {
  AudioPlayerFactory._();

  static const int archiveSafeTargetBufferBytes = 3 * 1024 * 1024;

  static AudioBufferProfile profileForUrl(String url) {
    final lower = url.trim().toLowerCase();
    if (lower.isEmpty) return AudioBufferProfile.fastMp3;
    if (lower.contains('archive.org')) {
      return AudioBufferProfile.archiveSafe;
    }
    final path = Uri.tryParse(lower)?.path ?? lower;
    if (path.endsWith('.mp4') ||
        path.endsWith('.m4v') ||
        path.endsWith('.mkv') ||
        path.endsWith('.webm')) {
      return AudioBufferProfile.archiveSafe;
    }
    return AudioBufferProfile.fastMp3;
  }

  static const AudioLoadConfiguration fastMp3LoadConfiguration =
      AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 15),
      maxBufferDuration: Duration(seconds: 30),
      bufferForPlaybackDuration: Duration(milliseconds: 350),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1000),
      backBufferDuration: Duration(seconds: 10),
      prioritizeTimeOverSizeThresholds: true,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(seconds: 20),
    ),
  );

  static const AudioLoadConfiguration archiveSafeLoadConfiguration =
      AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 12),
      maxBufferDuration: Duration(seconds: 25),
      bufferForPlaybackDuration: Duration(milliseconds: 600),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1800),
      backBufferDuration: Duration(seconds: 10),
      targetBufferBytes: archiveSafeTargetBufferBytes,
      prioritizeTimeOverSizeThresholds: false,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(seconds: 20),
    ),
  );

  static AudioLoadConfiguration configurationForProfile(
    AudioBufferProfile profile,
  ) {
    switch (profile) {
      case AudioBufferProfile.archiveSafe:
        return archiveSafeLoadConfiguration;
      case AudioBufferProfile.fastMp3:
        return fastMp3LoadConfiguration;
    }
  }

  static AudioPlayer createFastMp3Player() =>
      AudioPlayer(audioLoadConfiguration: fastMp3LoadConfiguration);

  static AudioPlayer createArchiveSafePlayer() =>
      AudioPlayer(audioLoadConfiguration: archiveSafeLoadConfiguration);

  static AudioPlayer createPlayer({
    AudioBufferProfile profile = AudioBufferProfile.fastMp3,
  }) =>
      AudioPlayer(audioLoadConfiguration: configurationForProfile(profile));
}
