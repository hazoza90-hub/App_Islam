import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/services/audio_cache_proxy_service.dart';

void main() {
  tearDown(() => AudioCacheProxyService().resetForTesting());

  group('AudioCacheProxyService', () {
    test('caches only finite non-loopback HTTP(S) audio URLs', () {
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'https://archive.org/download/reciter/015-.mp3',
          isLive: false,
        ),
        isTrue,
      );
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'https://server8.mp3quran.net/afs/001.mp3',
          isLive: false,
        ),
        isTrue,
      );
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'https://example.com/audio/lecture.m4a',
          isLive: false,
        ),
        isTrue,
      );
      // Never proxy live radio streams.
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'https://backup.qurango.net/radio/ali_alhuthaifi',
          isLive: true,
        ),
        isFalse,
      );
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'https://archive.org/download/reciter/015-.mp3',
          isLive: true,
        ),
        isFalse,
      );
      // Never proxy local files or loopback URLs.
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          '/data/user/0/com.example.appislam/files/001.mp3',
          isLive: false,
        ),
        isFalse,
      );
      expect(
        AudioCacheProxyService.isCacheableAudioUrl(
          'http://127.0.0.1:45678/stream?url=foo',
          isLive: false,
        ),
        isFalse,
      );
    });

    test('getProxyUrl returns null for live streams and delegates when cacheable', () async {
      final svc = AudioCacheProxyService();
      svc.configureForTest(
        proxyUrlBuilder: (url) => 'http://127.0.0.1:50000/stream?url=$url',
      );

      final live = await svc.getProxyUrl(
        'https://backup.qurango.net/radio/ali_alhuthaifi',
        effectiveUrl: 'https://backup.qurango.net/radio/ali_alhuthaifi',
        isLive: true,
      );
      expect(live, isNull);

      final mp3 = await svc.getProxyUrl(
        'https://archive.org/download/reciter/015-.mp3',
        effectiveUrl: 'https://dn711109.ca.archive.org/0/items/reciter/015-.mp3',
        isLive: false,
      );
      expect(
        mp3,
        'http://127.0.0.1:50000/stream?url=https://dn711109.ca.archive.org/0/items/reciter/015-.mp3',
      );
    });
  });
}
