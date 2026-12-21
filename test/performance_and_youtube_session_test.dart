import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/audio_player_factory.dart';
import 'package:islamic_app/screens/radio/video/services/smart_video_controller.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/global_youtube_player_overlay.dart';
import 'package:islamic_app/screens/radio/video/widgets/smart_video_thumbnail.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/sp_progress_bar.dart';
import 'package:provider/provider.dart';

class _TestBootstrapHost extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  const _TestBootstrapHost({required this.navigatorKey});

  @override
  State<_TestBootstrapHost> createState() => _TestBootstrapHostState();
}

class _TestBootstrapHostState extends State<_TestBootstrapHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Same order as _AppBootstrapState in lib/main.dart: registered BEFORE MaterialApp
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async =>
      YouTubePlayerSession().handleBackNavigation();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: widget.navigatorKey,
      locale: const Locale('ar'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        return ChangeNotifierProvider.value(
          value: YouTubePlayerSession(),
          child: GlobalYouTubePlayerOverlay(
            navigatorKey: widget.navigatorKey,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () {
              widget.navigatorKey.currentState?.push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: Center(child: Text('DETAIL_ROUTE_PAGE')),
                  ),
                ),
              );
            },
            child: const Text('OPEN_DETAIL_PAGE'),
          ),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('YouTubePlayerSession lifecycle & zero-reload fullscreen/minimize', () {
    setUp(() {
      YouTubePlayerSession().resetForTesting();
      YouTubePlayerSession().configureForTest(testMode: true);
    });

    tearDown(() {
      YouTubePlayerSession().resetForTesting();
    });

    test(
      'open -> fullscreen -> handleBackNavigation -> expanded -> handleBackNavigation -> minimized -> expand -> close without reloading',
      () async {
        final session = YouTubePlayerSession();
        expect(session.viewMode, YouTubePlayerViewMode.hidden);
        expect(session.handleBackNavigation(), isFalse);

        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'تلاوة خاشعة',
          subtitle: 'قناة القرآن',
          primary: const Color(0xFF123C33),
        );

        expect(session.viewMode, YouTubePlayerViewMode.expanded);
        expect(session.videoId, 'abc123XYZ09');
        expect(session.webViewFullLoadCountForTest, 1);

        session.simulateReadyForTest(duration: 300);

        // Fullscreen toggle must NOT reload the WebView
        session.enterFullscreen();
        expect(session.viewMode, YouTubePlayerViewMode.fullscreen);
        expect(session.webViewFullLoadCountForTest, 1);

        // Speed menu closes first on back press
        session.setSpeedMenuOpen(true);
        expect(session.handleBackNavigation(), isTrue);
        expect(session.isSpeedMenuOpen, isFalse);
        expect(session.viewMode, YouTubePlayerViewMode.fullscreen);

        // Next back press exits fullscreen -> expanded
        expect(session.handleBackNavigation(), isTrue);
        expect(session.viewMode, YouTubePlayerViewMode.expanded);
        expect(session.webViewFullLoadCountForTest, 1);

        // Next back press minimizes -> floating mini player
        expect(session.handleBackNavigation(), isTrue);
        expect(session.viewMode, YouTubePlayerViewMode.minimized);
        expect(session.webViewFullLoadCountForTest, 1);

        // Back press while minimized lets app navigate normally
        expect(session.handleBackNavigation(), isFalse);
        expect(session.viewMode, YouTubePlayerViewMode.minimized);

        // Expanding from minimized restores expanded without reloading
        session.expand();
        expect(session.viewMode, YouTubePlayerViewMode.expanded);
        expect(session.webViewFullLoadCountForTest, 1);

        // Switching to another YouTube video while YT.Player is ready uses ytLoadVideo
        await session.open(
          url: 'https://youtu.be/secondVid99',
          title: 'مقطع ثانٍ',
          subtitle: 'قناة القرآن',
          primary: const Color(0xFF123C33),
          playlist: const [
            RecitationSubItem(
              title: 'تلاوة خاشعة',
              subtitle: 'قناة القرآن',
              emoji: '🎥',
              audioUrl: '',
              videoUrl: 'https://www.youtube.com/watch?v=abc123XYZ09',
              videoSource: VideoSource.youtube,
              mediaType: MediaType.video,
            ),
            RecitationSubItem(
              title: 'مقطع ثانٍ',
              subtitle: 'قناة القرآن',
              emoji: '🎥',
              audioUrl: '',
              videoUrl: 'https://youtu.be/secondVid99',
              videoSource: VideoSource.youtube,
              mediaType: MediaType.video,
            ),
          ],
          initialIndex: 1,
        );
        expect(session.videoId, 'secondVid99');
        expect(session.webViewFullLoadCountForTest, 1);
        expect(session.loadVideoByIdCountForTest, 1);

        // Timeout on ytLoadVideo triggers 1 automatic HTML fallback, then error on second timeout
        session.triggerReadyTimeoutForTest();
        expect(session.webViewFullLoadCountForTest, 2);
        expect(session.hasError, isFalse);

        session.triggerReadyTimeoutForTest();
        expect(session.hasError, isTrue);

        // Closing returns to hidden and clears state
        await session.close();
        expect(session.viewMode, YouTubePlayerViewMode.hidden);
        expect(session.videoId, isNull);
      },
    );

    test('generated player HTML includes ResizeObserver and window resize listener without recursive dispatchEvent', () {
      final session = YouTubePlayerSession();
      final html = session.buildPlayerHtmlForTest('abc123XYZ09');
      expect(html, contains("window.addEventListener('resize'"));
      expect(html, contains('ResizeObserver'));
      expect(html, contains('window.ytResize(false)'));
      expect(html, contains('window.ytResize(true)'));
      expect(html, contains('!w || !h'));
      expect(html, isNot(contains("dispatchEvent(new Event('resize'))")));
    });
  });

  group('GlobalYouTubePlayerOverlay real widget tests', () {
    setUp(() {
      YouTubePlayerSession().resetForTesting();
      YouTubePlayerSession().configureForTest(testMode: true);
    });

    tearDown(() {
      YouTubePlayerSession().resetForTesting();
    });

    testWidgets(
      'renders expanded, fullscreen, speed menu, error state, and minimized without any Material crash',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final session = YouTubePlayerSession();

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });
        await tester.pumpWidget(_TestBootstrapHost(navigatorKey: navKey));
        await tester.pump();
        await tester.pumpAndSettle();

        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'سورة يوسف كاملة',
          subtitle: 'الشيخ المنشاوي',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 600);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);

        // Enter fullscreen (exercises solid black backdrop, zero anim duration, and Material controls)
        session.enterFullscreen();
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Verify solid black fullscreen backdrop exists and AnimatedPositioned uses Duration.zero
        expect(find.byKey(const ValueKey('yt_fullscreen_backdrop')), findsOneWidget);
        final fullscreenSlot = tester.widget<AnimatedPositioned>(
          find.byKey(const ValueKey('yt_persistent_video_slot')),
        );
        expect(fullscreenSlot.duration, Duration.zero);

        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);

        // Open speed menu (exercises ChoiceChip inside Material overlay)
        session.setSpeedMenuOpen(true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(ChoiceChip), findsNWidgets(5));

        session.closeSpeedMenu();
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Open quality menu and switch quality to 720p
        session.setQualityMenuOpen(true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('yt_quality_menu_overlay')), findsOneWidget);
        expect(find.byType(ChoiceChip), findsNWidgets(YouTubePlayerSession.availableQualities.length));
        await session.setQuality('hd720');
        expect(session.selectedQuality, 'hd720');
        session.closeQualityMenu();
        await tester.pump();

        // Error overlay (exercises IconButton, ElevatedButton, OutlinedButton inside persistent viewport)
        session.simulateErrorForTest();
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Recover & minimize to compact floating PiP rectangle
        await session.open(
          url: 'https://www.youtube.com/watch?v=secondVid99',
          title: 'سورة الكهف',
          subtitle: 'الشيخ الحصري',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 300);
        await tester.pump();

        session.minimize();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);

        final pipSize = tester.getSize(
          find.byKey(const ValueKey('yt_persistent_video_slot')),
        );
        expect(pipSize.width, lessThanOrEqualTo(210));
        expect(find.byIcon(Icons.close_rounded), findsWidgets);
        expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);

        // PiP corner buttons expose >= 36x36 hit targets
        final expandTapSize = tester.getSize(
          find
              .ancestor(
                of: find.byIcon(Icons.open_in_full_rounded),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        expect(expandTapSize.width, greaterThanOrEqualTo(36));
        expect(expandTapSize.height, greaterThanOrEqualTo(36));

        final closeTapSize = tester.getSize(
          find
              .descendant(
                of: find.byKey(const ValueKey('yt_persistent_video_slot')),
                matching: find.ancestor(
                  of: find.byIcon(Icons.close_rounded),
                  matching: find.byType(GestureDetector),
                ),
              )
              .first,
        );
        expect(closeTapSize.width, greaterThanOrEqualTo(36));
        expect(closeTapSize.height, greaterThanOrEqualTo(36));

        await session.close();
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'keeps AnimatedPositioned with ValueKey("yt_persistent_video_slot") as the exact same Element across all modes',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final session = YouTubePlayerSession();

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });
        await tester.pumpWidget(_TestBootstrapHost(navigatorKey: navKey));
        await tester.pump();
        await tester.pumpAndSettle();

        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'تلاوة خاشعة',
          subtitle: 'الشيخ المنشاوي',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 300);
        await tester.pump();

        final slotFinder = find.byKey(const ValueKey('yt_persistent_video_slot'));
        expect(slotFinder, findsOneWidget);
        final initialElement = tester.element(slotFinder);
        expect(initialElement.widget, isA<AnimatedPositioned>());

        // expanded -> fullscreen
        session.enterFullscreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(identical(initialElement, tester.element(slotFinder)), isTrue);

        // fullscreen -> expanded
        session.exitFullscreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(identical(initialElement, tester.element(slotFinder)), isTrue);

        // expanded -> minimized
        session.minimize();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(identical(initialElement, tester.element(slotFinder)), isTrue);

        // minimized -> expanded
        session.expand();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(identical(initialElement, tester.element(slotFinder)), isTrue);
      },
    );

    testWidgets(
      'root observer intercepts Android back press before Navigator: speedMenu -> fullscreen -> expanded -> minimized -> pops route',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final session = YouTubePlayerSession();

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });
        await tester.pumpWidget(_TestBootstrapHost(navigatorKey: navKey));
        await tester.pump();
        await tester.pumpAndSettle();

        // Push a detail route onto Navigator
        await tester.tap(find.text('OPEN_DETAIL_PAGE'));
        await tester.pumpAndSettle();
        expect(find.text('DETAIL_ROUTE_PAGE'), findsOneWidget);

        // Open YouTube on top of detail route, go fullscreen, and open quality + speed menus
        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'درس علمي',
          subtitle: 'القناة العلمية',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 300);
        session.enterFullscreen();
        session.setQualityMenuOpen(true);
        await tester.pump();

        // Back press closes quality menu first without leaving fullscreen or popping DetailPage
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(session.isQualityMenuOpen, isFalse);
        expect(session.viewMode, YouTubePlayerViewMode.fullscreen);
        expect(find.text('DETAIL_ROUTE_PAGE'), findsOneWidget);

        session.setSpeedMenuOpen(true);
        await tester.pump();

        // 1st back press: closes speed menu only, does NOT pop DetailPage
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(session.isSpeedMenuOpen, isFalse);
        expect(session.viewMode, YouTubePlayerViewMode.fullscreen);
        expect(find.text('DETAIL_ROUTE_PAGE'), findsOneWidget);

        // 2nd back press: exits fullscreen -> expanded, does NOT pop DetailPage
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(session.viewMode, YouTubePlayerViewMode.expanded);
        expect(find.text('DETAIL_ROUTE_PAGE'), findsOneWidget);

        // 3rd back press: expanded -> minimized, does NOT pop DetailPage
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(session.viewMode, YouTubePlayerViewMode.minimized);
        expect(find.text('DETAIL_ROUTE_PAGE'), findsOneWidget);

        // 4th back press while minimized: pops DetailPage back to Home while video stays minimized!
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('DETAIL_ROUTE_PAGE'), findsNothing);
        expect(find.text('OPEN_DETAIL_PAGE'), findsOneWidget);
        expect(session.viewMode, YouTubePlayerViewMode.minimized);
      },
    );

    testWidgets(
      'landscape fullscreen renders cleanly at 840x390 and 800x360 without clamp ArgumentError',
      (tester) async {
        tester.view.physicalSize = const Size(840, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final navKey = GlobalKey<NavigatorState>();
        final session = YouTubePlayerSession();

        await tester.runAsync(() async {
          await AppLocalizations.delegate.load(const Locale('ar'));
        });
        await tester.pumpWidget(_TestBootstrapHost(navigatorKey: navKey));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'تلاوة أفقية',
          subtitle: 'الشيخ الحصري',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 300);
        await tester.pump();
        expect(tester.takeException(), isNull);

        session.enterFullscreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);

        final backdropOffstage = tester.widget<Offstage>(
          find.descendant(
            of: find.byKey(const ValueKey('yt_fullscreen_backdrop')),
            matching: find.byType(Offstage),
          ),
        );
        expect(backdropOffstage.offstage, isFalse);
        expect(
          tester.getSize(find.byKey(const ValueKey('yt_persistent_video_slot'))),
          const Size(840, 390),
        );

        // Also verify smaller phone landscape 800x360 (where 360 * 0.42 < 180.0)
        tester.view.physicalSize = const Size(800, 360);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byKey(const ValueKey('yt_persistent_video_slot'))),
          const Size(800, 360),
        );
      },
    );
  });

  group('SmartVideoThumbnail network safety', () {
    test('never runs video_thumbnail generation on http/https URLs unless local file exists', () {
      const archiveMp4 =
          'https://archive.org/download/recitation/surah_002.mp4';
      const localMp4 = '/data/user/0/app/videos/surah_002.mp4';
      const ytUrl = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';

      expect(
        SmartVideoThumbnail.shouldGenerateThumbnail(
          videoUrl: archiveMp4,
          localPath: null,
          fileExists: (_) => true,
        ),
        isFalse,
      );

      expect(
        SmartVideoThumbnail.shouldGenerateThumbnail(
          videoUrl: archiveMp4,
          localPath: localMp4,
          fileExists: (_) => false,
        ),
        isFalse,
      );

      expect(
        SmartVideoThumbnail.shouldGenerateThumbnail(
          videoUrl: archiveMp4,
          localPath: localMp4,
          fileExists: (p) => p == localMp4,
        ),
        isTrue,
      );

      expect(
        SmartVideoThumbnail.shouldGenerateThumbnail(
          videoUrl: ytUrl,
          localPath: localMp4,
          fileExists: (_) => true,
        ),
        isFalse,
      );

      expect(
        SmartVideoThumbnail.extractYouTubeId(ytUrl),
        'dQw4w9WgXcQ',
      );
    });

    test('uses hq720.jpg and mqdefault.jpg fallback instead of black-barred hqdefault.jpg', () {
      const ytUrl = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
      expect(
        youtubeHdThumbnail('dQw4w9WgXcQ'),
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg',
      );
      expect(
        youtubeFallbackThumbnail('dQw4w9WgXcQ'),
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
      );
      expect(
        youtubeThumbnailUrl(ytUrl),
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg',
      );
      expect(youtubeThumbnailUrl(ytUrl)!.contains('hqdefault'), isFalse);
    });
  });

  group('CachedImageWidget URL filtering & memCache sizing', () {
    test('rejects dead hozifa460 and invalid URLs immediately', () {
      expect(
        CachedImageWidget.isValidImageUrl(
          'https://hozifa460.github.io/images/sheikh.jpg',
        ),
        isFalse,
      );
      expect(
        CachedImageWidget.isValidImageUrl(
          'https://example.com/HOZIFA460/avatar.png',
        ),
        isFalse,
      );
      expect(CachedImageWidget.isValidImageUrl(''), isFalse);
      expect(CachedImageWidget.isValidImageUrl(null), isFalse);
      expect(CachedImageWidget.isValidImageUrl('assets/images/x.png'), isFalse);
      expect(
        CachedImageWidget.isValidImageUrl(
          'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
        ),
        isTrue,
      );
    });

    test('computes width-only memCache up to 1080px and preserves non-square aspect ratios', () {
      expect(CachedImageWidget.computeMemCacheDimension(48, 3.0), 240);
      expect(CachedImageWidget.computeMemCacheDimension(72, 3.0), 240);
      expect(CachedImageWidget.computeMemCacheDimension(180, 3.0), 540);
      expect(CachedImageWidget.computeMemCacheDimension(500, 3.0), 1080);
      expect(
        CachedImageWidget.computeMemCacheDimension(double.infinity, 2.0),
        isNull,
      );
      expect(CachedImageWidget.computeMemCacheDimension(null, 2.0), isNull);
    });

    testWidgets('configures FilterQuality.medium, memCacheWidth only, and fallbackImageUrl', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 169,
              child: CachedImageWidget(
                imageUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg',
                fallbackImageUrl:
                    'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
                width: 300,
                height: 169,
              ),
            ),
          ),
        ),
      );

      final cachedWidget = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(cachedWidget.filterQuality, FilterQuality.medium);
      expect(cachedWidget.memCacheHeight, isNull);
      expect(cachedWidget.memCacheWidth, greaterThanOrEqualTo(240));
      expect(cachedWidget.memCacheWidth, lessThanOrEqualTo(1080));
    });

    testWidgets('renders errorWidget immediately for hozifa460 dead URL', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CachedImageWidget(
              imageUrl: 'https://hozifa460.github.io/test/avatar.jpg',
              width: 56,
              height: 56,
              errorWidget: Text('DEAD_FALLBACK'),
            ),
          ),
        ),
      );

      expect(find.text('DEAD_FALLBACK'), findsOneWidget);
    });
  });

  group('AudioPlayerFactory & direct video/size configuration', () {
    test('AudioPlayerFactory.profileForUrl selects fastMp3 vs archiveSafe accurately', () {
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://download.quranicaudio.com/quran/mishaari/001.mp3',
        ),
        AudioBufferProfile.fastMp3,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://server8.mp3quran.net/afs/001.mp3',
        ),
        AudioBufferProfile.fastMp3,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://backup.qurango.net/radio/tarateel',
        ),
        AudioBufferProfile.fastMp3,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://archive.org/download/minshawi/002.mp3',
        ),
        AudioBufferProfile.archiveSafe,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://cdn.example.com/lectures/clip.mp4',
        ),
        AudioBufferProfile.archiveSafe,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://cdn.example.com/lectures/clip.M4V?download=1',
        ),
        AudioBufferProfile.archiveSafe,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://cdn.example.com/lectures/clip.mkv',
        ),
        AudioBufferProfile.archiveSafe,
      );
      expect(
        AudioPlayerFactory.profileForUrl(
          'https://cdn.example.com/lectures/clip.webm',
        ),
        AudioBufferProfile.archiveSafe,
      );
    });

    test('fastMp3LoadConfiguration and archiveSafeLoadConfiguration match exact buffer profiles', () {
      final fastAndroid =
          AudioPlayerFactory.fastMp3LoadConfiguration.androidLoadControl!;
      final fastDarwin =
          AudioPlayerFactory.fastMp3LoadConfiguration.darwinLoadControl!;
      expect(
        fastAndroid.bufferForPlaybackDuration,
        const Duration(milliseconds: 350),
      );
      expect(
        fastAndroid.bufferForPlaybackAfterRebufferDuration,
        const Duration(milliseconds: 1000),
      );
      expect(fastAndroid.minBufferDuration, const Duration(seconds: 15));
      expect(fastAndroid.maxBufferDuration, const Duration(seconds: 30));
      expect(fastAndroid.backBufferDuration, const Duration(seconds: 10));
      expect(fastAndroid.targetBufferBytes, isNull);
      expect(fastAndroid.prioritizeTimeOverSizeThresholds, isTrue);
      expect(
        fastDarwin.preferredForwardBufferDuration,
        const Duration(seconds: 20),
      );

      final archAndroid =
          AudioPlayerFactory.archiveSafeLoadConfiguration.androidLoadControl!;
      final archDarwin =
          AudioPlayerFactory.archiveSafeLoadConfiguration.darwinLoadControl!;
      expect(
        archAndroid.bufferForPlaybackDuration,
        const Duration(milliseconds: 600),
      );
      expect(
        archAndroid.bufferForPlaybackAfterRebufferDuration,
        const Duration(milliseconds: 1800),
      );
      expect(archAndroid.minBufferDuration, const Duration(seconds: 12));
      expect(archAndroid.maxBufferDuration, const Duration(seconds: 25));
      expect(archAndroid.backBufferDuration, const Duration(seconds: 10));
      expect(archAndroid.targetBufferBytes, 3 * 1024 * 1024);
      expect(archAndroid.prioritizeTimeOverSizeThresholds, isFalse);
      expect(
        archDarwin.preferredForwardBufferDuration,
        const Duration(seconds: 20),
      );
    });

    test('SmartVideoValue computes rotation-aware aspectRatio properly', () {
      const landscape = SmartVideoValue(size: Size(1920, 1080));
      expect(landscape.aspectRatio, closeTo(16 / 9, 0.001));

      const rotatedPortrait = SmartVideoValue(
        size: Size(1920, 1080),
        rotationDegrees: 90,
      );
      expect(rotatedPortrait.aspectRatio, closeTo(9 / 16, 0.001));
    });

    test('VideoCacheManager disposeAll cancels in-flight initialize without attempt 2 or cache leak', () async {
      final manager = VideoCacheManager();
      manager.resetForTesting();

      int initAttempts = 0;
      int disposedCount = 0;
      final firstAttemptStarted = Completer<void>();
      final gate = Completer<void>();

      manager.configureForTest(
        retryDelay: Duration.zero,
        controllerFactory: (url, isNet) {
          return SmartVideoController.testDelegate(
            source: url,
            isNetwork: isNet,
            onInitialize: () async {
              initAttempts++;
              if (!firstAttemptStarted.isCompleted) {
                firstAttemptStarted.complete();
              }
              await gate.future;
            },
            onDispose: () => disposedCount++,
          );
        },
      );

      try {
        const testUrl = 'https://archive.org/download/sample/lecture.mp4';
        final future = manager.ensureController(testUrl);
        await firstAttemptStarted.future;

        // Dispose while attempt 1 is still initializing
        manager.disposeAll();
        if (!gate.isCompleted) {
          gate.completeError(Exception('Network aborted'));
        }

        await expectLater(future, throwsStateError);
        expect(initAttempts, 1);
        expect(disposedCount, 1);
        expect(manager.getController(testUrl), isNull);
        expect(manager.isInitialized(testUrl), isFalse);
        expect(manager.cachedCount, 0);
      } finally {
        manager.resetForTesting();
      }
    });

    test('VideoCacheManager disposeUrl cancels even if pending initialize resolves after cancel', () async {
      final manager = VideoCacheManager();
      manager.resetForTesting();

      int initAttempts = 0;
      int disposedCount = 0;
      final firstAttemptStarted = Completer<void>();
      final gate = Completer<void>();

      manager.configureForTest(
        retryDelay: Duration.zero,
        controllerFactory: (url, isNet) {
          return SmartVideoController.testDelegate(
            source: url,
            isNetwork: isNet,
            onInitialize: () async {
              initAttempts++;
              if (!firstAttemptStarted.isCompleted) {
                firstAttemptStarted.complete();
              }
              await gate.future;
            },
            onDispose: () => disposedCount++,
          );
        },
      );

      try {
        const testUrl = 'https://archive.org/download/sample/lecture2.mp4';
        final future = manager.ensureController(testUrl);
        await firstAttemptStarted.future;

        // Cancel specific URL while attempt 1 is initializing, then let attempt 1 succeed
        manager.disposeUrl(testUrl);
        if (!gate.isCompleted) {
          gate.complete();
        }

        await expectLater(future, throwsStateError);
        expect(initAttempts, 1);
        expect(disposedCount, 1);
        expect(manager.getController(testUrl), isNull);
        expect(manager.isInitialized(testUrl), isFalse);
        expect(manager.cachedCount, 0);
      } finally {
        manager.resetForTesting();
      }
    });

    test(
      'VideoCacheManager.disposeNetworkControllers(exceptUrl: urlA) keeps in-flight urlA while cancelling urlB',
      () async {
        final manager = VideoCacheManager();
        manager.resetForTesting();

        const urlA = 'https://archive.org/download/sample/video_a.mp4';
        const urlB = 'https://archive.org/download/sample/video_b.mp4';

        final attempts = <String, int>{};
        final disposed = <String>[];
        final startedA = Completer<void>();
        final startedB = Completer<void>();
        final gateA = Completer<void>();
        final gateB = Completer<void>();

        manager.configureForTest(
          retryDelay: Duration.zero,
          controllerFactory: (url, isNet) {
            return SmartVideoController.testDelegate(
              source: url,
              isNetwork: isNet,
              onInitialize: () async {
                attempts[url] = (attempts[url] ?? 0) + 1;
                if (url == urlA) {
                  if (!startedA.isCompleted) startedA.complete();
                  await gateA.future;
                } else if (url == urlB) {
                  if (!startedB.isCompleted) startedB.complete();
                  await gateB.future;
                }
              },
              onDispose: () => disposed.add(url),
            );
          },
        );

        try {
          // 1. Start urlB and wait until it is actively initializing in-flight.
          final futureB = manager.ensureController(urlB);
          await startedB.future;

          // 2. Start urlA (calls disposeNetworkControllers(exceptUrl: urlA)),
          //    overlap another ensureController(urlA), and call
          //    disposeNetworkControllers(exceptUrl: urlA) directly while in-flight.
          final futureA = manager.ensureController(urlA);
          await startedA.future;
          final overlappingFutureA = manager.ensureController(urlA);
          manager.disposeNetworkControllers(exceptUrl: urlA);

          if (!gateB.isCompleted) gateB.complete();
          if (!gateA.isCompleted) gateA.complete();

          await expectLater(futureB, throwsStateError);
          final controllerA = await futureA;
          final controllerA2 = await overlappingFutureA;

          expect(identical(controllerA, controllerA2), isTrue);
          expect(controllerA.value.isInitialized, isTrue);
          expect(identical(manager.getController(urlA), controllerA), isTrue);
          expect(manager.isInitialized(urlA), isTrue);
          expect(manager.getController(urlB), isNull);
          expect(manager.isInitialized(urlB), isFalse);
          expect(attempts[urlA], 1);
          expect(attempts[urlB], 1);
          expect(disposed, contains(urlB));
          expect(disposed, isNot(contains(urlA)));
        } finally {
          if (!gateA.isCompleted) gateA.complete();
          if (!gateB.isCompleted) gateB.complete();
          manager.resetForTesting();
        }
      },
    );

    test('VideoCacheManager uses 35s network timeout and VideoSizeService sync cache returns null uncached', () {
      expect(VideoCacheManager.networkInitTimeout, const Duration(seconds: 35));
      expect(
        VideoSizeService().getCachedSizeSync(
          'https://archive.org/download/sample/uncached.mp3',
        ),
        isNull,
      );
    });

    test(
      'YouTubePlayerSession bufferedFraction / bufferedSeconds updates cleanly and resets on video switch/close',
      () async {
        final session = YouTubePlayerSession();
        session.configureForTest(testMode: true);

        await session.open(
          url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          title: 'First Video',
          subtitle: 'Channel',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 200);
        expect(session.bufferedFraction, 0.0);
        expect(session.bufferedSeconds, 0.0);

        session.handleBridgePayloadForTest(<String, dynamic>{
          'type': 'tick',
          'state': 1,
          'currentTime': 30.0,
          'duration': 200.0,
          'loadedFraction': 0.45,
        });
        expect(session.bufferedFraction, closeTo(0.45, 0.001));
        expect(session.bufferedSeconds, closeTo(90.0, 0.01));

        session.handleBridgePayloadForTest(<String, dynamic>{
          'type': 'tick',
          'state': 1,
          'currentTime': 40.0,
          'duration': 200.0,
          'loadedFraction': 1.5,
        });
        expect(session.bufferedFraction, 1.0);
        expect(session.bufferedSeconds, 200.0);

        await session.open(
          url: 'https://www.youtube.com/watch?v=9bZkp7q19f0',
          title: 'Second Video',
          subtitle: 'Channel',
          primary: const Color(0xFF123C33),
        );
        expect(session.bufferedFraction, 0.0);
        expect(session.bufferedSeconds, 0.0);

        session.simulateReadyForTest(duration: 100);
        session.handleBridgePayloadForTest(<String, dynamic>{
          'type': 'tick',
          'state': 1,
          'currentTime': 10.0,
          'duration': 100.0,
          'loadedFraction': 0.5,
        });
        expect(session.bufferedSeconds, closeTo(50.0, 0.01));

        await session.close();
        expect(session.bufferedFraction, 0.0);
        expect(session.bufferedSeconds, 0.0);
      },
    );

    testWidgets(
      'SpProgressBar renders secondaryTrackValue matching bufferedPosition / duration',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: SpProgressBar(
                position: const Duration(seconds: 30),
                duration: const Duration(seconds: 120),
                bufferedPosition: const Duration(seconds: 75),
                isDark: false,
                isTablet: false,
                isOnline: true,
                primary: const Color(0xFF123C33),
                onSeek: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        final slider = tester.widget<Slider>(find.byType(Slider));
        expect(slider.value, closeTo(0.25, 0.001));
        expect(slider.secondaryTrackValue, closeTo(0.625, 0.001));
      },
    );

    test(
      'SmartVideoController enforces Media3 pause buffer cap (10s), 4MB target buffer, and parses native events',
      () async {
        expect(SmartVideoController.pauseBufferCap, const Duration(seconds: 10));
        expect(SmartVideoController.activeTargetBufferBytes, 4 * 1024 * 1024);

        final controller = SmartVideoController.testDelegate(
          source: 'https://archive.org/download/sample/video.mp4',
        );
        await controller.initialize();
        controller.applyNativeEventForTest(<String, dynamic>{
          'playerId': 1,
          'isInitialized': true,
          'isPlaying': true,
          'isBuffering': false,
          'positionMs': 15000,
          'bufferedPositionMs': 25000,
          'durationMs': 120000,
          'videoWidth': 1280,
          'videoHeight': 720,
          'rotationDegrees': 90,
          'speed': 1.25,
          'volume': 0.8,
          'isLooping': true,
          'completed': false,
        });

        expect(controller.value.isPlaying, isTrue);
        expect(controller.value.position, const Duration(seconds: 15));
        expect(controller.value.bufferedEnd, const Duration(seconds: 25));
        expect(controller.value.duration, const Duration(seconds: 120));
        expect(controller.value.rotationDegrees, 90);
        expect(controller.value.aspectRatio, closeTo(720 / 1280, 0.001));
        expect(controller.value.playbackSpeed, 1.25);
        expect(controller.value.volume, 0.8);
        expect(controller.value.isLooping, isTrue);

        await controller.dispose();
        expect(controller.isDisposed, isTrue);
        // Second dispose is idempotent.
        await controller.dispose();
      },
    );
  });
}
