import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/audio_player_factory.dart';
import 'package:islamic_app/screens/radio/video/services/local_streaming_proxy.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/global_youtube_player_overlay.dart';
import 'package:islamic_app/screens/radio/video/widgets/smart_video_thumbnail.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';
import 'package:provider/provider.dart';

class _RealHttpOverrides extends HttpOverrides {}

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
    test('AudioLoadConfiguration uses fast rolling chunked streaming window', () {
      final android =
          AudioPlayerFactory.defaultLoadConfiguration.androidLoadControl;
      expect(android, isNotNull);
      expect(
        android!.bufferForPlaybackDuration,
        const Duration(milliseconds: 250),
      );
      expect(
        android.bufferForPlaybackAfterRebufferDuration,
        const Duration(milliseconds: 1200),
      );
      expect(android.minBufferDuration, const Duration(seconds: 5));
      expect(android.maxBufferDuration, const Duration(seconds: 15));
      expect(android.backBufferDuration, const Duration(seconds: 10));
      expect(android.prioritizeTimeOverSizeThresholds, isFalse);
    });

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
      'LocalRangeStreamingProxy streams full 4 MB with 64 KB probe, prefix cache hit at bytes=32-, and bounded upstream chunks',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          const totalSize = 4 * 1024 * 1024;
          final payload = Uint8List.fromList(
            List<int>.generate(totalSize, (i) => i & 0xff),
          );
          final upstreamRanges = <({int start, int end, bool openEnded})>[];

          final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          upstream.listen((HttpRequest req) async {
            final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
            if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
              final parts = rangeHeader.substring(6).split('-');
              final start = int.parse(parts[0]);
              final openEnded = parts.length < 2 || parts[1].isEmpty;
              final end =
                  openEnded
                      ? totalSize - 1
                      : int.parse(parts[1]).clamp(start, totalSize - 1);
              upstreamRanges.add((start: start, end: end, openEnded: openEnded));
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
              req.response.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-$end/$totalSize',
              );
              req.response.contentLength = end - start + 1;
              req.response.add(payload.sublist(start, end + 1));
            } else {
              req.response.statusCode = HttpStatus.ok;
              req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
              req.response.contentLength = totalSize;
              req.response.add(payload);
            }
            await req.response.close();
          });

          final proxy = LocalRangeStreamingProxy();
          await proxy.resetForTesting();
          final client = HttpClient();

          try {
            final remoteUrl = 'http://127.0.0.1:${upstream.port}/video.mp4';
            final proxyUri = await proxy.getProxyUri(remoteUrl);
            expect(proxyUri.host, '127.0.0.1');

            // 1. Seek to byte 32 right after metadata probe (0..65535):
            // must hit prefix cache for 32..65535 and start upstream at 65536!
            final seekReq = await client.getUrl(proxyUri);
            seekReq.headers.set(HttpHeaders.rangeHeader, 'bytes=32-');
            final seekRes = await seekReq.close();
            final seekBytes = await seekRes.fold<List<int>>(
              <int>[],
              (acc, chunk) => acc..addAll(chunk),
            );

            expect(seekRes.statusCode, HttpStatus.partialContent);
            expect(
              seekRes.headers.value(HttpHeaders.contentRangeHeader),
              'bytes 32-${totalSize - 1}/$totalSize',
            );
            expect(seekBytes.length, totalSize - 32);
            expect(seekBytes, equals(payload.sublist(32)));

            // Upstream never received an open-ended request, and after the 64 KB probe (0..65535),
            // there was ZERO upstream request starting inside 1..65535 (prefix cache hit!).
            expect(upstreamRanges, isNotEmpty);
            expect(upstreamRanges.every((r) => !r.openEnded), isTrue);
            expect(
              upstreamRanges.first.end - upstreamRanges.first.start + 1,
              LocalRangeStreamingProxy.metadataProbeBytes,
            );
            expect(
              upstreamRanges
                  .skip(1)
                  .any((r) => r.start < LocalRangeStreamingProxy.metadataProbeBytes),
              isFalse,
            );
            for (final r in upstreamRanges.skip(1)) {
              expect(
                r.end - r.start + 1,
                lessThanOrEqualTo(LocalRangeStreamingProxy.subsequentChunkBytes),
              );
            }

            await proxy.cancelStream(remoteUrl);
          } finally {
            client.close(force: true);
            await proxy.resetForTesting();
            await upstream.close(force: true);
          }
        }, _RealHttpOverrides());
      },
    );

    test(
      'LocalRangeStreamingProxy delivers pass-through bytes before upstream finishes the chunk and aborts on client socket close',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          const totalSize = 2 * 1024 * 1024;
          final payload = Uint8List.fromList(
            List<int>.generate(totalSize, (i) => (i * 13) & 0xff),
          );
          final releaseRestOfChunk = Completer<void>();
          final upstreamChunkAborted = Completer<void>();
          int upstreamCount = 0;

          final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          upstream.listen((HttpRequest req) async {
            upstreamCount++;
            final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
            if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
              final parts = rangeHeader.substring(6).split('-');
              final start = int.parse(parts[0]);
              final end =
                  parts.length > 1 && parts[1].isNotEmpty
                      ? int.parse(parts[1]).clamp(start, totalSize - 1)
                      : totalSize - 1;
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
              req.response.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-$end/$totalSize',
              );
              req.response.contentLength = end - start + 1;
              req.response.bufferOutput = false;

              if (start == 0) {
                // Metadata 64 KB probe returns immediately
                req.response.add(payload.sublist(start, end + 1));
                await req.response.close();
              } else {
                // Use detached socket so upstream immediately sees proxy-initiated abort even while paused
                req.response.headers.set(HttpHeaders.connectionHeader, 'close');
                final upstreamSock = await req.response.detachSocket(
                  writeHeaders: true,
                );
                upstreamSock.listen(
                  (_) {},
                  onDone: () {
                    if (!upstreamChunkAborted.isCompleted) {
                      upstreamChunkAborted.complete();
                    }
                  },
                  onError: (_) {
                    if (!upstreamChunkAborted.isCompleted) {
                      upstreamChunkAborted.complete();
                    }
                  },
                );

                // Send first 32 KB immediately and flush, then wait for gate!
                final firstPieceEnd = min(end + 1, start + 32 * 1024);
                upstreamSock.add(payload.sublist(start, firstPieceEnd));
                await upstreamSock.flush();
                await releaseRestOfChunk.future.timeout(
                  const Duration(seconds: 3),
                  onTimeout: () {},
                );
                try {
                  upstreamSock.destroy();
                } catch (_) {}
              }
            }
          });

          final proxy = LocalRangeStreamingProxy();
          await proxy.resetForTesting();
          Socket? rawClientSock;

          try {
            final remoteUrl = 'http://127.0.0.1:${upstream.port}/passthrough.mp4';
            final proxyUri = await proxy.getProxyUri(remoteUrl);

            rawClientSock = await Socket.connect('127.0.0.1', proxyUri.port);
            rawClientSock.write(
              'GET ${proxyUri.path}?${proxyUri.query} HTTP/1.1\r\n'
              'Host: 127.0.0.1:${proxyUri.port}\r\n'
              'Range: bytes=0-\r\n'
              'Connection: close\r\n\r\n',
            );
            await rawClientSock.flush();

            // Must receive metadata 64 KB + first 32 KB network packet BEFORE releaseRestOfChunk completes!
            int bodyReceived = 0;
            bool headersParsed = false;
            final headerBuf = <int>[];
            final gotPassThroughBytes = Completer<void>();
            rawClientSock.listen(
              (chunk) {
                if (!headersParsed) {
                  headerBuf.addAll(chunk);
                  for (int i = 0; i <= headerBuf.length - 4; i++) {
                    if (headerBuf[i] == 13 &&
                        headerBuf[i + 1] == 10 &&
                        headerBuf[i + 2] == 13 &&
                        headerBuf[i + 3] == 10) {
                      headersParsed = true;
                      bodyReceived += headerBuf.length - (i + 4);
                      break;
                    }
                  }
                } else {
                  bodyReceived += chunk.length;
                }
                if (headersParsed &&
                    bodyReceived >=
                        LocalRangeStreamingProxy.metadataProbeBytes +
                            32 * 1024 &&
                    !gotPassThroughBytes.isCompleted) {
                  gotPassThroughBytes.complete();
                }
              },
              onError: (_) {},
              onDone: () {},
            );

            await gotPassThroughBytes.future.timeout(const Duration(seconds: 3));
            expect(releaseRestOfChunk.isCompleted, isFalse);

            // Real TCP disconnect on client socket while upstream is paused mid-chunk:
            // proxy detects idle client FIN/RST via detachSocket and aborts upstream immediately!
            rawClientSock.destroy();
            rawClientSock = null;
            await upstreamChunkAborted.future.timeout(const Duration(seconds: 3));
            expect(upstreamCount, 2);
          } finally {
            rawClientSock?.destroy();
            if (!releaseRestOfChunk.isCompleted) {
              releaseRestOfChunk.complete();
            }
            await proxy.resetForTesting();
            await upstream.close(force: true);
          }
        }, _RealHttpOverrides());
      },
    );

    test(
      'LocalRangeStreamingProxy stops upstream fetches on cancelStream and returns 503 until new getProxyUri',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          const totalSize = 6 * 1024 * 1024;
          final payload = Uint8List.fromList(
            List<int>.generate(totalSize, (i) => (i * 7) & 0xff),
          );
          int upstreamRequestCount = 0;

          final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          upstream.listen((HttpRequest req) async {
            upstreamRequestCount++;
            final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
            if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
              final parts = rangeHeader.substring(6).split('-');
              final start = int.parse(parts[0]);
              final end =
                  parts.length > 1 && parts[1].isNotEmpty
                      ? int.parse(parts[1]).clamp(start, totalSize - 1)
                      : totalSize - 1;
              if (start > 0) {
                await Future<void>.delayed(const Duration(milliseconds: 60));
              }
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
              req.response.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-$end/$totalSize',
              );
              req.response.contentLength = end - start + 1;
              req.response.add(payload.sublist(start, end + 1));
            }
            try {
              await req.response.close();
            } catch (_) {}
          });

          final proxy = LocalRangeStreamingProxy();
          await proxy.resetForTesting();
          final client = HttpClient();

          try {
            final remoteUrl = 'http://127.0.0.1:${upstream.port}/long_video.mp4';
            final proxyUri = await proxy.getProxyUri(remoteUrl);

            final request = await client.getUrl(proxyUri);
            request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
            final response = await request.close();

            int received = 0;
            final doneCompleter = Completer<void>();
            late final StreamSubscription<List<int>> sub;
            sub = response.listen(
              (chunk) {
                received += chunk.length;
                if (received >= LocalRangeStreamingProxy.firstChunkBytes) {
                  sub.cancel();
                  unawaited(proxy.cancelStream(remoteUrl));
                  if (!doneCompleter.isCompleted) doneCompleter.complete();
                }
              },
              onDone: () {
                if (!doneCompleter.isCompleted) doneCompleter.complete();
              },
              onError: (_) {
                if (!doneCompleter.isCompleted) doneCompleter.complete();
              },
            );

            await doneCompleter.future;
            await Future<void>.delayed(const Duration(milliseconds: 120));
            final countAfterCancel = upstreamRequestCount;
            expect(countAfterCancel, lessThan(4));

            // Subsequent request while still cancelled must return 503 (never reset cancelled in _handleRequest)
            final retryReq = await client.getUrl(proxyUri);
            retryReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
            final retryRes = await retryReq.close();
            await retryRes.drain<void>();
            expect(retryRes.statusCode, HttpStatus.serviceUnavailable);
            expect(upstreamRequestCount, countAfterCancel);
          } finally {
            client.close(force: true);
            await proxy.resetForTesting();
            await upstream.close(force: true);
          }
        }, _RealHttpOverrides());
      },
    );
  });
}
