import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/channels/services/channels_prefetch_service.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/video/services/smart_video_controller.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_item_player_screen.dart';

void main() {
  tearDown(() {
    VideoCacheManager().resetForTesting();
    ChannelsPrefetchService.resetForTesting();
    VideoSizeService().resetForTesting();
  });

  group('Smart stall timeout & no destructive retry', () {
    test('keeps network init alive past stallTimeout while bytes arrive', () async {
      final manager = VideoCacheManager();
      var attempts = 0;
      late SmartVideoController activeController;

      manager.configureForTest(
        networkStallTimeout: const Duration(milliseconds: 250),
        networkMaxTimeout: const Duration(milliseconds: 1500),
        stallPollInterval: const Duration(milliseconds: 30),
        retryDelay: const Duration(milliseconds: 20),
        controllerFactory: (url, isNet) {
          attempts++;
          final readyCompleter = Completer<void>();
          activeController = SmartVideoController.testDelegate(
            source: url,
            isNetwork: isNet,
            onInitialize: () async {
              // Simulate steady 4.04 MB moov progress spanning ~450ms (> 250ms stallTimeout).
              for (int i = 1; i <= 10; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 45));
                activeController.applyNativeEventForTest({
                  'playerId': 1,
                  'isInitialized': false,
                  'bytesReceived': i * 100000,
                });
              }
              activeController.applyNativeEventForTest({
                'playerId': 1,
                'isInitialized': true,
                'durationMs': 10000,
                'bytesReceived': 1100000,
              });
              readyCompleter.complete();
            },
          );
          return activeController;
        },
      );

      final controller = await manager.ensureController(
        'https://archive.org/download/demo/long_moov.mp4',
      );
      expect(attempts, 1);
      expect(controller.value.isInitialized, isTrue);
      expect(controller.bytesReceived, 1100000);
    });

    test('stalls without retry from byte 0 once bytes already flowed', () async {
      final manager = VideoCacheManager();
      var attempts = 0;

      manager.configureForTest(
        networkStallTimeout: const Duration(milliseconds: 100),
        networkMaxTimeout: const Duration(milliseconds: 500),
        stallPollInterval: const Duration(milliseconds: 25),
        retryDelay: const Duration(milliseconds: 10),
        controllerFactory: (url, isNet) {
          attempts++;
          late SmartVideoController c;
          c = SmartVideoController.testDelegate(
            source: url,
            isNetwork: isNet,
            onInitialize: () async {
              c.applyNativeEventForTest({
                'playerId': 1,
                'isInitialized': false,
                'bytesReceived': 512000,
              });
              await Future<void>.delayed(const Duration(seconds: 2));
            },
          );
          return c;
        },
      );

      await expectLater(
        manager.ensureController('https://archive.org/download/demo/stall.mp4'),
        throwsA(isA<TimeoutException>()),
      );
      expect(attempts, 1);
    });

    test('retries once when init fails with zero bytes received', () async {
      final manager = VideoCacheManager();
      var attempts = 0;

      manager.configureForTest(
        networkStallTimeout: const Duration(milliseconds: 100),
        networkMaxTimeout: const Duration(milliseconds: 400),
        stallPollInterval: const Duration(milliseconds: 25),
        retryDelay: const Duration(milliseconds: 10),
        controllerFactory: (url, isNet) {
          attempts++;
          return SmartVideoController.testDelegate(
            source: url,
            isNetwork: isNet,
            onInitialize: () async {
              if (attempts == 1) {
                throw TimeoutException('zero bytes glitch');
              }
            },
          );
        },
      );

      final c = await manager.ensureController(
        'https://archive.org/download/demo/zero_bytes_retry.mp4',
      );
      expect(attempts, 2);
      expect(c.value.isInitialized, isTrue);
    });
  });

  group('Background media contention guards', () {
    test('ChannelsPrefetchService defers when paused for active media', () async {
      ChannelsPrefetchService.pauseForActiveMedia();
      await ChannelsPrefetchService.prefetchIfNeeded();
      expect(ChannelsPrefetchService.isPausedForMedia, isTrue);
      expect(ChannelsPrefetchService.hasDeferredRun, isTrue);
      ChannelsPrefetchService.resumeAfterMedia();
      expect(ChannelsPrefetchService.isPausedForMedia, isFalse);
    });

    test('VideoSizeService skips remote HEAD while paused for media', () async {
      final svc = VideoSizeService();
      svc.pauseForActiveMedia();
      final result = await svc.getSize('https://archive.org/download/demo/x.mp4');
      expect(result, isNull);
      expect(svc.isPausedForMedia, isTrue);
      svc.resumeAfterMedia();
      expect(svc.isPausedForMedia, isFalse);
    });
  });

  group('Shared ExoPlayer detection & videoEnabled toggle', () {
    test('usesSharedVideoAudioEngine matches identical remote non-YouTube URLs', () {
      const url = 'https://archive.org/download/demo/EP001.mp4';
      expect(
        RecItemPlayerScreen.usesSharedVideoAudioEngine(
          audioUrl: url,
          videoUrl: url,
          videoSource: VideoSource.direct,
          isLocal: false,
        ),
        isTrue,
      );
      // Different .mp3 + .mp4 stays on fast just_audio for audio tab.
      expect(
        RecItemPlayerScreen.usesSharedVideoAudioEngine(
          audioUrl: 'https://archive.org/download/demo/EP001.mp3',
          videoUrl: url,
          videoSource: VideoSource.direct,
          isLocal: false,
        ),
        isFalse,
      );
      // YouTube stays out of shared ExoPlayer.
      expect(
        RecItemPlayerScreen.usesSharedVideoAudioEngine(
          audioUrl: url,
          videoUrl: url,
          videoSource: VideoSource.youtube,
          isLocal: false,
        ),
        isFalse,
      );
      // Local files stay out of remote shared engine guard.
      expect(
        RecItemPlayerScreen.usesSharedVideoAudioEngine(
          audioUrl: url,
          videoUrl: url,
          videoSource: VideoSource.direct,
          isLocal: true,
        ),
        isFalse,
      );
    });

    test('SmartVideoController.setVideoEnabled forwards toggle cleanly', () async {
      final calls = <bool>[];
      final c = SmartVideoController.testDelegate(
        source: 'https://archive.org/download/demo/EP001.mp4',
        videoEnabled: false,
        onSetVideoEnabled: (enabled) async => calls.add(enabled),
      );
      expect(c.videoEnabled, isFalse);
      await c.setVideoEnabled(true);
      expect(c.videoEnabled, isTrue);
      await c.setVideoEnabled(false);
      expect(c.videoEnabled, isFalse);
      expect(calls, [true, false]);
      await c.dispose();
    });
  });
}
