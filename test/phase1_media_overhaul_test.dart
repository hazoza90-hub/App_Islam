import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/prayer/more/services/radio_services.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/surah_player_screen.dart';
import 'package:islamic_app/screens/radio/video/audio_video_swiper.dart';
import 'package:islamic_app/screens/radio/video/services/direct_video_player_session.dart';
import 'package:islamic_app/screens/radio/video/services/smart_video_controller.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/widgets/global_direct_video_overlay.dart';
import 'package:islamic_app/screens/radio/video/widgets/video_page_widget.dart';
import 'package:islamic_app/screens/radio/widgets/global_radio_mini_bar.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/duration_cache_service.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/sp_progress_bar.dart';
import 'package:provider/provider.dart';

Widget _wrapLocalized(Widget child, {GlobalKey<NavigatorState>? navKey}) {
  return MaterialApp(
    navigatorKey: navKey,
    locale: const Locale('ar'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: child,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('DirectVideoPlayerSession ownership & single-active-player', () {
    setUp(() {
      DirectVideoPlayerSession().resetForTesting();
      DirectVideoPlayerSession().configureForTest(testMode: true);
    });

    tearDown(() {
      DirectVideoPlayerSession().resetForTesting();
    });

    test(
      'RecItemPlayer minimize -> takePayloadForExpand preserves live controller without dispose or paired-audio cleanup',
      () async {
        int disposeCount = 0;
        int pairedAudioStops = 0;
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/test/rec.mp4',
          onDispose: () => disposeCount++,
        );
        await c.initialize();

        final recItem = RecitationItem(
          title: 'سورة الرحمن',
          subtitle: 'المنشاوي',
          emoji: '🎥',
          audioUrl: 'https://example.com/rahman.mp3',
          videoUrl: 'https://archive.org/download/test/rec.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        const subItem = RecitationSubItem(
          title: 'سورة الرحمن',
          subtitle: 'المنشاوي',
          emoji: '🎥',
          audioUrl: 'https://example.com/rahman.mp3',
          videoUrl: 'https://archive.org/download/test/rec.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        const station = IslamicRadioStation(
          id: 500,
          name: 'المنشاوي',
          nameEn: 'Minshawi',
          url: 'https://example.com/rahman.mp3',
          category: 'تلاوات',
          categoryEn: 'Recitations',
          description: '',
          descriptionEn: '',
          iconEmoji: '🎙️',
        );

        final session = DirectVideoPlayerSession();
        session.minimizeFromRecItem(
          controller: c,
          item: subItem,
          recItem: recItem,
          station: station,
          primary: const Color(0xFF123C33),
          isLocal: false,
          fromPlaylist: false,
          onCloseCleanup: () => pairedAudioStops++,
        );

        expect(session.isActive, isTrue);
        expect(session.sourceType, DirectVideoSourceType.recItemVideo);

        final payload = session.takePayloadForExpand();
        expect(payload, isNotNull);
        expect(identical(payload!.controller, c), isTrue);
        expect(payload.recItem, recItem);
        expect(payload.station, station);
        expect(session.isActive, isFalse);
        expect(disposeCount, 0);
        expect(pairedAudioStops, 0);

        await c.dispose();
        expect(disposeCount, 1);
      },
    );

    test(
      'closing mini-player via X disposes video controller AND runs paired audio cleanup',
      () async {
        int disposeCount = 0;
        int pairedAudioStops = 0;
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/test/rec2.mp4',
          onDispose: () => disposeCount++,
        );
        await c.initialize();

        final recItem = RecitationItem(
          title: 'سورة يس',
          subtitle: 'عبدالباسط',
          emoji: '🎥',
          audioUrl: 'https://example.com/yaseen.mp3',
          videoUrl: 'https://archive.org/download/test/rec2.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        const subItem = RecitationSubItem(
          title: 'سورة يس',
          subtitle: 'عبدالباسط',
          emoji: '🎥',
          audioUrl: 'https://example.com/yaseen.mp3',
          videoUrl: 'https://archive.org/download/test/rec2.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        const station = IslamicRadioStation(
          id: 501,
          name: 'عبدالباسط',
          nameEn: 'Abdul Basit',
          url: 'https://example.com/yaseen.mp3',
          category: 'تلاوات',
          categoryEn: 'Recitations',
          description: '',
          descriptionEn: '',
          iconEmoji: '🎙️',
        );

        final session = DirectVideoPlayerSession();
        session.minimizeFromRecItem(
          controller: c,
          item: subItem,
          recItem: recItem,
          station: station,
          primary: const Color(0xFF123C33),
          isLocal: false,
          fromPlaylist: false,
          onCloseCleanup: () => pairedAudioStops++,
        );

        await session.close(clearPairedAudio: true);
        expect(session.isActive, isFalse);
        expect(disposeCount, 1);
        expect(pairedAudioStops, 1);
      },
    );

    test(
      'VideoFeed minimize preserves exact playlist, index, categoryTitle, and live controller',
      () async {
        int disposeCount = 0;
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/feed/v2.mp4',
          onDispose: () => disposeCount++,
        );
        await c.initialize();

        const playlist = [
          RecitationSubItem(
            title: 'فيديو 1',
            subtitle: 'قناة',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/feed/v1.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          RecitationSubItem(
            title: 'فيديو 2',
            subtitle: 'قناة',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/feed/v2.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
        ];

        final session = DirectVideoPlayerSession();
        session.minimizeFromVideoFeed(
          controller: c,
          videos: playlist,
          currentIndex: 1,
          categoryTitle: 'مقاطع مختارة',
          primary: const Color(0xFF006064),
        );

        expect(session.feedVideos.length, 2);
        expect(session.feedIndex, 1);
        expect(session.feedCategoryTitle, 'مقاطع مختارة');

        final payload = session.takePayloadForExpand();
        expect(payload, isNotNull);
        expect(payload!.sourceType, DirectVideoSourceType.videoFeed);
        expect(payload.feedVideos.length, 2);
        expect(payload.feedIndex, 1);
        expect(payload.feedCategoryTitle, 'مقاطع مختارة');
        expect(identical(payload.controller, c), isTrue);
        expect(disposeCount, 0);

        await c.dispose();
        expect(disposeCount, 1);
      },
    );

    test(
      'replacing an active mini-player disposes previous controller and runs previous cleanup',
      () async {
        int firstDispose = 0;
        int firstCleanup = 0;
        int secondDispose = 0;

        final c1 = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/a/1.mp4',
          onDispose: () => firstDispose++,
        );
        final c2 = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/a/2.mp4',
          onDispose: () => secondDispose++,
        );
        await c1.initialize();
        await c2.initialize();

        const item1 = RecitationSubItem(
          title: 'أول',
          subtitle: '',
          emoji: '🎥',
          audioUrl: 'https://example.com/1.mp3',
          videoUrl: 'https://archive.org/download/a/1.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        final recItem1 = RecitationItem(
          title: 'أول',
          subtitle: '',
          emoji: '🎥',
          audioUrl: 'https://example.com/1.mp3',
          videoUrl: 'https://archive.org/download/a/1.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.both,
        );
        const station1 = IslamicRadioStation(
          id: 502,
          name: 'قارئ',
          nameEn: 'Reciter',
          url: 'https://example.com/1.mp3',
          category: '',
          categoryEn: '',
          description: '',
          descriptionEn: '',
          iconEmoji: '🎙️',
        );
        const item2 = RecitationSubItem(
          title: 'ثانٍ',
          subtitle: '',
          emoji: '🎥',
          audioUrl: '',
          videoUrl: 'https://archive.org/download/a/2.mp4',
          videoSource: VideoSource.direct,
          mediaType: MediaType.video,
        );

        final session = DirectVideoPlayerSession();
        session.minimizeFromRecItem(
          controller: c1,
          item: item1,
          recItem: recItem1,
          station: station1,
          primary: const Color(0xFF123C33),
          isLocal: false,
          fromPlaylist: false,
          onCloseCleanup: () => firstCleanup++,
        );

        session.minimizeFromVideoPlayer(
          controller: c2,
          item: item2,
          primary: const Color(0xFF123C33),
        );

        expect(firstDispose, 1);
        expect(firstCleanup, 1);
        expect(secondDispose, 0);
        expect(identical(session.controller, c2), isTrue);

        // close(clearPairedAudio: false) disposes without error
        await session.close(clearPairedAudio: false);
        expect(secondDispose, 1);
      },
    );

    test(
      'suppresses session notifyListeners on position/buffered ticks and notifies on playback state changes',
      () async {
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/a/ticks.mp4',
        );
        await c.initialize();
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': false,
          'positionMs': 1000,
          'bufferedPositionMs': 5000,
          'durationMs': 60000,
        });

        final session = DirectVideoPlayerSession();
        int notifications = 0;
        void listener() => notifications++;
        session.addListener(listener);
        addTearDown(() => session.removeListener(listener));

        session.minimizeFromVideoPlayer(
          controller: c,
          item: const RecitationSubItem(
            title: 'اختبار التحديثات',
            subtitle: '',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/a/ticks.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        expect(notifications, 1);

        // Position & buffer-only updates must NOT trigger outer shell notifications
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': false,
          'positionMs': 4000,
          'bufferedPositionMs': 12000,
          'durationMs': 60000,
        });
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': false,
          'positionMs': 8000,
          'bufferedPositionMs': 20000,
          'durationMs': 60000,
        });
        expect(notifications, 1);

        // Buffering / playing / error changes MUST notify
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': true,
          'positionMs': 8000,
          'bufferedPositionMs': 20000,
          'durationMs': 60000,
        });
        expect(notifications, 2);

        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': false,
          'isBuffering': true,
          'positionMs': 8000,
          'bufferedPositionMs': 20000,
          'durationMs': 60000,
        });
        expect(notifications, 3);

        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': false,
          'isBuffering': false,
          'hasError': true,
          'errorMessage': 'network error',
          'positionMs': 8000,
          'bufferedPositionMs': 20000,
          'durationMs': 60000,
        });
        expect(notifications, 4);

        await session.close(clearPairedAudio: false);
      },
    );

    test(
      'close(clearPairedAudio: false) and closeIfActive keep DurationCacheService probes paused, while explicit X resumes them',
      () async {
        final durationCache = DurationCacheService();
        durationCache.resetForTesting();
        addTearDown(durationCache.resetForTesting);

        final session = DirectVideoPlayerSession();
        session.configureForTest(testMode: false);

        final c1 = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/p/1.mp4',
        );
        await c1.initialize();
        session.minimizeFromVideoPlayer(
          controller: c1,
          item: const RecitationSubItem(
            title: 'فيديو 1',
            subtitle: '',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/p/1.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        expect(durationCache.areProbesPaused, isTrue);

        await session.close(clearPairedAudio: false);
        expect(durationCache.areProbesPaused, isTrue);

        final c2 = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/p/2.mp4',
        );
        await c2.initialize();
        session.minimizeFromVideoPlayer(
          controller: c2,
          item: const RecitationSubItem(
            title: 'فيديو 2',
            subtitle: '',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/p/2.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        session.closeIfActive(clearPairedAudio: true);
        await Future<void>.delayed(Duration.zero);
        expect(durationCache.areProbesPaused, isTrue);

        final c3 = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/p/3.mp4',
        );
        await c3.initialize();
        session.minimizeFromVideoPlayer(
          controller: c3,
          item: const RecitationSubItem(
            title: 'فيديو 3',
            subtitle: '',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/p/3.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        await session.close(clearPairedAudio: true);
        expect(durationCache.areProbesPaused, isFalse);
      },
    );
  });

  group('GlobalDirectVideoOverlay widget test', () {
    setUp(() {
      DirectVideoPlayerSession().resetForTesting();
      DirectVideoPlayerSession().configureForTest(testMode: true);
    });

    tearDown(() {
      DirectVideoPlayerSession().resetForTesting();
    });

    testWidgets(
      'renders floating PiP card with buffering indicator, 3-layer progress, and >=36x36 hit targets',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        int disposeCount = 0;
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/pip/clip.mp4',
          onDispose: () => disposeCount++,
        );
        await c.initialize();
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': false,
          'isBuffering': true,
          'positionMs': 20000,
          'bufferedPositionMs': 60000,
          'durationMs': 100000,
          'videoWidth': 1280,
          'videoHeight': 720,
        });

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: DirectVideoPlayerSession(),
            child: _wrapLocalized(
              GlobalDirectVideoOverlay(
                navigatorKey: navKey,
                child: const Scaffold(body: Center(child: Text('HOME'))),
              ),
              navKey: navKey,
            ),
          ),
        );

        DirectVideoPlayerSession().minimizeFromVideoPlayer(
          controller: c,
          item: const RecitationSubItem(
            title: 'تلاوة مرئية',
            subtitle: 'قناة القرآن',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/pip/clip.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('direct_video_mini_slot')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('direct_video_mini_progress')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        final expandSize = tester.getSize(
          find.byKey(const ValueKey('direct_video_mini_expand')),
        );
        final closeSize = tester.getSize(
          find.byKey(const ValueKey('direct_video_mini_close')),
        );
        expect(expandSize.width, greaterThanOrEqualTo(36));
        expect(expandSize.height, greaterThanOrEqualTo(36));
        expect(closeSize.width, greaterThanOrEqualTo(36));
        expect(closeSize.height, greaterThanOrEqualTo(36));

        // Tapping X disposes controller and hides overlay
        await tester.tap(find.byKey(const ValueKey('direct_video_mini_close')));
        await tester.pump();
        expect(disposeCount, 1);
        expect(
          find.byKey(const ValueKey('direct_video_mini_slot')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'updates mini-player AspectRatio when video dimensions arrive after minimizing',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/pip/late_dims.mp4',
        );
        await c.initialize();

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: DirectVideoPlayerSession(),
            child: _wrapLocalized(
              GlobalDirectVideoOverlay(
                navigatorKey: navKey,
                child: const Scaffold(body: Center(child: Text('HOME'))),
              ),
              navKey: navKey,
            ),
          ),
        );

        DirectVideoPlayerSession().minimizeFromVideoPlayer(
          controller: c,
          item: const RecitationSubItem(
            title: 'مقطع بأبعاد متأخرة',
            subtitle: '',
            emoji: '🎥',
            audioUrl: '',
            videoUrl: 'https://archive.org/download/pip/late_dims.mp4',
            videoSource: VideoSource.direct,
            mediaType: MediaType.video,
          ),
          primary: const Color(0xFF123C33),
        );
        await tester.pump();

        expect(
          tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio,
          closeTo(16 / 9, 0.01),
        );

        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': false,
          'videoWidth': 720,
          'videoHeight': 1280,
          'positionMs': 1000,
          'durationMs': 60000,
        });
        await tester.pump();

        expect(
          tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio,
          closeTo(9 / 16, 0.01),
        );

        await DirectVideoPlayerSession().close(clearPairedAudio: false);
      },
    );
  });

  group('AudioVideoSwiper & VideoPageWidget regressions', () {
    test('shouldSeekForDelta only seeks when drift exceeds 1500ms', () {
      expect(
        AudioVideoSwiper.shouldSeekForDelta(
          const Duration(seconds: 10),
          const Duration(milliseconds: 11200),
        ),
        isFalse,
      );
      expect(
        AudioVideoSwiper.shouldSeekForDelta(
          const Duration(seconds: 10),
          const Duration(milliseconds: 11500),
        ),
        isFalse,
      );
      expect(
        AudioVideoSwiper.shouldSeekForDelta(
          const Duration(seconds: 10),
          const Duration(milliseconds: 11600),
        ),
        isTrue,
      );
    });

    testWidgets(
      'VideoPageWidget respects user pause across rebuilds and shows buffering spinner even when controls are hidden',
      (tester) async {
        int playCalls = 0;
        final c = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/vp/clip.mp4',
          onPlay: () async => playCalls++,
        );
        await c.initialize();
        await c.pause(userInitiated: true);
        c.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': false,
          'isBuffering': true,
          'positionMs': 5000,
          'bufferedPositionMs': 15000,
          'durationMs': 60000,
        });

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: VideoDownloadService(),
            child: _wrapLocalized(
              Scaffold(
                body: VideoPageWidget(
                  item: const RecitationSubItem(
                    title: 'فيديو اختبار',
                    subtitle: 'وصف',
                    emoji: '🎥',
                    audioUrl: '',
                    videoUrl: 'https://archive.org/download/vp/clip.mp4',
                    videoSource: VideoSource.direct,
                    mediaType: MediaType.video,
                  ),
                  primary: const Color(0xFF123C33),
                  controller: c,
                  isInitialized: true,
                  isActive: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Must NOT auto-play when user explicitly paused
        expect(playCalls, 0);

        // Tap open area to hide controls -> buffering indicator stays visible!
        await tester.tapAt(const Offset(24, 24));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('video_page_buffering_indicator')),
          findsOneWidget,
        );

        await c.dispose();
      },
    );
  });

  group('RadioService unification & failover', () {
    test('uses unified Quran Radio station ID matching RadioIntillegence', () {
      expect(
        RadioService.quranRadioStationId,
        RadioIntillegence.quranRadioStationId,
      );
      expect(RadioService.radioStreamUrls.length, 4);
      expect(RadioService.failoverTimeoutPerUrl, const Duration(seconds: 6));
      for (final url in RadioService.radioStreamUrls) {
        expect(url.startsWith('https://'), isTrue);
      }
    });

    test('selectFirstWorkingStream fails over past errored URLs', () async {
      final attempted = <String>[];
      final chosen = await RadioService.selectFirstWorkingStream(
        urls: const [
          'https://fail-1.example/stream',
          'https://fail-2.example/stream',
          'https://ok-3.example/stream',
          'https://ok-4.example/stream',
        ],
        tryConnect: (url) async {
          attempted.add(url);
          if (url.contains('fail')) {
            throw Exception('Unavailable');
          }
        },
        perUrlTimeout: const Duration(milliseconds: 200),
      );

      expect(chosen, 'https://ok-3.example/stream');
      expect(attempted, [
        'https://fail-1.example/stream',
        'https://fail-2.example/stream',
        'https://ok-3.example/stream',
      ]);
    });
  });

  group('DurationCacheService background probe cancellation', () {
    setUp(() {
      DurationCacheService().resetForTesting();
    });

    tearDown(() {
      DurationCacheService().resetForTesting();
    });

    test('cancels probes immediately when active media playback begins', () async {
      final service = DurationCacheService();
      int probeCalls = 0;
      service.configureForTest(
        probe: (url) async {
          probeCalls++;
          await Future.delayed(const Duration(milliseconds: 100));
          return const Duration(seconds: 90);
        },
      );

      service.cancelBackgroundProbes();
      expect(service.areProbesPaused, isTrue);

      final resultWhilePaused = await service.getDuration(
        'https://download.quranicaudio.com/quran/mishaari/001.mp3',
      );
      expect(resultWhilePaused, isNull);
      expect(probeCalls, 0);

      service.resumeBackgroundProbes();
      expect(service.areProbesPaused, isFalse);
    });
  });

  group('SurahPlayerScreen offline URL comparison fix', () {
    test(
      'shouldSkipPlaybackInit compares localPath when offline instead of comparing currentUrl to itself',
      () {
        expect(
          SurahPlayerScreen.shouldSkipPlaybackInit(
            isOnline: false,
            currentUrl: '/storage/emulated/0/quran/001_fatihah.mp3',
            expectedOnlineUrl: 'https://cdn.example.com/002.mp3',
            expectedLocalPath: '/storage/emulated/0/quran/002_baqarah.mp3',
          ),
          isFalse,
        );

        expect(
          SurahPlayerScreen.shouldSkipPlaybackInit(
            isOnline: false,
            currentUrl: '/storage/emulated/0/quran/002_baqarah.mp3',
            expectedOnlineUrl: 'https://cdn.example.com/002.mp3',
            expectedLocalPath: '/storage/emulated/0/quran/002_baqarah.mp3',
          ),
          isTrue,
        );

        expect(
          SurahPlayerScreen.shouldSkipPlaybackInit(
            isOnline: true,
            currentUrl: 'https://cdn.example.com/002.mp3',
            expectedOnlineUrl: 'https://cdn.example.com/002.mp3',
            expectedLocalPath: null,
          ),
          isTrue,
        );
      },
    );
  });

  group('SpProgressBar onChangeEnd seeking & safe clamping', () {
    testWidgets(
      'clamps buffered > duration safely and invokes onSeek only on drag end',
      (tester) async {
        final seeked = <Duration>[];
        await tester.pumpWidget(
          _wrapLocalized(
            Scaffold(
              body: SpProgressBar(
                position: const Duration(seconds: 30),
                duration: const Duration(seconds: 100),
                bufferedPosition: const Duration(seconds: 150),
                isDark: false,
                isTablet: false,
                isOnline: true,
                primary: const Color(0xFF123C33),
                onSeek: seeked.add,
              ),
            ),
          ),
        );
        await tester.pump();

        final slider = tester.widget<Slider>(find.byType(Slider));
        expect(slider.value, closeTo(0.3, 0.001));
        expect(slider.secondaryTrackValue, 1.0);

        // Simulated continuous drag callbacks before onChangeEnd must NOT seek.
        slider.onChangeStart?.call(0.3);
        slider.onChanged?.call(0.5);
        slider.onChanged?.call(0.7);
        await tester.pump();
        expect(seeked, isEmpty);

        // Single seek fires on drag end.
        slider.onChangeEnd?.call(0.7);
        await tester.pump();
        expect(seeked.length, 1);
        expect(seeked.first, const Duration(seconds: 70));
      },
    );
  });

  group('RadioOverlayController build-phase safety', () {
    testWidgets(
      'enter/exit during route initState/dispose throws zero errors and updates GlobalRadioMiniBarOverlay',
      (tester) async {
        RadioOverlayController.resetForTesting();
        addTearDown(RadioOverlayController.resetForTesting);
        final navKey = GlobalKey<NavigatorState>();
        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details);
        };
        addTearDown(() => FlutterError.onError = prevOnError);

        await tester.pumpWidget(
          ChangeNotifierProvider<AudioCoordinator>.value(
            value: AudioCoordinator(),
            child: _wrapLocalized(
              GlobalRadioMiniBarOverlay(
                navigatorKey: navKey,
                primaryColor: const Color(0xFF123C33),
                child: const Scaffold(body: Center(child: Text('home'))),
              ),
              navKey: navKey,
            ),
          ),
        );
        await tester.pump();
        expect(RadioOverlayController.activeRadioScreensCount.value, 0);

        navKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const _MockRadioRoute()),
        );
        // Pump route push + post-frame sync.
        await tester.pump();
        await tester.pump();
        expect(errors, isEmpty);
        expect(RadioOverlayController.isInsideRadioArea, isTrue);
        expect(RadioOverlayController.activeRadioScreensCount.value, 1);

        // Pop triggers exitRadioScreen() inside dispose().
        navKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(errors, isEmpty);
        expect(RadioOverlayController.isInsideRadioArea, isFalse);
        expect(RadioOverlayController.activeRadioScreensCount.value, 0);
      },
    );
  });
}

class _MockRadioRoute extends StatefulWidget {
  const _MockRadioRoute();

  @override
  State<_MockRadioRoute> createState() => _MockRadioRouteState();
}

class _MockRadioRouteState extends State<_MockRadioRoute> {
  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('radio')));
  }
}
