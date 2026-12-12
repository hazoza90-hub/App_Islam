// lib/screens/radio/services/audio_player_factory.dart

import 'package:just_audio/just_audio.dart';

/// مصنع مشترك لضبط مخزون التشغيل المؤقت (ExoPlayer / AVPlayer)
/// لبث الصوتيات قطعة بقطعة (rolling streaming window) ببدء فوري خلال 250ms.
class AudioPlayerFactory {
  AudioPlayerFactory._();

  static const AudioLoadConfiguration defaultLoadConfiguration =
      AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 5),
      maxBufferDuration: Duration(seconds: 15),
      bufferForPlaybackDuration: Duration(milliseconds: 250),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1200),
      backBufferDuration: Duration(seconds: 10),
      prioritizeTimeOverSizeThresholds: false,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(seconds: 10),
    ),
  );

  static AudioPlayer createPlayer() =>
      AudioPlayer(audioLoadConfiguration: defaultLoadConfiguration);
}
