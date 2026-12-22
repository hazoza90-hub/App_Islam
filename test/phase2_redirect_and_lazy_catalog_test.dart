import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/services/redirect_url_cache.dart';
import 'package:islamic_app/screens/radio/video/services/smart_video_controller.dart';

void main() {
  group('RedirectUrlCache (45m RAM cache with auto-invalidation)', () {
    late DateTime now;
    final cache = RedirectUrlCache();

    setUp(() {
      now = DateTime(2026, 12, 22, 12, 0, 0);
      cache.resetForTesting();
      cache.configureForTest(clock: () => now);
    });

    tearDown(cache.resetForTesting);

    test('matches only archive.org /download/ and /stream/ URLs', () {
      expect(
        RedirectUrlCache.isCacheableRedirectSource(
          'https://archive.org/download/item/file.mp4',
        ),
        isTrue,
      );
      expect(
        RedirectUrlCache.isCacheableRedirectSource(
          'https://www.archive.org/stream/item/audio.mp3',
        ),
        isTrue,
      );
      expect(
        RedirectUrlCache.isCacheableRedirectSource(
          'https://dn710807.ca.archive.org/0/items/item/file.mp4',
        ),
        isFalse,
      );
      expect(
        RedirectUrlCache.isCacheableRedirectSource(
          'https://backup.qurango.net/radio/test',
        ),
        isFalse,
      );
    });

    test('stores redirect, expires after 45 minutes, and invalidates on failure', () {
      const orig = 'https://archive.org/download/Minshawy-Videos/test.mp4';
      const resolved =
          'https://dn720402.ca.archive.org/0/items/Minshawy-Videos/test.mp4';

      expect(cache.resolveForRequest(orig), orig);
      cache.put(orig, resolved);
      expect(cache.getCached(orig), resolved);
      expect(cache.resolveForRequest(orig), resolved);

      // Still valid at 44m59s
      now = now.add(const Duration(minutes: 44, seconds: 59));
      expect(cache.getCached(orig), resolved);

      // Expired at 45m
      now = now.add(const Duration(seconds: 1));
      expect(cache.getCached(orig), isNull);
      expect(cache.resolveForRequest(orig), orig);

      // InvalidateIfMatches clears only matching target
      cache.put(orig, resolved);
      cache.invalidateIfMatches(orig, 'https://other.example.com/a.mp4');
      expect(cache.getCached(orig), resolved);
      cache.invalidateIfMatches(orig, resolved);
      expect(cache.getCached(orig), isNull);
    });

    test('SmartVideoController caches resolvedUrl emitted by native ExoPlayer', () {
      const orig = 'https://archive.org/download/movie/EP001.mp4';
      const resolved = 'https://dn710807.ca.archive.org/0/items/movie/EP001.mp4';

      final controller = SmartVideoController.networkUrl(Uri.parse(orig));
      addTearDown(controller.dispose);

      controller.applyNativeEventForTest(<String, dynamic>{
        'playerId': 1,
        'isInitialized': true,
        'resolvedUrl': resolved,
        'durationMs': 100000,
      });

      expect(cache.getCached(orig), resolved);
    });

    test('evicts oldest entry when exceeding maxEntries', () {
      for (var i = 0; i < RedirectUrlCache.maxEntries + 5; i++) {
        cache.put(
          'https://archive.org/download/item_$i/video_$i.mp4',
          'https://dn1.ca.archive.org/0/items/item_$i/video_$i.mp4',
        );
      }
      expect(cache.length, RedirectUrlCache.maxEntries);
      expect(cache.itemPrefixCount, RedirectUrlCache.maxItemPrefixes);
      expect(
        cache.getCached('https://archive.org/download/item_0/video_0.mp4'),
        isNull,
      );
      expect(
        cache.getCached(
          'https://archive.org/download/item_${RedirectUrlCache.maxEntries + 4}/video_${RedirectUrlCache.maxEntries + 4}.mp4',
        ),
        isNotNull,
      );
    });

    test('reuses archive.org item prefix across sibling episodes and invalidates on mismatch', () {
      const ep1 =
          'https://archive.org/download/movie-tafseer-alsha3rawi-video-full/EP001.mp4';
      const ep1Resolved =
          'https://dn710807.ca.archive.org/0/items/movie-tafseer-alsha3rawi-video-full/EP001.mp4';
      const ep8 =
          'https://archive.org/download/movie-tafseer-alsha3rawi-video-full/EP008.mp4';
      const ep8Predicted =
          'https://dn710807.ca.archive.org/0/items/movie-tafseer-alsha3rawi-video-full/EP008.mp4';

      cache.put(ep1, ep1Resolved);
      expect(cache.itemPrefixCount, 1);
      // Sibling episode skips 302 hop immediately via cached item prefix.
      expect(cache.getCached(ep8), ep8Predicted);
      expect(cache.resolveForRequest(ep8), ep8Predicted);

      // Different item does NOT reuse that prefix.
      const other = 'https://archive.org/download/other-item/001.mp3';
      expect(cache.getCached(other), isNull);
      expect(cache.resolveForRequest(other), other);

      // Failing with the predicted prefix URL invalidates the item prefix safely.
      cache.invalidateIfMatches(ep8, ep8Predicted);
      expect(cache.itemPrefixCount, 0);
      expect(cache.getCached(ep8), isNull);
      expect(cache.resolveForRequest(ep8), ep8);
    });

    test('item prefix expires cleanly at 45 minutes', () {
      const ep1 = 'https://archive.org/download/reciter-x/001.mp3';
      const ep1Resolved =
          'https://dn711109.ca.archive.org/0/items/reciter-x/001.mp3';
      const ep2 = 'https://archive.org/download/reciter-x/002.mp3';

      cache.put(ep1, ep1Resolved);
      now = now.add(const Duration(minutes: 45));
      expect(cache.getCached(ep2), isNull);
      expect(cache.resolveForRequest(ep2), ep2);
    });
  });

  group('RecitationCategoriesData lazy catalog & manifest fallback', () {
    setUp(() {
      RecitationCategoriesData.resetForTesting();
    });

    tearDown(() {
      RecitationCategoriesData.resetForTesting();
    });

    test('categoryIdFromCatalogPath resolves content, YouTube, and alias paths', () {
      expect(
        RecitationCategoriesData.categoryIdFromCatalogPath(
          'menshawy/1_menshawy.json',
        ),
        'menshawy',
      );
      expect(
        RecitationCategoriesData.categoryIdFromCatalogPath(
          'DR_Zaker_Naik/DR_Zaker_Naik.videos.json',
        ),
        'DR_Zaker_Naik',
      );
      expect(
        RecitationCategoriesData.categoryIdFromCatalogPath(
          'haythem_talaat/haythem_talaat.shorts.json',
        ),
        'haytham_talaat',
      );
    });

    test('parseCatalogEntries handles manifest map, manifest list, and index.json', () {
      final fromManifestMap = RecitationCategoriesData.parseCatalogEntries({
        'version': 2,
        'files': {
          'alshaarawy/1_alshaarawy.json': {
            'title': 'الشعراوي',
            'emoji': '🎙️',
            'categoryId': 'alshaarawy',
          },
          'telawat_1/telawat_1.videos.json': {
            'title': 'تلاوات',
          },
        },
      });
      expect(fromManifestMap.length, 2);
      expect(fromManifestMap.first.path, 'alshaarawy/1_alshaarawy.json');
      expect(fromManifestMap.first.title, 'الشعراوي');
      expect(fromManifestMap.first.emoji, '🎙️');

      final fromManifestList = RecitationCategoriesData.parseCatalogEntries({
        'files': [
          {'path': 'menshawy/1_menshawy.json', 'title': 'المنشاوي'},
        ],
      });
      expect(fromManifestList.length, 1);
      expect(fromManifestList.first.title, 'المنشاوي');

      final fromIndexJson = RecitationCategoriesData.parseCatalogEntries({
        'files': [
          'menshawy/1_menshawy.json',
          'telawat_1/telawat_1.videos.json',
        ],
      });
      expect(fromIndexJson.length, 2);
      expect(fromIndexJson.first.path, 'menshawy/1_menshawy.json');
      expect(fromIndexJson.first.title, isNull);
    });

    test('tracks pending lazy categories and background sync pause state', () {
      RecitationCategoriesData.registerCatalogForTest({
        'menshawy': ['menshawy/1_menshawy.json'],
        'haythem_talaat': ['haytham_talaat/haytham_talaat.videos.json'],
      });
      expect(RecitationCategoriesData.hasPendingRemoteFiles('menshawy'), isTrue);
      expect(
        RecitationCategoriesData.hasPendingRemoteFiles('haytham_talaat'),
        isTrue,
      );
      expect(RecitationCategoriesData.hasPendingRemoteFiles('unknown'), isFalse);

      expect(RecitationCategoriesData.isBackgroundSyncPaused, isFalse);
      RecitationCategoriesData.pauseBackgroundSync();
      expect(RecitationCategoriesData.isBackgroundSyncPaused, isTrue);
      RecitationCategoriesData.resumeBackgroundSync();
      expect(RecitationCategoriesData.isBackgroundSyncPaused, isFalse);
    });
  });
}
