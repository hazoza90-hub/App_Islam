import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:islamic_app/screens/channels/helpers/cache_compression_helper.dart';
import 'package:islamic_app/screens/channels/helpers/youtube_video_codec.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';

class FeedCacheService {
  static const String _feedKey = 'cached_feed_videos_v3';
  static const String _shortsKey = 'cached_feed_shorts_v3';
  static const String _timestampKey = 'cached_feed_timestamp_v3';
  static const String _showingRecentKey = 'cached_feed_showing_recent_v3';

  static const Duration _cacheValidity = Duration(hours: 2);
  static const int _maxFeedVideos = 140;
  static const int _maxShortsVideos = 60;
  static const Duration defaultSaveDebounce = Duration(seconds: 15);

  static ({
    List<YoutubeVideo> videos,
    List<YoutubeVideo> shorts,
    bool showingRecent,
  })? _memCache;
  static DateTime? _memCacheAt;

  static Timer? _saveDebounceTimer;
  static ({
    List<YoutubeVideo> videos,
    List<YoutubeVideo> shorts,
    bool showingRecent,
  })? _pendingSave;
  static Completer<void>? _pendingCompleter;
  static int _debugWriteCount = 0;
  static int _debugLoadDiskCount = 0;

  @visibleForTesting
  static int get writeCountForTesting => _debugWriteCount;

  @visibleForTesting
  static int get diskLoadCountForTesting => _debugLoadDiskCount;

  @visibleForTesting
  static void resetForTesting() {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    _pendingSave = null;
    _memCache = null;
    _memCacheAt = null;
    if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
      _pendingCompleter!.complete();
    }
    _pendingCompleter = null;
    _debugWriteCount = 0;
    _debugLoadDiskCount = 0;
  }

  /// Coalesces bursts of [saveFeed] calls into a single compress + prefs write.
  static Future<void> saveFeed({
    required List<YoutubeVideo> videos,
    required List<YoutubeVideo> shorts,
    bool showingRecent = true,
    bool immediate = false,
    Duration? debounceOverride,
  }) async {
    final snapshot = (
      videos: List<YoutubeVideo>.of(videos),
      shorts: List<YoutubeVideo>.of(shorts),
      showingRecent: showingRecent,
    );
    _pendingSave = snapshot;
    _memCache = snapshot;
    _memCacheAt = DateTime.now();

    if (immediate) {
      _saveDebounceTimer?.cancel();
      _saveDebounceTimer = null;
      await flushPendingSave();
      return;
    }

    _pendingCompleter ??= Completer<void>();
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(debounceOverride ?? defaultSaveDebounce, () {
      _saveDebounceTimer = null;
      unawaited(flushPendingSave());
    });
  }

  /// Immediately writes any pending debounced feed snapshot to disk.
  static Future<void> flushPendingSave() async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    final payload = _pendingSave;
    final completer = _pendingCompleter;
    _pendingSave = null;
    _pendingCompleter = null;
    if (payload == null) {
      if (completer != null && !completer.isCompleted) completer.complete();
      return;
    }
    await _writeFeedNow(
      videos: payload.videos,
      shorts: payload.shorts,
      showingRecent: payload.showingRecent,
    );
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  static Future<void> _writeFeedNow({
    required List<YoutubeVideo> videos,
    required List<YoutubeVideo> shorts,
    required bool showingRecent,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final feedCompact = videos
          .take(_maxFeedVideos)
          .map(YoutubeVideoCodec.toCompactList)
          .toList();

      final shortsCompact = shorts
          .take(_maxShortsVideos)
          .map(YoutubeVideoCodec.toCompactList)
          .toList();

      await prefs.setString(
        _feedKey,
        CacheCompressionHelper.encodeCompactList(
          feedCompact,
          compress: true,
        ),
      );

      await prefs.setString(
        _shortsKey,
        CacheCompressionHelper.encodeCompactList(
          shortsCompact,
          compress: true,
        ),
      );

      await prefs.setString(_timestampKey, DateTime.now().toIso8601String());
      await prefs.setBool(_showingRecentKey, showingRecent);
      _debugWriteCount++;

      debugPrint(
        '💾 Feed cache saved: ${feedCompact.length} videos, ${shortsCompact.length} shorts',
      );
    } catch (e) {
      debugPrint('❌ Feed cache save error: $e');
    }
  }

  static Future<
      ({List<YoutubeVideo> videos, List<YoutubeVideo> shorts, bool showingRecent})?>
  loadFeed() async {
    final mem = _memCache;
    final memAt = _memCacheAt;
    if (mem != null &&
        memAt != null &&
        DateTime.now().difference(memAt) <= _cacheValidity) {
      return (
        videos: List<YoutubeVideo>.of(mem.videos),
        shorts: List<YoutubeVideo>.of(mem.shorts),
        showingRecent: mem.showingRecent,
      );
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      final timestampStr = prefs.getString(_timestampKey);
      if (timestampStr == null) return null;

      final timestamp = DateTime.tryParse(timestampStr);
      if (timestamp == null) return null;

      if (DateTime.now().difference(timestamp) > _cacheValidity) {
        debugPrint('⏰ Feed cache expired');
        return null;
      }

      final feedStr = prefs.getString(_feedKey);
      final shortsStr = prefs.getString(_shortsKey);

      if (feedStr == null || shortsStr == null) return null;

      final feedDecoded = _decodeFeedList(feedStr);
      final shortsDecoded = _decodeFeedList(shortsStr);

      final videos = feedDecoded
          .whereType<List>()
          .map((e) => YoutubeVideoCodec.fromCompactList(List.from(e)))
          .whereType<YoutubeVideo>()
          .toList();

      final shorts = shortsDecoded
          .whereType<List>()
          .map((e) => YoutubeVideoCodec.fromCompactList(List.from(e)))
          .whereType<YoutubeVideo>()
          .toList();

      final showingRecent = prefs.getBool(_showingRecentKey) ?? true;
      _debugLoadDiskCount++;
      _memCache = (
        videos: List<YoutubeVideo>.of(videos),
        shorts: List<YoutubeVideo>.of(shorts),
        showingRecent: showingRecent,
      );
      _memCacheAt = timestamp;

      debugPrint(
        '⚡ Feed cache loaded: ${videos.length} videos, ${shorts.length} shorts',
      );

      return (
        videos: videos,
        shorts: shorts,
        showingRecent: showingRecent,
      );
    } catch (e) {
      debugPrint('❌ Feed cache load error: $e');
      return null;
    }
  }

  /// Returns how old the cached feed is, or `null` if no valid cache exists.
  static Future<Duration?> getCacheAge() async {
    final memAt = _memCacheAt;
    if (memAt != null) {
      return DateTime.now().difference(memAt);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final timestampStr = prefs.getString(_timestampKey);
      if (timestampStr == null) return null;
      final timestamp = DateTime.tryParse(timestampStr);
      if (timestamp == null) return null;
      return DateTime.now().difference(timestamp);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCache() async {
    _memCache = null;
    _memCacheAt = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_feedKey);
      await prefs.remove(_shortsKey);
      await prefs.remove(_timestampKey);
      await prefs.remove(_showingRecentKey);
      debugPrint('🗑️ Feed cache cleared');
    } catch (e) {
      debugPrint('❌ Feed cache clear error: $e');
    }
  }

  static List<dynamic> _decodeFeedList(String raw) {
    try {
      return CacheCompressionHelper.decodeCompactList(raw);
    } catch (_) {
      try {
        final decoded = CacheCompressionHelper.decodeJson(raw);
        if (decoded is List) return decoded;
      } catch (_) {}
      return const [];
    }
  }
}