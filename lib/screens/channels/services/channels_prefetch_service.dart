import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:islamic_app/screens/channels/services/channel_metadata_registry.dart';
import 'package:islamic_app/screens/channels/services/channel_usage_service.dart';
import 'package:islamic_app/screens/channels/services/feed_cache_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';

import 'channels_feed_recommender_service.dart';

class ChannelsPrefetchService {
  static bool _running = false;
  static bool _pausedForMedia = false;
  static bool _deferredRun = false;
  static Timer? _resumeTimer;
  static DateTime? _lastRunAt;

  static const Duration _minInterval = Duration(minutes: 20);

  @visibleForTesting
  static bool get isPausedForMedia => _pausedForMedia;

  @visibleForTesting
  static bool get hasDeferredRun => _deferredRun;

  static void pauseForActiveMedia() {
    _pausedForMedia = true;
    _resumeTimer?.cancel();
    _resumeTimer = null;
  }

  static void resumeAfterMedia() {
    _pausedForMedia = false;
    if (!_deferredRun || _running) return;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(seconds: 2), () {
      _resumeTimer = null;
      if (!_pausedForMedia && _deferredRun && !_running) {
        _deferredRun = false;
        unawaited(prefetchIfNeeded());
      }
    });
  }

  @visibleForTesting
  static void resetForTesting() {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _running = false;
    _pausedForMedia = false;
    _deferredRun = false;
    _lastRunAt = null;
  }

  static Future<void> prefetchIfNeeded() async {
    if (_running) return;
    if (_pausedForMedia) {
      _deferredRun = true;
      debugPrint('⏸️ [channels] Prefetch deferred while media is active');
      return;
    }

    if (_lastRunAt != null &&
        DateTime.now().difference(_lastRunAt!) < _minInterval) {
      return;
    }

    try {
      final cached = await FeedCacheService.loadFeed();
      if (cached != null &&
          (cached.videos.isNotEmpty || cached.shorts.isNotEmpty)) {
        _lastRunAt = DateTime.now();
        return;
      }

      if (_pausedForMedia) {
        _deferredRun = true;
        debugPrint('⏸️ [channels] Prefetch deferred while media is active');
        return;
      }

      await prefetchNow();
    } catch (e) {
      debugPrint('❌ ChannelsPrefetchService.prefetchIfNeeded error: $e');
    }
  }

  static Future<void> prefetchNow() async {
    if (_running) return;
    if (_pausedForMedia) {
      _deferredRun = true;
      debugPrint('⏸️ [channels] Prefetch deferred while media is active');
      return;
    }
    _running = true;

    try {
      await ChannelUsageService.init();

      final jsonStr = await rootBundle.loadString('assets/json/channels.json');
      final List<dynamic> data = json.decode(jsonStr);

      final scholars = data.map((e) => Map<String, dynamic>.from(e)).toList();

      scholars.shuffle(Random());

      scholars.sort((a, b) {
        final aKey = _extractYoutubeKey(a);
        final bKey = _extractYoutubeKey(b);

        final aScore = ChannelUsageService.getPriorityScore(aKey);
        final bScore = ChannelUsageService.getPriorityScore(bKey);

        return bScore.compareTo(aScore);
      });

      final regular = <YoutubeVideo>[];
      final shorts = <YoutubeVideo>[];
      final seen = <String>{};

      for (final scholar in scholars.take(10)) {
        if (_pausedForMedia) {
          _deferredRun = true;
          debugPrint('⏸️ [channels] Prefetch paused mid-run for active media');
          return;
        }
        final platforms = scholar['platforms'] as List<dynamic>? ?? [];

        for (final p in platforms) {
          final pm = Map<String, dynamic>.from(p);

          if (pm['icon'] == 'youtube') {
            try {
              final videos = await YoutubeService.getChannelLatestBatch(
                channelUrl: ChannelMetadataRegistry.extractYoutubePlatformUrl(pm),
                handle: pm['handle']?.toString(),
                channelId: pm['channelId']?.toString(),
                maxResults: 10,
              );

              for (final v in videos) {
                if (v.id.isEmpty || v.title.trim().isEmpty) continue;
                if (!seen.add(v.id)) continue;

                if (YoutubeService.isLikelyShortVideo(v)) {
                  shorts.add(v);
                } else {
                  regular.add(v);
                }
              }
            } catch (_) {}

            break;
          }
        }

        if (regular.length >= 32 && shorts.length >= 14) {
          break;
        }
      }

      if (_pausedForMedia) {
        _deferredRun = true;
        return;
      }

      regular.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      shorts.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));

      final built = await ChannelsFeedRecommenderService.buildSmartFeed(
        pool: regular,
        shortsPool: shorts,
        sessionSeed: DateTime.now().millisecondsSinceEpoch,
      );

      if (built.videos.isNotEmpty || built.shorts.isNotEmpty) {
        await FeedCacheService.saveFeed(
          videos: built.videos,
          shorts: built.shorts,
          showingRecent: built.showingRecent,
        );
      }

      _deferredRun = false;
      _lastRunAt = DateTime.now();

      debugPrint(
        '⚡ Channels prefetch done: ${built.videos.length} videos, ${built.shorts.length} shorts',
      );
    } catch (e) {
      debugPrint('❌ ChannelsPrefetchService.prefetchNow error: $e');
    } finally {
      _running = false;
    }
  }

  static Future<void> warmupBeforeOpen() async {
    try {
      await prefetchIfNeeded();
    } catch (e) {
      debugPrint('❌ warmupBeforeOpen error: $e');
    }
  }

  static Future<void> warmupAggressively() async {
    try {
      await prefetchNow();
    } catch (e) {
      debugPrint('❌ warmupAggressively error: $e');
    }
  }

  static String _extractYoutubeKey(Map<String, dynamic> scholar) {
    final platforms = scholar['platforms'] as List<dynamic>? ?? [];
    for (final p in platforms) {
      final pm = Map<String, dynamic>.from(p);
      if (pm['icon'] == 'youtube') {
        final resolvedUrl = ChannelMetadataRegistry.extractYoutubePlatformUrl(pm);
        return resolvedUrl.isNotEmpty
            ? resolvedUrl
            : (pm['handle']?.toString() ?? scholar['name']?.toString() ?? '');
      }
    }
    return scholar['name']?.toString() ?? '';
  }
}