import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';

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
      // 2 من .live.json + 2 جديدة من .videos.json (مع إزالة التكرار liveId002) = 4
      expect(merged.items.length, 4);

      for (final item in merged.items) {
        expect(item.videoUrl, isNotNull);
        expect(item.videoUrl, isNotEmpty);
        expect(item.videoSource, VideoSource.youtube);
        expect(item.mediaType, MediaType.video);
      }

      expect(
        merged.items.map((e) => e.videoUrl).toSet(),
        equals({
          'https://www.youtube.com/watch?v=liveId001',
          'https://www.youtube.com/watch?v=liveId002',
          'https://www.youtube.com/watch?v=vidId001',
          'https://www.youtube.com/watch?v=vidId002',
        }),
      );
    },
  );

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
}
