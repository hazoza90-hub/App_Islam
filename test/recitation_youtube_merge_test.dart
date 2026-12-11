import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    RecitationCategoriesData.resetForTesting();
  });

  test(
    'merges flat Hugging Face YouTube files for same channel without overwriting and keeps media fields',
    () async {
      final liveCat = RecitationCategory.fromJson({
        'id': 'channel_abc',
        'title': 'قناة القرآن',
        'emoji': '📺',
        'description': 'بث مباشر وفيديوهات',
        'gradientColors': ['#8B0000', '#FF6347'],
        'items': [
          {
            'title': 'بث مباشر 1',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=liveId001',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'بث مباشر 2',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=liveId002',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
        ],
      });

      final videosCat = RecitationCategory.fromJson({
        'id': 'channel_abc',
        'title': 'قناة القرآن',
        'emoji': '📺',
        'description': 'بث مباشر وفيديوهات',
        'gradientColors': ['#8B0000', '#FF6347'],
        'items': [
          {
            'title': 'فيديو 1',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=vidId001',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'فيديو 2',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=vidId002',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'بث مباشر 2 (مكرر)',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=liveId002',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
        ],
      });

      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        liveCat,
        sourceCacheFileName: 'hf_yt_channel_abc.live.json',
      );
      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        videosCat,
        sourceCacheFileName: 'hf_yt_channel_abc.videos.json',
      );

      final categories = RecitationCategoriesData.current;
      expect(categories.length, 1);

      final merged = categories.first;
      // العناصر المسطحة تُطوى داخل المجلدات القياسية (فيديوهات 🎙️ + بث مباشر 🔴) بدون عناصر مبعثرة
      expect(merged.items.every((item) => item.hasSubItems), isTrue);
      expect(merged.items.map((e) => e.emoji).toList(), equals(['🎙️', '🔴']));

      final allSubItems =
          merged.items.expand((group) => group.subItems ?? const []).toList();
      // 2 من .live.json + 2 جديدة من .videos.json (مع إزالة التكرار liveId002) = 4
      expect(allSubItems.length, 4);

      for (final sub in allSubItems) {
        expect(sub.videoUrl, isNotNull);
        expect(sub.videoUrl, isNotEmpty);
        expect(sub.videoSource, VideoSource.youtube);
        expect(sub.mediaType, MediaType.video);
        expect(sub.hasPlayableAudio, isFalse);
      }

      expect(
        allSubItems.map((e) => e.videoUrl).toSet(),
        equals({
          'https://www.youtube.com/watch?v=liveId001',
          'https://www.youtube.com/watch?v=liveId002',
          'https://www.youtube.com/watch?v=vidId001',
          'https://www.youtube.com/watch?v=vidId002',
        }),
      );
    },
  );

  test('normalizes duplicate channel ID aliases like haythem_talaat', () async {
    expect(
      RecitationCategoriesData.canonicalCategoryId('haythem_talaat'),
      'haytham_talaat',
    );
    expect(
      RecitationCategoriesData.canonicalCategoryId('haytham_talaat'),
      'haytham_talaat',
    );

    final firstCat = RecitationCategory.fromJson({
      'id': 'haythem_talaat',
      'title': 'هيثم طلعت',
      'emoji': '🎥',
      'description': 'قناة د. هيثم طلعت',
      'gradientColors': ['#8B0000', '#FF6347'],
      'items': [
        {
          'title': 'فيديو قديم',
          'subtitle': 'يوتيوب',
          'emoji': '',
          'videoUrl': 'https://www.youtube.com/watch?v=ht001',
          'videoSource': 'youtube',
          'mediaType': 'video',
        },
      ],
    });

    final secondCat = RecitationCategory.fromJson({
      'id': 'haytham_talaat',
      'title': 'د. هيثم طلعت',
      'emoji': '🎥',
      'description': 'قناة د. هيثم طلعت',
      'gradientColors': ['#8B0000', '#FF6347'],
      'items': [
        {
          'title': 'فيديو قصير',
          'subtitle': 'يوتيوب',
          'emoji': '',
          'videoUrl': 'https://www.youtube.com/shorts/htShort1',
          'videoSource': 'youtube',
          'mediaType': 'video',
        },
      ],
    });

    await RecitationCategoriesData.mergeYouTubeCategoryForTest(
      firstCat,
      sourceCacheFileName: 'hf_yt_haythem_talaat.videos.json',
    );
    await RecitationCategoriesData.mergeYouTubeCategoryForTest(
      secondCat,
      sourceCacheFileName: 'hf_yt_haytham_talaat.shorts.json',
    );

    expect(RecitationCategoriesData.current.length, 1);
    final merged = RecitationCategoriesData.current.single;
    expect(merged.id, 'haytham_talaat');
    expect(merged.items.map((e) => e.emoji).toList(), equals(['🎙️', '📱']));
  });

  test(
    'merges grouped YouTube items by emoji and preserves subItems and metadata',
    () async {
      final liveGroupCat = RecitationCategory.fromJson({
        'id': 'channel_grouped',
        'title': 'قناة مجمعة',
        'emoji': '🎥',
        'description': 'مجموعات يوتيوب',
        'gradientColors': ['#8B0000', '#FF6347'],
        'items': [
          {
            'title': 'بثوث مباشرة',
            'subtitle': 'يوتيوب',
            'emoji': '🔴',
            'videoUrl': 'https://www.youtube.com/watch?v=grpLive1',
            'videoSource': 'youtube',
            'mediaType': 'video',
            'subItems': [
              {
                'title': 'بث 1',
                'subtitle': 'قناة مجمعة',
                'emoji': '🔴',
                'audioUrl': '',
                'videoUrl': 'https://www.youtube.com/watch?v=grpLive1',
                'videoSource': 'youtube',
                'mediaType': 'video',
              },
            ],
          },
        ],
      });

      final videosGroupCat = RecitationCategory.fromJson({
        'id': 'channel_grouped',
        'title': 'قناة مجمعة',
        'emoji': '🎥',
        'description': 'مجموعات يوتيوب',
        'gradientColors': ['#8B0000', '#FF6347'],
        'items': [
          {
            'title': 'فيديوهات',
            'subtitle': 'يوتيوب',
            'emoji': '🎙️',
            'videoUrl': 'https://www.youtube.com/watch?v=grpVid1',
            'videoSource': 'youtube',
            'mediaType': 'video',
            'subItems': [
              {
                'title': 'فيديو 1',
                'subtitle': 'قناة مجمعة',
                'emoji': '🎙️',
                'audioUrl': '',
                'videoUrl': 'https://www.youtube.com/watch?v=grpVid1',
                'videoSource': 'youtube',
                'mediaType': 'video',
              },
            ],
          },
        ],
      });

      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        liveGroupCat,
        sourceCacheFileName: 'hf_yt_channel_grouped.live.json',
      );
      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        videosGroupCat,
        sourceCacheFileName: 'hf_yt_channel_grouped.videos.json',
      );

      final merged = RecitationCategoriesData.current.single;
      expect(merged.items.length, 2);
      for (final group in merged.items) {
        expect(group.hasSubItems, isTrue);
        expect(group.videoUrl, isNotNull);
        expect(group.videoSource, VideoSource.youtube);
        expect(group.mediaType, MediaType.video);
      }
    },
  );

  test(
    'normalizeLoadedCategoryForTest folds legacy cached flat YouTube items and canonicalizes haythem_talaat',
    () {
      final legacyCached = RecitationCategory.fromJson({
        'id': 'haythem_talaat',
        'title': 'هيثم طلعت',
        'emoji': '🎥',
        'description': 'كاش قديم قبل التحديث',
        'gradientColors': ['#8B0000', '#FF6347'],
        'items': [
          {
            'title': 'فيديو طويل 1',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=legacyVid1',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'مقطع قصير #shorts',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/shorts/legacyShort1',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'بث مباشر قديم',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=legacyLive1',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'فيديو طويل 1 مكرر',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=legacyVid1',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
        ],
      });

      final normalized = RecitationCategoriesData.normalizeLoadedCategoryForTest(
        legacyCached,
      );

      expect(normalized.id, 'haytham_talaat');
      expect(normalized.items.every((i) => i.hasSubItems), isTrue);
      expect(normalized.items.map((e) => e.emoji).toList(), equals(['🎙️', '📱', '🔴']));

      final totalSubs =
          normalized.items.expand((g) => g.subItems ?? const []).toList();
      expect(totalSubs.length, 3);
      expect(totalSubs.every((s) => s.hasPlayableAudio == false), isTrue);
    },
  );

  test(
    'merges zein_khaira_allah same-emoji groups + videos.json (Dec 2026) + undated legacy youtube.json keeping Dec 2026 newest first',
    () async {
      final initialSameEmojiCat = RecitationCategory.fromJson({
        'id': 'zein_khaira_allah',
        'title': 'الشيخ الزين محمد أحمد',
        'emoji': '🎥',
        'description': 'قناة الشيخ الزين',
        'gradientColors': ['#1B4332', '#2D6A4F'],
        'items': [
          {
            'title': 'فيديوهات الشيخ الزين',
            'subtitle': 'يوتيوب',
            'emoji': '🎙️',
            'subItems': [
              {
                'title': 'تلاوة قديمة مؤرخة',
                'subtitle': 'يوتيوب',
                'emoji': '🎙️',
                'audioUrl': '',
                'videoUrl': 'https://www.youtube.com/watch?v=zeinOldDate01',
                'videoSource': 'youtube',
                'mediaType': 'video',
                'publishedAt': '2025-06-01T10:00:00Z',
              },
            ],
          },
          {
            'title': 'شورتس — الشيخ الزين',
            'subtitle': 'يوتيوب',
            'emoji': '🎙️',
            'subItems': [
              {
                'title': 'مقطع قصير',
                'subtitle': 'يوتيوب',
                'emoji': '🎙️',
                'audioUrl': '',
                'videoUrl': 'https://www.youtube.com/shorts/zeinShort01',
                'videoSource': 'youtube',
                'mediaType': 'video',
                'publishedAt': '2026-11-10T10:00:00Z',
              },
            ],
          },
          {
            'title': 'بثوث مباشرة — الشيخ الزين',
            'subtitle': 'يوتيوب',
            'emoji': '🎙️',
            'subItems': [
              {
                'title': 'بث الفجر المباشر',
                'subtitle': 'يوتيوب',
                'emoji': '🎙️',
                'audioUrl': '',
                'videoUrl': 'https://www.youtube.com/watch?v=zeinLive01',
                'videoSource': 'youtube',
                'mediaType': 'video',
                'isLive': true,
                'publishedAt': '2026-11-20T05:00:00Z',
              },
            ],
          },
        ],
      });

      final decVideosCat = RecitationCategory.fromJson({
        'id': 'zein_khair_allah',
        'title': 'الشيخ الزين محمد أحمد',
        'emoji': '🎥',
        'description': 'فيديوهات حديثة',
        'gradientColors': ['#1B4332', '#2D6A4F'],
        'items': [
          {
            'title': 'إصدار 5 ديسمبر 2026',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=zeinDec05',
            'videoSource': 'youtube',
            'mediaType': 'video',
            'publishedAt': '2026-12-05T12:00:00Z',
          },
          {
            'title': 'إصدار 10 ديسمبر 2026',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=zeinDec10',
            'videoSource': 'youtube',
            'mediaType': 'video',
            'publishedAt': '2026-12-10T18:30:00Z',
          },
        ],
      });

      final legacyUndatedCat = RecitationCategory.fromJson({
        'id': 'zein_khair_allah',
        'title': 'الشيخ الزين محمد أحمد',
        'emoji': '🎥',
        'description': 'أرشيف قديم بلا تاريخ',
        'gradientColors': ['#1B4332', '#2D6A4F'],
        'items': [
          {
            'title': 'إصدار 10 ديسمبر 2026 (نسخة بلا تاريخ)',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=zeinDec10',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
          {
            'title': 'فيديو قديم بلا تاريخ',
            'subtitle': 'يوتيوب',
            'emoji': '',
            'videoUrl': 'https://www.youtube.com/watch?v=zeinLegacyNoDate',
            'videoSource': 'youtube',
            'mediaType': 'video',
          },
        ],
      });

      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        initialSameEmojiCat,
        sourceCacheFileName: 'hf_yt_zein_khaira_allah.json',
      );
      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        decVideosCat,
        sourceCacheFileName: 'hf_yt_zein_khair_allah.videos.json',
      );
      await RecitationCategoriesData.mergeYouTubeCategoryForTest(
        legacyUndatedCat,
        sourceCacheFileName: 'hf_yt_zein_khair_allah.youtube.json',
      );

      expect(RecitationCategoriesData.canonicalCategoryId('iyad_alqunebi'), 'iyad_alqunibi');
      expect(RecitationCategoriesData.canonicalCategoryId('zein_khaira_allah'), 'zein_khair_allah');

      expect(RecitationCategoriesData.current.length, 1);
      final merged = RecitationCategoriesData.current.single;
      expect(merged.id, 'zein_khair_allah');
      expect(merged.items.map((g) => g.emoji).toList(), equals(['🎙️', '📱', '🔴']));

      final videosGroup = merged.items.firstWhere((g) => g.emoji == '🎙️');
      final videoIds =
          videosGroup.subItems!
              .map((s) => Uri.parse(s.videoUrl!).queryParameters['v'])
              .toList();
      expect(
        videoIds,
        equals([
          'zeinDec10',
          'zeinDec05',
          'zeinOldDate01',
          'zeinLegacyNoDate',
        ]),
      );
      expect(videosGroup.subItems!.first.publishedAt, '2026-12-10T18:30:00Z');
    },
  );

  test(
    'migrateCacheSchemaForTest clears stale YouTube/etag cache on older schema version and keeps audio cache',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('recitations_schema_test_');
      try {
        final staleFiles = [
          'etags.json',
          'hf_yt_merged_files.json',
          'youtube_zein_khaira_allah.json',
          'youtube_iyad_alqunebi.json',
          'youtube_haythem_talaat.json',
          'hf_yt_zein.videos.json',
        ];
        for (final name in staleFiles) {
          await File('${tempDir.path}${Platform.pathSeparator}$name')
              .writeAsString('{}');
        }
        final audioCacheFile = File(
          '${tempDir.path}${Platform.pathSeparator}recitations_audio.json',
        );
        await audioCacheFile.writeAsString('[]');

        SharedPreferences.setMockInitialValues({
          'recitations_cache_schema_version': 1,
        });

        final migrated = await RecitationCategoriesData.migrateCacheSchemaForTest(
          cacheDir: tempDir,
        );
        expect(migrated, isTrue);

        for (final name in staleFiles) {
          expect(
            File('${tempDir.path}${Platform.pathSeparator}$name').existsSync(),
            isFalse,
            reason: '$name should be deleted during migration',
          );
        }
        expect(audioCacheFile.existsSync(), isTrue);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt('recitations_cache_schema_version'), 2);

        // Fresh file saved after migration must not be deleted on second launch
        final freshYt = File(
          '${tempDir.path}${Platform.pathSeparator}youtube_zein_khair_allah.json',
        );
        await freshYt.writeAsString('{}');

        final secondRun = await RecitationCategoriesData.migrateCacheSchemaForTest(
          cacheDir: tempDir,
        );
        expect(secondRun, isFalse);
        expect(freshYt.existsSync(), isTrue);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    },
  );
}
