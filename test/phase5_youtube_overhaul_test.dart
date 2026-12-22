import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';

void main() {
  setUp(() {
    YouTubePlayerSession().resetForTesting();
    YouTubePlayerSession().configureForTest(testMode: true);
    YoutubeService.resetSyncFlagsForTesting();
  });

  tearDown(() {
    YouTubePlayerSession().resetForTesting();
    YoutubeService.resetSyncFlagsForTesting();
  });

  group('Phase 2 YouTube overhaul', () {
    test('classifies error codes accurately (embedBlocked vs notFound vs network)', () {
      expect(
        YouTubePlayerSession.classifyErrorCode(101),
        YouTubeErrorKind.embedBlocked,
      );
      expect(
        YouTubePlayerSession.classifyErrorCode(150),
        YouTubeErrorKind.embedBlocked,
      );
      expect(
        YouTubePlayerSession.classifyErrorCode(100),
        YouTubeErrorKind.notFound,
      );
      expect(
        YouTubePlayerSession.classifyErrorCode(2),
        YouTubeErrorKind.invalidId,
      );
      expect(
        YouTubePlayerSession.classifyErrorCode(-1),
        YouTubeErrorKind.networkOrTimeout,
      );
      expect(
        YouTubePlayerSession.classifyErrorCode(5),
        YouTubeErrorKind.networkOrTimeout,
      );
    });

    test('500ms tick updates tickNotifier WITHOUT firing session notifyListeners', () async {
      final session = YouTubePlayerSession();
      await session.open(
        url: 'https://www.youtube.com/watch?v=tickTest001',
        title: 'Tick Test',
        subtitle: 'Channel',
        primary: const Color(0xFF123C33),
      );
      session.simulateReadyForTest(duration: 180);

      var sessionNotifications = 0;
      var tickNotifications = 0;
      session.addListener(() => sessionNotifications++);
      session.tickNotifier.addListener(() => tickNotifications++);

      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'tick',
        'state': 1,
        'currentTime': 12.5,
        'duration': 180.0,
        'loadedFraction': 0.35,
      });

      expect(sessionNotifications, 0);
      expect(tickNotifications, 1);
      expect(session.currentSeconds, 12.5);
      expect(session.bufferedFraction, closeTo(0.35, 0.0001));
      expect(session.tickNotifier.value.bufferedSeconds, closeTo(63.0, 0.01));

      // State transition (playing -> paused) DOES notify session listeners.
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'tick',
        'state': 2,
        'currentTime': 13.0,
        'duration': 180.0,
        'loadedFraction': 0.35,
      });
      expect(sessionNotifications, 1);
    });

    test('resetForTesting clears bufferedFraction, errorKind, and channel metadata', () async {
      final session = YouTubePlayerSession();
      await session.open(
        url: 'https://www.youtube.com/watch?v=resetTest01',
        title: 'Reset',
        subtitle: 'Ch',
        primary: const Color(0xFF123C33),
        isChannelVideo: true,
        channelId: 'UC123',
        viewCount: '999',
      );
      session.simulateReadyForTest(duration: 100);
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'tick',
        'state': 1,
        'currentTime': 25.0,
        'duration': 100.0,
        'loadedFraction': 0.8,
      });
      session.simulateErrorForTest(code: 101);
      expect(session.errorKind, YouTubeErrorKind.embedBlocked);
      expect(session.isChannelVideo, isTrue);

      session.resetForTesting();
      expect(session.bufferedFraction, 0.0);
      expect(session.errorKind, YouTubeErrorKind.none);
      expect(session.errorCode, isNull);
      expect(session.isChannelVideo, isFalse);
      expect(session.channelId, isEmpty);
      expect(session.tickNotifier.value.currentSeconds, 0.0);
    });

    test('buildPlayerHtml includes start offset when resuming playback', () {
      final html = YouTubePlayerSession().buildPlayerHtmlForTest(
        'resumeVid01',
        startSeconds: 87,
      );
      expect(html, contains('start: 87'));
    });

    test('YoutubeService circuit breaker trips after 2 consecutive failures', () {
      expect(
        YoutubeService.shouldTripCircuitBreaker(consecutiveFailures: 0),
        isFalse,
      );
      expect(
        YoutubeService.shouldTripCircuitBreaker(consecutiveFailures: 1),
        isFalse,
      );
      expect(
        YoutubeService.shouldTripCircuitBreaker(consecutiveFailures: 2),
        isTrue,
      );
      YoutubeService.pauseBackgroundSync();
      expect(YoutubeService.isPausedForMedia, isTrue);
      YoutubeService.resumeBackgroundSync();
      expect(YoutubeService.isPausedForMedia, isFalse);
      YoutubeService.setAppInBackground(true);
      expect(YoutubeService.isAppInBackground, isTrue);
    });

    test('readyTimeoutDuration is 18 seconds', () {
      expect(
        YouTubePlayerSession.readyTimeoutDuration,
        const Duration(seconds: 18),
      );
    });
  });
}
