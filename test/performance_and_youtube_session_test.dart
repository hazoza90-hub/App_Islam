import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/audio_player_factory.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/global_youtube_player_overlay.dart';
import 'package:islamic_app/screens/radio/video/widgets/smart_video_thumbnail.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';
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

        // Enter fullscreen (exercises IconButton, Slider, InkWell inside persistent viewport)
        session.enterFullscreen();
        await tester.pump();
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

        // Error overlay (exercises IconButton, ElevatedButton, OutlinedButton inside persistent viewport)
        session.simulateErrorForTest();
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Recover & minimize to floating mini bar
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
        expect(find.text('سورة الكهف'), findsWidgets);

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

        // Open YouTube on top of detail route, go fullscreen, and open speed menu
        await session.open(
          url: 'https://www.youtube.com/watch?v=abc123XYZ09',
          title: 'درس علمي',
          subtitle: 'القناة العلمية',
          primary: const Color(0xFF123C33),
        );
        session.simulateReadyForTest(duration: 300);
        session.enterFullscreen();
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

    test('computes bounded memCache dimensions and handles infinity safely', () {
      expect(CachedImageWidget.computeMemCacheDimension(48, 3.0), 144);
      expect(CachedImageWidget.computeMemCacheDimension(72, 4.0), 220);
      expect(CachedImageWidget.computeMemCacheDimension(180, 3.0), 400);
      expect(
        CachedImageWidget.computeMemCacheDimension(double.infinity, 2.0),
        isNull,
      );
      expect(CachedImageWidget.computeMemCacheDimension(null, 2.0), isNull);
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
    test('AudioLoadConfiguration uses fast start and deep archive.org buffer', () {
      final android =
          AudioPlayerFactory.defaultLoadConfiguration.androidLoadControl;
      expect(android, isNotNull);
      expect(
        android!.bufferForPlaybackDuration,
        const Duration(milliseconds: 1500),
      );
      expect(
        android.bufferForPlaybackAfterRebufferDuration,
        const Duration(milliseconds: 3000),
      );
      expect(android.minBufferDuration, const Duration(seconds: 30));
      expect(android.maxBufferDuration, const Duration(seconds: 90));
      expect(android.backBufferDuration, const Duration(seconds: 15));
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
  });
}
