import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/data/radio_data.dart';
import 'package:islamic_app/screens/radio/models/player_snapshot.dart';
import 'package:islamic_app/screens/radio/models/recitation_models.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/video/video_player_screen.dart';
import 'package:islamic_app/screens/radio/video/youtube_video_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/duration_cache_service.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/playlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Radio & Video real-device regression fixes', () {
    test(
      'RadioIntillegence keeps duration zero on live radio stream even if stream reports 04:05',
      () {
        final radio = RadioIntillegence();
        final station = RadioStationsData.all.first;
        expect(RadioStationsData.byId(station.id), isNotNull);

        radio.setStationForTest(station);
        radio.handleDurationUpdateForTest(const Duration(minutes: 4, seconds: 5));

        expect(radio.isLiveRadioStream, isTrue);
        expect(radio.duration, Duration.zero);
      },
    );

    test(
      'RecitationItem and RecitationSubItem strip audioUrl for YouTube URLs so hasPlayableAudio is false',
      () {
        final ytItem = RecitationItem.fromJson({
          'title': 'حلقة يوتيوب',
          'subtitle': 'قناة إسلامية',
          'emoji': '🎙️',
          'audioUrl': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        });
        expect(ytItem.videoSource, VideoSource.youtube);
        expect(ytItem.mediaType, MediaType.video);
        expect(ytItem.audioUrl, isNull);
        expect(ytItem.hasPlayableAudio, isFalse);

        final ytSubItem = RecitationSubItem.fromJson({
          'title': 'درس يوتيوب',
          'subtitle': 'سلسلة',
          'emoji': '🎥',
          'audioUrl': 'https://youtu.be/dQw4w9WgXcQ',
          'videoUrl': 'https://youtu.be/dQw4w9WgXcQ',
        });
        expect(ytSubItem.videoSource, VideoSource.youtube);
        expect(ytSubItem.mediaType, MediaType.video);
        expect(ytSubItem.audioUrl, isEmpty);
        expect(ytSubItem.hasPlayableAudio, isFalse);

        final audioSubItem = RecitationSubItem.fromJson({
          'title': 'تلاوة صوتية',
          'subtitle': 'سورة الفاتحة',
          'emoji': '🔊',
          'audioUrl': 'https://example.com/001.mp3',
          'mediaType': 'audio',
        });
        expect(audioSubItem.hasPlayableAudio, isTrue);
      },
    );

    test('PlaylistService.clear() removes previous playlist state cleanly', () {
      final playlist = PlaylistService();
      playlist.buildFromSubItems(
        parentItem: RecitationItem(
          title: 'ألبوم قديم',
          subtitle: 'سلسلة',
          emoji: '🎧',
          subItems: [
            RecitationSubItem(
              title: 'المقطع 1',
              subtitle: 'ألبوم قديم',
              emoji: '🎧',
              audioUrl: 'https://example.com/1.mp3',
            ),
            RecitationSubItem(
              title: 'المقطع 2',
              subtitle: 'ألبوم قديم',
              emoji: '🎧',
              audioUrl: 'https://example.com/2.mp3',
            ),
          ],
        ),
        downloadService: ItemDownloadService(),
        startIndex: 1,
      );
      expect(playlist.hasPlaylist, isTrue);
      expect(playlist.totalItems, 2);

      playlist.clear();
      expect(playlist.hasPlaylist, isFalse);
      expect(playlist.totalItems, 0);
      expect(playlist.currentItem, isNull);
    });

    test('YoutubeVideoScreen.extractYouTubeVideoId parses all YouTube URL formats', () {
      expect(
        YoutubeVideoScreen.extractYouTubeVideoId(
          'https://www.youtube.com/watch?v=abc123XYZ09&t=12s',
        ),
        'abc123XYZ09',
      );
      expect(
        YoutubeVideoScreen.extractYouTubeVideoId('https://youtu.be/abc123XYZ09?si=foo'),
        'abc123XYZ09',
      );
      expect(
        YoutubeVideoScreen.extractYouTubeVideoId(
          'https://www.youtube.com/shorts/short999_AA',
        ),
        'short999_AA',
      );
      expect(
        YoutubeVideoScreen.extractYouTubeVideoId(
          'https://www.youtube.com/live/live777-BB?feature=share',
        ),
        'live777-BB',
      );
      expect(
        YoutubeVideoScreen.extractYouTubeVideoId(
          'https://www.youtube.com/embed/embed555CC',
        ),
        'embed555CC',
      );
    });

    test('PlayerSnapshot tracks isLiveStream in equality and hashCode', () {
      const a = PlayerSnapshot(
        hasActivePlayer: true,
        name: 'إذاعة القرآن الكريم',
        subtitle: 'بث مباشر',
        emoji: '📻',
        imageUrl: null,
        imageAsset: null,
        isPlaying: true,
        isBuffering: false,
        isOnline: true,
        isLiveStream: true,
        sourceKey: 'onlineRadio',
      );
      const b = PlayerSnapshot(
        hasActivePlayer: true,
        name: 'إذاعة القرآن الكريم',
        subtitle: 'بث مباشر',
        emoji: '📻',
        imageUrl: null,
        imageAsset: null,
        isPlaying: true,
        isBuffering: false,
        isOnline: true,
        isLiveStream: false,
        sourceKey: 'onlineRadio',
      );
      expect(a, isNot(equals(b)));
      expect(PlayerSnapshot.empty.isLiveStream, isFalse);
    });

    test(
      'VideoPlayerScreen.resolveLocalVideoPath uses direct file path without treating it as network URL',
      () {
        const localFile = '/data/user/0/com.example.app/app_flutter/videos/vid_1.mp4';
        expect(
          VideoPlayerScreen.resolveLocalVideoPath(
            localFile,
            fileExists: (p) => p == localFile,
          ),
          localFile,
        );
        expect(
          VideoPlayerScreen.resolveLocalVideoPath(
            localFile,
            fileExists: (_) => false,
          ),
          isNull,
        );
        expect(
          VideoPlayerScreen.resolveLocalVideoPath(
            'https://cdn.example.com/v.mp4',
            downloadedLocalPath: localFile,
            fileExists: (p) => p == localFile,
          ),
          localFile,
        );
        expect(
          VideoPlayerScreen.resolveLocalVideoPath(
            'https://cdn.example.com/v.mp4',
            downloadedLocalPath: localFile,
            fileExists: (_) => false,
          ),
          isNull,
        );
      },
    );

    test(
      'DurationCacheService skips background probes for archive.org and mp4 URLs but caches known playback durations',
      () async {
        SharedPreferences.setMockInitialValues({});
        final cache = DurationCacheService();
        cache.clearMemCache();

        const archiveMp4 =
            'https://archive.org/download/recitation/surah_002.mp4';
        const archiveMp3 =
            'https://archive.org/download/recitation/surah_002.mp3?download=1';
        const lightMp3 = 'https://cdn.example.com/audio/001.mp3';

        expect(DurationCacheService.shouldSkipBackgroundProbe(archiveMp4), isTrue);
        expect(DurationCacheService.shouldSkipBackgroundProbe(archiveMp3), isTrue);
        expect(DurationCacheService.shouldSkipBackgroundProbe(lightMp3), isFalse);

        // getDuration returns null immediately for archive.org / mp4 when uncached
        expect(await cache.getDuration(archiveMp4), isNull);

        // Caching actual duration from playback populates memory & prefs cache
        const known = Duration(minutes: 42, seconds: 15);
        await cache.cacheKnownDuration(archiveMp4, known);
        expect(cache.getCached(archiveMp4), known);
        expect(await cache.getDuration(archiveMp4), known);
      },
    );
  });
}
