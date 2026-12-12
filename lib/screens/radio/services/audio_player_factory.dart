// lib/screens/radio/services/audio_player_factory.dart

import 'package:just_audio/just_audio.dart';

/// مصنع مشترك لضبط مخزون التشغيل المؤقت (ExoPlayer / AVPlayer)
/// لبداية سريعة خلال 1000ms مع بافر قوي ضد تذبذب خوادم archive.org.
class AudioPlayerFactory {
  AudioPlayerFactory._();

  static const AudioLoadConfiguration defaultLoadConfiguration =
      AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 25),
      maxBufferDuration: Duration(seconds: 60),
      bufferForPlaybackDuration: Duration(milliseconds: 1000),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 2500),
      backBufferDuration: Duration(seconds: 15),
      prioritizeTimeOverSizeThresholds: true,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(seconds: 30),
    ),
  );

  static AudioPlayer createPlayer() =>
      AudioPlayer(audioLoadConfiguration: defaultLoadConfiguration);
}
