// lib/screens/radio/services/audio_player_factory.dart

import 'package:just_audio/just_audio.dart';

/// مصنع مشترك لضبط مخزون التشغيل المؤقت (ExoPlayer / AVPlayer)
/// لتحقيق بدء سريع جداً وتلافي التقطيع عند تذبذب خوادم archive.org.
class AudioPlayerFactory {
  AudioPlayerFactory._();

  static const AudioLoadConfiguration defaultLoadConfiguration =
      AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 30),
      maxBufferDuration: Duration(seconds: 90),
      bufferForPlaybackDuration: Duration(milliseconds: 1500),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 3000),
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
