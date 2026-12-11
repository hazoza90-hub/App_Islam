import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/audio_player_factory.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/smart_video_thumbnail.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

        // First back press exits fullscreen -> expanded
        expect(session.handleBackNavigation(), isTrue);
        expect(session.viewMode, YouTubePlayerViewMode.expanded);
        expect(session.webViewFullLoadCountForTest, 1);

        // Second back press minimizes -> floating mini player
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

        // Closing returns to hidden and clears state
        await session.close();
        expect(session.viewMode, YouTubePlayerViewMode.hidden);
        expect(session.videoId, isNull);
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
