import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/channels/channels_screen.dart';
import 'package:islamic_app/screens/channels/services/channel_metadata_registry.dart';
import 'package:islamic_app/screens/channels/services/channels_feed_recommender_service.dart';
import 'package:islamic_app/screens/channels/services/user_interest_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

YoutubeVideo _makeVideo({
  required String id,
  required String channelId,
  required String channelTitle,
  required String title,
  String description = '',
  DateTime? publishedAt,
  String viewCount = '1000',
}) {
  return YoutubeVideo(
    id: id,
    title: title,
    description: description,
    thumbnail: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    channelTitle: channelTitle,
    channelId: channelId,
    publishedAt: publishedAt ?? DateTime.now().subtract(const Duration(days: 2)),
    viewCount: viewCount,
    likeCount: '10',
    commentCount: '2',
    duration: '12:34',
    url: 'https://www.youtube.com/watch?v=$id',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    UserInterestService.resetForTesting();
    await UserInterestService.init();
    await VideoHistoryService.clearAll();
    ChannelMetadataRegistry.resetForTesting();
    YouTubePlayerSession().resetForTesting();
    YouTubePlayerSession().configureForTest(testMode: true);
  });

  tearDown(() {
    YouTubePlayerSession().resetForTesting();
    ChannelMetadataRegistry.resetForTesting();
    UserInterestService.resetForTesting();
  });

  group('ChannelMetadataRegistry', () {
    test('feedTopics contains required chips and excludes حديثة', () {
      expect(
        ChannelMetadataRegistry.feedTopics,
        containsAll(<String>[
          'لك',
          'الكل',
          'قرآن وتفسير',
          'فقه وفتاوى',
          'عقيدة وسيرة',
          'مواعظ ورقائق',
          'محاضرات ودروس',
          'شبهات ومحاورات',
        ]),
      );
      expect(ChannelMetadataRegistry.feedTopics, isNot(contains('حديثة')));
      expect(ChannelMetadataRegistry.feedTopics, isNot(contains('فيديوهات حديثة')));
    });

    test('formats subscriber counts cleanly in Arabic YouTube style', () {
      expect(ChannelMetadataRegistry.formatSubscribers('369k'), '369K مشترك');
      expect(
        ChannelMetadataRegistry.formatSubscribers('5.68 مليون'),
        '5.68M مشترك',
      );
      expect(ChannelMetadataRegistry.formatSubscribers('1.24M'), '1.24M مشترك');
      expect(ChannelMetadataRegistry.formatSubscribers('12500'), '12.5K مشترك');
      expect(ChannelMetadataRegistry.formatSubscribers(''), '');
    });

    test('indexes and looks up scholar metadata by channelId, handle, and normalized name', () {
      ChannelMetadataRegistry.loadFromScholars(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 2,
          'name': 'الشيخ عثمان الخميس',
          'category': 'فقه وفتاوى',
          'image': 'https://example.com/othman.jpg',
          'platforms': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'يوتيوب',
              'icon': 'youtube',
              'handle': '@othmanalkamees',
              'channelId': 'UCWjCSGhmSGu0VLf2mPFS0Kg',
              'channel_image': 'https://example.com/othman_yt.jpg',
              'subscribers': '5.68 مليون',
            },
          ],
        },
      ]);

      final byId = ChannelMetadataRegistry.lookup(
        channelId: 'UCWjCSGhmSGu0VLf2mPFS0Kg',
      );
      expect(byId, isNotNull);
      expect(byId!.avatarUrl, 'https://example.com/othman_yt.jpg');
      expect(byId.subscribersFormatted, '5.68M مشترك');
      expect(byId.category, 'فقه وفتاوى');

      final byHandle = ChannelMetadataRegistry.lookup(handle: '@othmanalkamees');
      expect(byHandle?.channelId, 'UCWjCSGhmSGu0VLf2mPFS0Kg');

      // Loose Arabic name match without honorific prefix
      final byName = ChannelMetadataRegistry.lookup(channelTitle: 'عثمان الخميس');
      expect(byName?.channelId, 'UCWjCSGhmSGu0VLf2mPFS0Kg');
    });
  });

  group('UserInterestService', () {
    test('trackVideoWatch updates channel affinity and topic scores', () async {
      await UserInterestService.trackVideoWatch(
        videoId: 'vid_q1',
        channelId: 'UC_FAV',
        channelTitle: 'قناة مفضلة',
        videoTitle: 'تفسير سورة البقرة',
        description: 'قرآن وتفسير وتدبر آيات',
        watchedSeconds: 420,
        totalSeconds: 450,
        completed: true,
      );

      final affinity = UserInterestService.getChannelAffinity('UC_FAV');
      expect(affinity, isNotNull);
      expect(affinity!.totalWatchSeconds, 420);
      expect(affinity.completedVideos, 1);
      expect(affinity.avgWatchRatio, greaterThan(0.9));

      expect(UserInterestService.getChannelInterestScore('UC_FAV'), greaterThan(20));
      expect(UserInterestService.getTopicScore('quran'), greaterThan(0));
      expect(UserInterestService.getTopicScore('tafsir'), greaterThan(0));
    });

    test('trackVideoSkip hides video, lowers score, and undoVideoSkip reverses it', () async {
      await UserInterestService.trackVideoWatch(
        videoId: 'vid_a',
        channelId: 'UC_SKIP',
        channelTitle: 'قناة اختبار',
        videoTitle: 'درس فقه وحكم',
        description: 'فتوى',
        watchedSeconds: 100,
        totalSeconds: 200,
        completed: false,
      );
      final beforeScore = UserInterestService.getChannelInterestScore('UC_SKIP');

      await UserInterestService.trackVideoSkip(
        videoId: 'vid_skip_1',
        channelId: 'UC_SKIP',
        channelTitle: 'قناة اختبار',
        videoTitle: 'درس فقه وحكم',
        description: 'فتوى',
      );
      expect(UserInterestService.isVideoSkipped('vid_skip_1'), isTrue);
      final afterSkipScore =
          UserInterestService.getChannelInterestScore('UC_SKIP');
      expect(afterSkipScore, lessThan(beforeScore));

      await UserInterestService.undoVideoSkip(
        videoId: 'vid_skip_1',
        channelId: 'UC_SKIP',
        channelTitle: 'قناة اختبار',
      );
      expect(UserInterestService.isVideoSkipped('vid_skip_1'), isFalse);
      final afterUndoScore =
          UserInterestService.getChannelInterestScore('UC_SKIP');
      expect(afterUndoScore, closeTo(beforeScore, 0.01));
    });
  });

  group('ChannelsFeedRecommenderService', () {
    test('rewards high-interest channel instead of penalizing it and mixes 70/30 discovery', () async {
      // Strongly engage with UC_FAV1 and UC_FAV2
      for (int i = 0; i < 4; i++) {
        await UserInterestService.trackVideoClick(
          videoId: 'hist_f1_$i',
          channelId: 'UC_FAV1',
          channelTitle: 'Fav 1',
          videoTitle: 'محاضرة في السيرة',
          description: 'سيرة نبوية',
        );
        await UserInterestService.trackVideoWatch(
          videoId: 'hist_f1_$i',
          channelId: 'UC_FAV1',
          channelTitle: 'Fav 1',
          videoTitle: 'محاضرة في السيرة',
          description: 'سيرة نبوية',
          watchedSeconds: 600,
          totalSeconds: 600,
          completed: true,
        );
        await UserInterestService.trackVideoWatch(
          videoId: 'hist_f2_$i',
          channelId: 'UC_FAV2',
          channelTitle: 'Fav 2',
          videoTitle: 'درس في التزكية',
          description: 'موعظة',
          watchedSeconds: 500,
          totalSeconds: 550,
          completed: true,
        );
      }

      // Build pool with favorite + discovery channels
      final pool = <YoutubeVideo>[
        _makeVideo(id: 'f1_1', channelId: 'UC_FAV1', channelTitle: 'Fav 1', title: 'درس جديد 1'),
        _makeVideo(id: 'f1_2', channelId: 'UC_FAV1', channelTitle: 'Fav 1', title: 'درس جديد 2'),
        _makeVideo(id: 'f1_3', channelId: 'UC_FAV1', channelTitle: 'Fav 1', title: 'درس جديد 3'),
        _makeVideo(id: 'f2_1', channelId: 'UC_FAV2', channelTitle: 'Fav 2', title: 'درس جديد 4'),
        _makeVideo(id: 'f2_2', channelId: 'UC_FAV2', channelTitle: 'Fav 2', title: 'درس جديد 5'),
        _makeVideo(id: 'f2_3', channelId: 'UC_FAV2', channelTitle: 'Fav 2', title: 'درس جديد 6'),
        _makeVideo(id: 'd1_1', channelId: 'UC_DISC1', channelTitle: 'Disc 1', title: 'مقطع متنوع 1'),
        _makeVideo(id: 'd2_1', channelId: 'UC_DISC2', channelTitle: 'Disc 2', title: 'مقطع متنوع 2'),
        _makeVideo(id: 'd3_1', channelId: 'UC_DISC3', channelTitle: 'Disc 3', title: 'مقطع متنوع 3'),
        _makeVideo(id: 'd4_1', channelId: 'UC_DISC4', channelTitle: 'Disc 4', title: 'مقطع متنوع 4'),
      ];

      final feed = await ChannelsFeedRecommenderService.buildSmartFeed(
        pool: pool,
        shortsPool: const <YoutubeVideo>[],
        sessionSeed: 42,
        selectedTopic: ChannelMetadataRegistry.topicForYou,
      );

      // Deduplicated and preserves all 10 unique videos
      expect(feed.videos.map((v) => v.id).toSet().length, feed.videos.length);
      expect(feed.videos.length, 10);

      // Top item comes from a high-interest channel (NOT shuffled away!)
      expect(
        <String>{'UC_FAV1', 'UC_FAV2'},
        contains(feed.videos.first.channelId),
      );

      // Both favorite & discovery videos appear (70/30 mix)
      final favCount =
          feed.videos
              .where((v) => v.channelId == 'UC_FAV1' || v.channelId == 'UC_FAV2')
              .length;
      final discCount = feed.videos.length - favCount;
      expect(favCount, 6);
      expect(discCount, 4);

      // Strictly NO 2 consecutive videos from the same channel
      for (int i = 1; i < feed.videos.length; i++) {
        expect(
          feed.videos[i].channelId,
          isNot(feed.videos[i - 1].channelId),
          reason: 'Found consecutive same channel at index $i',
        );
      }
    });

    test('filters out skipped videos and supports topic filtering by keyword and scholar category', () async {
      await UserInterestService.trackVideoSkip(
        videoId: 'skip_me',
        channelId: 'UC_Q',
        channelTitle: 'قارئ',
        videoTitle: 'تلاوة خاشعة',
        description: 'قرآن',
      );

      final pool = <YoutubeVideo>[
        _makeVideo(
          id: 'skip_me',
          channelId: 'UC_Q',
          channelTitle: 'قارئ',
          title: 'تلاوة خاشعة',
        ),
        _makeVideo(
          id: 'quran_kw',
          channelId: 'UC_GEN',
          channelTitle: 'عام',
          title: 'تفسير سورة الكهف',
        ),
        _makeVideo(
          id: 'fiqh_cat',
          channelId: 'UC_FIQH',
          channelTitle: 'فقيه',
          title: 'حلقة اليوم',
        ),
      ];

      final quranFeed = await ChannelsFeedRecommenderService.buildSmartFeed(
        pool: pool,
        shortsPool: const <YoutubeVideo>[],
        sessionSeed: 1,
        selectedTopic: 'قرآن وتفسير',
        scholarCategories: const <String, String>{'UC_FIQH': 'فقه وفتاوى'},
      );
      expect(quranFeed.videos.map((v) => v.id).toList(), <String>['quran_kw']);

      final fiqhFeed = await ChannelsFeedRecommenderService.buildSmartFeed(
        pool: pool,
        shortsPool: const <YoutubeVideo>[],
        sessionSeed: 1,
        selectedTopic: 'فقه وفتاوى',
        scholarCategories: const <String, String>{'UC_FIQH': 'فقه وفتاوى'},
      );
      expect(fiqhFeed.videos.map((v) => v.id).toList(), <String>['fiqh_cat']);
    });
  });

  group('YouTubePlayerSession autoplay & watch progress reporting', () {
    test('reports watch progress on pause, completion (ended), and close', () async {
      final session = YouTubePlayerSession();
      final reports = <Map<String, dynamic>>[];

      session.watchProgressReporterForTest = ({
        required String videoId,
        required String channelId,
        required String channelTitle,
        required String videoTitle,
        required String description,
        required int watchedSeconds,
        required int totalSeconds,
        required int positionSeconds,
        required bool completed,
      }) {
        reports.add(<String, dynamic>{
          'videoId': videoId,
          'channelId': channelId,
          'watchedSeconds': watchedSeconds,
          'totalSeconds': totalSeconds,
          'positionSeconds': positionSeconds,
          'completed': completed,
        });
      };

      await session.open(
        url: 'https://www.youtube.com/watch?v=progVid0001',
        title: 'درس اختبار',
        subtitle: 'الشيخ',
        primary: const Color(0xFF0D9488),
        isChannelVideo: true,
        channelId: 'UC_PROG',
      );
      session.simulateReadyForTest(duration: 100);

      // Simulate watching to 45s then pausing
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'tick',
        'state': 1,
        'currentTime': 45.0,
        'duration': 100.0,
      });
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'state',
        'state': 2,
        'currentTime': 45.0,
        'duration': 100.0,
      });

      expect(reports, hasLength(1));
      expect(reports.first['watchedSeconds'], 45);
      expect(reports.first['completed'], isFalse);

      // Simulate video ending at 100s
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'state',
        'state': 0,
        'currentTime': 100.0,
        'duration': 100.0,
      });

      expect(reports, hasLength(2));
      expect(reports.last['watchedSeconds'], 55);
      expect(reports.last['completed'], isTrue);
    });

    test('triggers 5-second autoplay countdown on ended and opens suggested next video', () async {
      final session = YouTubePlayerSession();
      final nextVideo = _makeVideo(
        id: 'nextVid0002',
        channelId: 'UC_NEXT',
        channelTitle: 'قناة تالية',
        title: 'الفيديو التالي المقترح',
      );

      await session.open(
        url: 'https://www.youtube.com/watch?v=currVid0001',
        title: 'الفيديو الحالي',
        subtitle: 'قناة حالية',
        primary: const Color(0xFF0D9488),
        isChannelVideo: true,
        channelId: 'UC_CURR',
      );
      session.simulateReadyForTest(duration: 60);
      session.setSuggestedNextVideo(nextVideo);

      expect(session.autoplayNext, isTrue);
      expect(session.isEndedCountdownActive, isFalse);

      // Video ends -> countdown starts at 5
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'state',
        'state': 0,
        'currentTime': 60.0,
        'duration': 60.0,
      });

      expect(session.isEndedCountdownActive, isTrue);
      expect(session.endedCountdownSeconds, 5);

      // Cancel works
      session.cancelAutoplayCountdown();
      expect(session.isEndedCountdownActive, isFalse);

      // Restart countdown by toggling state again and letting it hit 0
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'state',
        'state': 1,
        'currentTime': 59.0,
        'duration': 60.0,
      });
      session.handleBridgePayloadForTest(<String, dynamic>{
        'type': 'state',
        'state': 0,
        'currentTime': 60.0,
        'duration': 60.0,
      });
      expect(session.endedCountdownSeconds, 5);

      for (int i = 0; i < 5; i++) {
        session.tickEndedCountdownForTest();
      }
      await Future<void>.delayed(Duration.zero);

      expect(session.isEndedCountdownActive, isFalse);
      expect(session.videoId, 'nextVid0002');
      expect(session.title, 'الفيديو التالي المقترح');
      expect(session.channelId, 'UC_NEXT');
    });

    test('open populates channelAvatarUrl and channelSubscribers from registry in 0ms', () async {
      ChannelMetadataRegistry.loadFromScholars(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 1,
          'name': 'الشيخ زين خير الله',
          'category': 'محاورات',
          'image': 'https://example.com/zain.jpg',
          'platforms': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'يوتيوب',
              'icon': 'youtube',
              'channelId': 'UCQKqsmz6fY_4l5ilNpJ5iSw',
              'channel_image': 'https://example.com/zain_yt.jpg',
              'subscribers': '369k',
            },
          ],
        },
      ]);

      final session = YouTubePlayerSession();
      await session.open(
        url: 'https://www.youtube.com/watch?v=metaTest001',
        title: 'حوار هام',
        subtitle: 'الشيخ زين خير الله',
        primary: const Color(0xFF0D9488),
        isChannelVideo: true,
        channelId: 'UCQKqsmz6fY_4l5ilNpJ5iSw',
      );

      expect(session.channelAvatarUrl, 'https://example.com/zain_yt.jpg');
      expect(session.channelSubscribers, '369K مشترك');
    });
  });

  group('Real-device polish & bug fixes', () {
    test('extractYoutubePlatformUrl supports url, link, channelId, and handle fallbacks', () {
      expect(
        ChannelMetadataRegistry.extractYoutubePlatformUrl(<String, dynamic>{
          'url': 'https://youtube.com/@direct',
          'link': 'https://youtube.com/@fallback',
        }),
        'https://youtube.com/@direct',
      );

      expect(
        ChannelMetadataRegistry.extractYoutubePlatformUrl(<String, dynamic>{
          'link': 'https://youtube.com/@fromlink',
          'channelId': 'UCWjCSGhmSGu0VLf2mPFS0Kg',
        }),
        'https://youtube.com/@fromlink',
      );

      expect(
        ChannelMetadataRegistry.extractYoutubePlatformUrl(<String, dynamic>{
          'channelId': 'UCWjCSGhmSGu0VLf2mPFS0Kg',
          'handle': '@othmanalkamees',
        }),
        'https://www.youtube.com/channel/UCWjCSGhmSGu0VLf2mPFS0Kg',
      );

      expect(
        ChannelMetadataRegistry.extractYoutubePlatformUrl(<String, dynamic>{
          'handle': 'othmanalkamees',
        }),
        'https://www.youtube.com/@othmanalkamees',
      );

      expect(
        ChannelMetadataRegistry.extractYoutubePlatformUrl(<String, dynamic>{}),
        '',
      );
    });

    test('mergeVideoMetadataLists preserves duration and higher viewCount from channel-page scrape', () {
      final rssDate = DateTime(2026, 12, 20, 14, 0);
      final rssVideos = <YoutubeVideo>[
        YoutubeVideo(
          id: 'vid_merge_1',
          title: 'درس من RSS',
          description: 'وصف كامل من RSS',
          thumbnail: 'https://i.ytimg.com/vi/vid_merge_1/hqdefault.jpg',
          channelTitle: 'قناة الشيخ',
          channelId: 'UC_CH1',
          publishedAt: rssDate,
          viewCount: '120',
          likeCount: '0',
          commentCount: '0',
          duration: '',
          url: 'https://www.youtube.com/watch?v=vid_merge_1',
        ),
        YoutubeVideo(
          id: 'vid_rss_only',
          title: 'فيديو RSS فقط',
          description: '',
          thumbnail: 'https://i.ytimg.com/vi/vid_rss_only/hqdefault.jpg',
          channelTitle: 'قناة الشيخ',
          channelId: 'UC_CH1',
          publishedAt: rssDate,
          viewCount: '50',
          likeCount: '0',
          commentCount: '0',
          duration: '',
          url: 'https://www.youtube.com/watch?v=vid_rss_only',
        ),
      ];

      final pageVideos = <YoutubeVideo>[
        YoutubeVideo(
          id: 'vid_merge_1',
          title: 'درس من الصفحة',
          description: '',
          thumbnail: '',
          channelTitle: 'قناة الشيخ',
          channelId: 'UC_CH1',
          publishedAt: rssDate.subtract(const Duration(days: 1)),
          viewCount: '5420',
          likeCount: '250',
          commentCount: '18',
          duration: '15:42',
          url: 'https://www.youtube.com/watch?v=vid_merge_1',
        ),
        YoutubeVideo(
          id: 'vid_page_only',
          title: 'فيديو الصفحة فقط',
          description: '',
          thumbnail: 'https://i.ytimg.com/vi/vid_page_only/hqdefault.jpg',
          channelTitle: 'قناة الشيخ',
          channelId: 'UC_CH1',
          publishedAt: rssDate.subtract(const Duration(days: 3)),
          viewCount: '9800',
          likeCount: '0',
          commentCount: '0',
          duration: '08:10',
          url: 'https://www.youtube.com/watch?v=vid_page_only',
        ),
      ];

      final merged = YoutubeService.mergeVideoMetadataLists(
        primary: rssVideos,
        secondary: pageVideos,
      );

      expect(merged, hasLength(3));
      final first = merged.firstWhere((v) => v.id == 'vid_merge_1');
      expect(first.duration, '15:42');
      expect(first.viewCount, '5420');
      expect(first.likeCount, '250');
      expect(first.description, 'وصف كامل من RSS');
      expect(first.publishedAt, rssDate);

      final pageOnly = merged.firstWhere((v) => v.id == 'vid_page_only');
      expect(pageOnly.duration, '08:10');
    });

    test('deprioritizeShown rotates unseen videos to the top while preserving 70/30 balance', () async {
      // Build affinity for two favorite channels
      for (int i = 0; i < 3; i++) {
        await UserInterestService.trackVideoWatch(
          videoId: 'seed_fav_$i',
          channelId: 'UC_FAV_A',
          channelTitle: 'Fav A',
          videoTitle: 'درس في السيرة',
          description: 'سيرة',
          watchedSeconds: 500,
          totalSeconds: 500,
          completed: true,
        );
        await UserInterestService.trackVideoWatch(
          videoId: 'seed_fav_b_$i',
          channelId: 'UC_FAV_B',
          channelTitle: 'Fav B',
          videoTitle: 'درس في العقيدة',
          description: 'عقيدة',
          watchedSeconds: 500,
          totalSeconds: 500,
          completed: true,
        );
      }

      // Mark older top videos as shown in previous session
      await VideoHistoryService.markManyAsShown(<String>[
        'fav_a_shown',
        'fav_b_shown',
        'disc_1_shown',
      ]);

      final now = DateTime.now();
      final pool = <YoutubeVideo>[
        // Shown favorites (slightly newer)
        _makeVideo(id: 'fav_a_shown', channelId: 'UC_FAV_A', channelTitle: 'Fav A', title: 'قديم 1', publishedAt: now.subtract(const Duration(hours: 2))),
        _makeVideo(id: 'fav_b_shown', channelId: 'UC_FAV_B', channelTitle: 'Fav B', title: 'قديم 2', publishedAt: now.subtract(const Duration(hours: 3))),
        // Fresh unseen favorites
        _makeVideo(id: 'fav_a_fresh', channelId: 'UC_FAV_A', channelTitle: 'Fav A', title: 'جديد 1', publishedAt: now.subtract(const Duration(days: 2))),
        _makeVideo(id: 'fav_b_fresh', channelId: 'UC_FAV_B', channelTitle: 'Fav B', title: 'جديد 2', publishedAt: now.subtract(const Duration(days: 2))),
        _makeVideo(id: 'fav_a_fresh2', channelId: 'UC_FAV_A', channelTitle: 'Fav A', title: 'جديد 3', publishedAt: now.subtract(const Duration(days: 2))),
        _makeVideo(id: 'fav_b_fresh2', channelId: 'UC_FAV_B', channelTitle: 'Fav B', title: 'جديد 4', publishedAt: now.subtract(const Duration(days: 2))),
        // Discovery (1 shown, 3 fresh)
        _makeVideo(id: 'disc_1_shown', channelId: 'UC_DISC_1', channelTitle: 'Disc 1', title: 'اكتشاف قديم', publishedAt: now.subtract(const Duration(hours: 1))),
        _makeVideo(id: 'disc_2_fresh', channelId: 'UC_DISC_2', channelTitle: 'Disc 2', title: 'اكتشاف جديد 1', publishedAt: now.subtract(const Duration(days: 2))),
        _makeVideo(id: 'disc_3_fresh', channelId: 'UC_DISC_3', channelTitle: 'Disc 3', title: 'اكتشاف جديد 2', publishedAt: now.subtract(const Duration(days: 2))),
        _makeVideo(id: 'disc_4_fresh', channelId: 'UC_DISC_4', channelTitle: 'Disc 4', title: 'اكتشاف جديد 3', publishedAt: now.subtract(const Duration(days: 2))),
      ];

      final feed = await ChannelsFeedRecommenderService.buildSmartFeed(
        pool: pool,
        shortsPool: const <YoutubeVideo>[],
        sessionSeed: 77,
        deprioritizeShown: true,
      );

      // All top 5 items should be unseen fresh videos (shown videos pushed down)
      for (final v in feed.videos.take(5)) {
        expect(
          VideoHistoryService.isShown(v.id),
          isFalse,
          reason: 'Expected fresh video before shown video, got ${v.id}',
        );
      }

      // 70/30 interest/discovery balance preserved (top 10 has both groups)
      final favCount =
          feed.videos
              .where((v) => v.channelId == 'UC_FAV_A' || v.channelId == 'UC_FAV_B')
              .length;
      final discCount = feed.videos.length - favCount;
      expect(favCount, 6);
      expect(discCount, 4);
    });

    test('shouldRotateFeedOnReturn enforces 2-minute threshold', () {
      final base = DateTime(2026, 12, 22, 12, 0, 0);

      expect(
        ChannelsScreen.shouldRotateFeedOnReturn(leftAt: null, now: base),
        isFalse,
      );
      expect(
        ChannelsScreen.shouldRotateFeedOnReturn(
          leftAt: base,
          now: base.add(const Duration(seconds: 5)),
        ),
        isFalse,
      );
      expect(
        ChannelsScreen.shouldRotateFeedOnReturn(
          leftAt: base,
          now: base.add(const Duration(seconds: 119)),
        ),
        isFalse,
      );
      expect(
        ChannelsScreen.shouldRotateFeedOnReturn(
          leftAt: base,
          now: base.add(const Duration(minutes: 2)),
        ),
        isTrue,
      );
      expect(
        ChannelsScreen.shouldRotateFeedOnReturn(
          leftAt: base,
          now: base.add(const Duration(minutes: 5)),
        ),
        isTrue,
      );
    });
  });
}
