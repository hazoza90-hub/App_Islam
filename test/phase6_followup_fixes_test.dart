import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/channels/services/feed_cache_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:islamic_app/screens/channels/shorts_player_screen.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Recitations instant card summary cache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('rec_cards_cache_test_');
      RecitationCategoriesData.resetForTesting(initialized: false);
    });

    tearDown(() async {
      RecitationCategoriesData.resetForTesting();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('loads card summaries with count/thumbnail and preserves hydrated items', () async {
      final summaryFile = File('${tempDir.path}/catalog_cards_cache.json');
      await summaryFile.writeAsString(
        '[{"id":"yasser_eldosari","title":"ياسر الدوسري","emoji":"🎙️","description":"تلاوات","gradientColors":[4279455306,4279203438],"itemCount":2,"thumbnailUrl":"https://example.com/thumb.jpg"}]',
      );

      final loaded = await RecitationCategoriesData.loadCardSummariesForTest(
        cacheDir: tempDir,
      );
      expect(loaded, 1);
      expect(RecitationCategoriesData.current.length, 1);
      expect(RecitationCategoriesData.current.first.items, isEmpty);
      expect(
        RecitationCategoriesData.cachedItemCount('yasser_eldosari'),
        2,
      );
      expect(
        RecitationCategoriesData.cachedThumbnailUrl('yasser_eldosari'),
        'https://example.com/thumb.jpg',
      );

      // Re-loading stubs must never wipe an already-hydrated category.
      final hydrated = RecitationCategory(
        id: 'yasser_eldosari',
        title: 'ياسر الدوسري',
        emoji: '🎙️',
        description: 'تلاوات',
        gradientColors: const [Color(0xFF134E4A), Color(0xFF0F766E)],
        items: [
          RecitationItem(
            title: 'سورة الفاتحة',
            subtitle: 'حفص',
            emoji: '📖',
            audioUrl: 'https://example.com/fatiha.mp3',
          ),
        ],
      );
      RecitationCategoriesData.emitForTesting([hydrated]);
      await RecitationCategoriesData.loadCardSummariesForTest(cacheDir: tempDir);
      expect(RecitationCategoriesData.current.first.items.length, 1);
    });
  });

  group('ShortsPlayerScreen safe WebView HTML', () {
    test('aligns host/origin, guards numeric reads, and supports reuse', () {
      final html = ShortsPlayerScreen.buildShortPlayerHtml('abc"123');
      expect(html, contains("host: 'https://www.youtube-nocookie.com'"));
      expect(html, contains("origin: 'https://www.youtube-nocookie.com'"));
      expect(html, contains('Number(player.getCurrentTime'));
      expect(html, contains('Number(player.getDuration'));
      expect(html, contains('window.ytLoadVideo'));
      expect(html, contains('if (st === 0 && player && player.seekTo'));
      expect(html, contains('cc_load_policy: 0'));
      expect(html, contains("unloadModule('captions')"));
      expect(html, contains('onApiChange'));
      // jsonEncode escapes the embedded quote safely.
      expect(html, contains(r'var activeVideoId = "abc\"123";'));
      expect(html, isNot(contains('flutter_inappwebview')));
    });
  });

  group('YouTubePlayerSession captions control', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      YouTubePlayerSession().resetForTesting();
    });

    tearDown(() {
      YouTubePlayerSession().resetForTesting();
    });

    test('disables captions by default and toggles cc_load_policy', () async {
      final session = YouTubePlayerSession();
      expect(session.captionsEnabled, isFalse);

      final offHtml = session.buildPlayerHtmlForTest('vidABC');
      expect(offHtml, contains('cc_load_policy: 0'));
      expect(offHtml, contains('var captionsEnabled = false;'));
      expect(offHtml, contains("unloadModule('captions')"));
      expect(offHtml, contains('window.ytSetCaptions'));

      await session.setCaptionsEnabled(true);
      expect(session.captionsEnabled, isTrue);
      final onHtml = session.buildPlayerHtmlForTest('vidABC');
      expect(onHtml, contains('cc_load_policy: 1'));
      expect(onHtml, contains('var captionsEnabled = true;'));
    });
  });

  group('FeedCacheService debounce', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FeedCacheService.resetForTesting();
    });

    tearDown(() {
      FeedCacheService.resetForTesting();
    });

    test('coalesces rapid saveFeed bursts into a single disk write', () async {
      final v1 = [
        YoutubeVideo(
          id: 'vid1',
          title: 'First',
          description: '',
          thumbnail: '',
          channelTitle: 'Ch1',
          channelId: 'c1',
          publishedAt: DateTime.utc(2026, 12, 22),
          viewCount: '10',
          likeCount: '1',
          duration: 'PT5M',
          url: 'https://www.youtube.com/watch?v=vid1',
        ),
      ];
      final v2 = [
        ...v1,
        YoutubeVideo(
          id: 'vid2',
          title: 'Second',
          description: '',
          thumbnail: '',
          channelTitle: 'Ch1',
          channelId: 'c1',
          publishedAt: DateTime.utc(2026, 12, 22, 1),
          viewCount: '20',
          likeCount: '2',
          duration: 'PT6M',
          url: 'https://www.youtube.com/watch?v=vid2',
        ),
      ];

      await FeedCacheService.saveFeed(
        videos: v1,
        shorts: const [],
        debounceOverride: const Duration(milliseconds: 60),
      );
      await FeedCacheService.saveFeed(
        videos: v2,
        shorts: const [],
        debounceOverride: const Duration(milliseconds: 60),
      );
      await FeedCacheService.saveFeed(
        videos: v2,
        shorts: const [],
        debounceOverride: const Duration(milliseconds: 60),
      );

      expect(FeedCacheService.writeCountForTesting, 0);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(FeedCacheService.writeCountForTesting, 1);

      expect(FeedCacheService.defaultSaveDebounce, const Duration(seconds: 15));
      final loaded = await FeedCacheService.loadFeed();
      expect(loaded, isNotNull);
      expect(loaded!.videos.length, 2);
      expect(loaded.videos.last.id, 'vid2');
      // Served from in-memory snapshot without hitting SharedPreferences again.
      expect(FeedCacheService.diskLoadCountForTesting, 0);
      final loaded2 = await FeedCacheService.loadFeed();
      expect(loaded2!.videos.length, 2);
      expect(FeedCacheService.diskLoadCountForTesting, 0);
    });
  });
}
