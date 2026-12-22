import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:islamic_app/screens/channels/services/channel_metadata_registry.dart';
import 'package:islamic_app/screens/channels/services/user_interest_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChannelsFeedRecommenderService {
  // ═══════════════════════════════════════════════
  //  Storage Keys
  // ═══════════════════════════════════════════════
  static const String _topFeedHistoryKey = 'channels_top_feed_history_v5';
  static const String _exposureKey = 'channels_exposure_v3';
  static const String _clickKey = 'channels_click_v3';
  static const String _fastClickKey = 'channels_fast_click_v3';
  static const String _lastInteractionKey = 'channels_last_interaction_v3';
  static const String _lastExposureTimeKey = 'channels_last_exposure_time_v3';

  static const int _topFeedCount = 7;

  /// Soft cap per channel across a feed window so one channel never takes over
  /// while favorite channels can still surface comfortably.
  static const int _maxPerChannelPersonalized = 3;
  static const int _maxPerChannelBroad = 2;

  /// 70% personalized / 30% discovery cycle (7 P + 3 D = 10 items).
  static const List<bool> _interleavePattern = <bool>[
    true,
    true,
    false,
    true,
    true,
    true,
    false,
    true,
    true,
    false,
  ];

  // ═══════════════════════════════════════════════
  //  Main Smart Feed Builder (70% Personalized / 30% Discovery)
  // ═══════════════════════════════════════════════
  static Future<
      ({List<YoutubeVideo> videos, List<YoutubeVideo> shorts, bool showingRecent})
  > buildSmartFeed({
    required List<YoutubeVideo> pool,
    required List<YoutubeVideo> shortsPool,
    required int sessionSeed,
    String selectedTopic = ChannelMetadataRegistry.topicForYou,
    Map<String, String> scholarCategories = const {},
    int maxItems = 80,
    bool deprioritizeShown = false,
  }) async {
    final random = Random(sessionSeed);

    final history = await _loadHistory();
    final stats = await _loadStats();

    // ── Deduplicate cleanly ONCE ──
    final uniquePool = _removeDuplicates(pool)
        .where((v) => !UserInterestService.isVideoSkipped(v.id))
        .toList();
    final uniqueShorts = _removeDuplicates(shortsPool)
        .where((v) => !UserInterestService.isVideoSkipped(v.id))
        .toList();

    // ── Apply topic filter when a specific topic chip is active ──
    final isSpecificTopic =
        selectedTopic.isNotEmpty &&
        selectedTopic != ChannelMetadataRegistry.topicForYou &&
        selectedTopic != ChannelMetadataRegistry.topicAll;

    final topicFilteredPool =
        isSpecificTopic
            ? uniquePool
                .where(
                  (v) => ChannelMetadataRegistry.matchesTopic(
                    video: v,
                    topic: selectedTopic,
                    scholarCategory: _categoryFor(v, scholarCategories),
                  ),
                )
                .toList()
            : uniquePool;

    final topicFilteredShorts =
        isSpecificTopic
            ? uniqueShorts
                .where(
                  (v) => ChannelMetadataRegistry.matchesTopic(
                    video: v,
                    topic: selectedTopic,
                    scholarCategory: _categoryFor(v, scholarCategories),
                  ),
                )
                .toList()
            : uniqueShorts;

    // ── Exclude completed videos unless that would empty the feed ──
    final unwatchedPool =
        topicFilteredPool
            .where((v) => !VideoHistoryService.isCompleted(v.id))
            .toList();
    final workingPool =
        unwatchedPool.isNotEmpty ? unwatchedPool : topicFilteredPool;

    final showingRecent =
        workingPool.any(
          (v) => DateTime.now().difference(v.publishedAt).inDays <= 30,
        );

    // ── Rank & interleave ──
    List<YoutubeVideo> primaryList;
    if (selectedTopic == ChannelMetadataRegistry.topicAll) {
      // Broad diverse mix across all scholars (recency + light popularity)
      primaryList = _buildBroadDiverseFeed(
        pool: workingPool,
        maxItems: maxItems,
        deprioritizeShown: deprioritizeShown,
        random: random,
      );
    } else {
      // Personalized 70% / Discovery 30%
      primaryList = _buildPersonalizedDiscoveryFeed(
        pool: workingPool,
        history: history,
        stats: stats,
        random: random,
        maxItems: maxItems,
        deprioritizeShown: deprioritizeShown,
      );
    }

    // ── Strictly prevent 2 consecutive videos from the same channel ──
    primaryList = _antiClusterStrict(primaryList);

    if (primaryList.length > maxItems) {
      primaryList = primaryList.take(maxItems).toList();
    }

    // ── Smart Shorts ──
    final finalShorts = _buildSmartShorts(
      shortsPool: topicFilteredShorts,
      history: history,
      stats: stats,
      random: random,
      broadMode: selectedTopic == ChannelMetadataRegistry.topicAll,
      deprioritizeShown: deprioritizeShown,
    );

    // ── Save lightweight history ──
    unawaited(_saveHistory(primaryList));

    return (
      videos: primaryList,
      shorts: finalShorts,
      showingRecent: showingRecent,
    );
  }

  /// Broad diverse mix for the `الكل` chip across all scholars.
  static List<YoutubeVideo> _buildBroadDiverseFeed({
    required List<YoutubeVideo> pool,
    required int maxItems,
    required bool deprioritizeShown,
    required Random random,
  }) {
    final scored =
        pool
            .map(
              (v) => _Scored(
                video: v,
                score:
                    _broadScore(v, deprioritizeShown: deprioritizeShown) +
                    random.nextDouble() * (deprioritizeShown ? 4.0 : 0.4),
              ),
            )
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));

    final capped = _limitPerChannel(
      scored.map((e) => e.video).toList(),
      maxPerChannel: _maxPerChannelBroad,
    );
    return capped.take(maxItems).toList();
  }

  /// Clean 70% personalized / 30% discovery interleaving strategy.
  /// Favorite channels are REWARDED by affinity score — never penalized.
  static List<YoutubeVideo> _buildPersonalizedDiscoveryFeed({
    required List<YoutubeVideo> pool,
    required _History history,
    required _Stats stats,
    required Random random,
    required int maxItems,
    required bool deprioritizeShown,
  }) {
    final personalized = <_Scored>[];
    final discovery = <_Scored>[];

    for (final video in pool) {
      final ch = _channelKey(video);
      final channelAffinity = UserInterestService.getChannelInterestScore(ch);
      final videoInterest = UserInterestService.getVideoInterestScore(
        channelId: video.channelId,
        channelTitle: video.channelTitle,
        videoTitle: video.title,
        description: video.description,
      );
      final isPartial = VideoHistoryService.isPartiallyWatched(video.id);

      // Tiny jitter strictly for tie-breaking; slightly wider on rotation if
      // everything is already shown so repeated launches surface varied order.
      final tieBreaker = random.nextDouble() * (deprioritizeShown ? 1.5 : 0.4);

      final isPersonalizedCandidate =
          channelAffinity > 0 || isPartial || videoInterest >= 10.0;

      if (isPersonalizedCandidate) {
        final score =
            _personalizedScore(
              video: video,
              channelAffinity: channelAffinity,
              videoInterest: videoInterest,
              history: history,
              stats: stats,
              deprioritizeShown: deprioritizeShown,
            ) +
            tieBreaker;
        personalized.add(_Scored(video: video, score: score));
      } else {
        final score =
            _discoveryScore(
              video,
              history,
              deprioritizeShown: deprioritizeShown,
            ) +
            tieBreaker;
        discovery.add(_Scored(video: video, score: score));
      }
    }

    personalized.sort((a, b) => b.score.compareTo(a.score));
    discovery.sort((a, b) => b.score.compareTo(a.score));

    final pQueue = Queue<YoutubeVideo>.from(
      _limitPerChannel(
        personalized.map((e) => e.video).toList(),
        maxPerChannel: _maxPerChannelPersonalized,
      ),
    );
    final dQueue = Queue<YoutubeVideo>.from(
      _limitPerChannel(
        discovery.map((e) => e.video).toList(),
        maxPerChannel: _maxPerChannelBroad,
      ),
    );

    final interleaved = <YoutubeVideo>[];
    int patternIdx = 0;

    while ((pQueue.isNotEmpty || dQueue.isNotEmpty) &&
        interleaved.length < maxItems) {
      final wantPersonalized =
          _interleavePattern[patternIdx % _interleavePattern.length];
      patternIdx++;

      if (wantPersonalized && pQueue.isNotEmpty) {
        interleaved.add(pQueue.removeFirst());
      } else if (!wantPersonalized && dQueue.isNotEmpty) {
        interleaved.add(dQueue.removeFirst());
      } else if (pQueue.isNotEmpty) {
        interleaved.add(pQueue.removeFirst());
      } else if (dQueue.isNotEmpty) {
        interleaved.add(dQueue.removeFirst());
      }
    }

    return interleaved;
  }

  // ═══════════════════════════════════════════════
  //  Fast Feed (for instant initial paint)
  // ═══════════════════════════════════════════════
  static Future<
      ({List<YoutubeVideo> videos, List<YoutubeVideo> shorts, bool showingRecent})
  > buildFastFeed({
    required List<YoutubeVideo> pool,
    required List<YoutubeVideo> shortsPool,
    required int sessionSeed,
  }) async {
    final uniquePool = _removeDuplicates(pool)
        .where((v) => !UserInterestService.isVideoSkipped(v.id))
        .toList();
    final uniqueShorts = _removeDuplicates(shortsPool)
        .where((v) => !UserInterestService.isVideoSkipped(v.id))
        .toList();

    final unwatched =
        uniquePool
            .where((v) => !VideoHistoryService.isCompleted(v.id))
            .toList();
    final source = unwatched.isNotEmpty ? unwatched : uniquePool;

    final sorted = List<YoutubeVideo>.from(source)
      ..sort((a, b) => _fastScore(b).compareTo(_fastScore(a)));

    var result = _limitPerChannel(
      sorted,
      maxPerChannel: _maxPerChannelPersonalized,
    );
    result = _antiClusterStrict(result.take(60).toList());

    final shortsFiltered =
        uniqueShorts
            .where((v) => !VideoHistoryService.isCompleted(v.id))
            .toList();
    final shortsSource =
        shortsFiltered.isNotEmpty ? shortsFiltered : uniqueShorts;
    final shortsSorted = List<YoutubeVideo>.from(shortsSource)
      ..sort((a, b) => _fastScore(b).compareTo(_fastScore(a)));

    final shorts = _antiClusterStrict(
      _limitPerChannel(
        shortsSorted,
        maxPerChannel: 2,
      ).take(24).toList(),
    );

    return (
      videos: result.take(60).toList(),
      shorts: shorts.take(24).toList(),
      showingRecent: true,
    );
  }

  // ═══════════════════════════════════════════════
  //  Smart Shorts Builder
  // ═══════════════════════════════════════════════
  static List<YoutubeVideo> _buildSmartShorts({
    required List<YoutubeVideo> shortsPool,
    required _History history,
    required _Stats stats,
    required Random random,
    required bool broadMode,
    required bool deprioritizeShown,
  }) {
    final unwatched = VideoHistoryService.filterUnwatched(
      shortsPool,
      (v) => v.id,
    );
    final source = unwatched.isNotEmpty ? unwatched : shortsPool;

    final scored =
        source.map((video) {
            final ch = _channelKey(video);
            final affinity =
                broadMode ? 0.0 : UserInterestService.getChannelInterestScore(ch);
            final interest =
                broadMode
                    ? 0.0
                    : UserInterestService.getVideoInterestScore(
                      channelId: video.channelId,
                      channelTitle: video.channelTitle,
                      videoTitle: video.title,
                      description: video.description,
                    );
            final base =
                broadMode
                    ? _broadScore(video, deprioritizeShown: deprioritizeShown)
                    : _personalizedScore(
                      video: video,
                      channelAffinity: affinity,
                      videoInterest: interest,
                      history: history,
                      stats: stats,
                      deprioritizeShown: deprioritizeShown,
                    );
            return _Scored(
              video: video,
              score: base + random.nextDouble() * (deprioritizeShown ? 1.5 : 0.4),
            );
          }).toList()
          ..sort((a, b) => b.score.compareTo(a.score));

    final limited = _limitPerChannel(
      scored.map((e) => e.video).toList(),
      maxPerChannel: 2,
    );
    final clustered = _antiClusterStrict(limited);
    return clustered.take(30).toList();
  }

  // ═══════════════════════════════════════════════
  //  Scoring Helpers
  // ═══════════════════════════════════════════════
  static double _personalizedScore({
    required YoutubeVideo video,
    required double channelAffinity,
    required double videoInterest,
    required _History history,
    required _Stats stats,
    required bool deprioritizeShown,
  }) {
    final partial = VideoHistoryService.isPartiallyWatched(video.id);
    final progress = VideoHistoryService.getProgress(video.id);
    final completed = VideoHistoryService.isCompleted(video.id);
    final shown = VideoHistoryService.isShown(video.id);

    final views = int.tryParse(video.viewCount) ?? 0;
    final days = DateTime.now().difference(video.publishedAt).inDays;

    // 1. User channel & topic affinity (primary signal, rewarded!)
    double score = channelAffinity * 0.9 + videoInterest * 0.6;

    // 2. Partially watched resume boost
    if (partial) {
      score += 22.0;
    } else if (progress > 0 && progress < 0.9) {
      score += 10.0;
    }
    if (completed) {
      score -= 40.0;
    }

    // 3. Recency
    score += _freshnessScore(days);

    // 4. Light popularity
    if (views > 0) {
      score += min(log(views + 1) / ln10 * 1.5, 8.0);
    }

    // 5. Novelty (exact video unseen — strong rotation signal on new sessions)
    if (!shown) {
      score += deprioritizeShown ? 26.0 : 6.0;
    } else if (deprioritizeShown && !partial) {
      score -= 24.0;
    }

    // 6. Adaptive CTR bonus
    score += _adaptiveBonus(video, stats);

    // 7. Soft history penalty ONLY on exact repeated videos (NOT favorite channels)
    if (history.lastVideos.contains(video.id)) {
      score -= deprioritizeShown ? 28.0 : 18.0;
    } else if (history.prevVideos.contains(video.id)) {
      score -= deprioritizeShown ? 14.0 : 8.0;
    }

    // 8. Content quality hint
    score += _engagementBonus(video);

    return score;
  }

  static double _discoveryScore(
    YoutubeVideo video,
    _History history, {
    required bool deprioritizeShown,
  }) {
    final days = DateTime.now().difference(video.publishedAt).inDays;
    final views = int.tryParse(video.viewCount) ?? 0;
    final shown = VideoHistoryService.isShown(video.id);

    double score = _freshnessScore(days);
    if (views > 0) {
      score += min(log(views + 1) / ln10 * 2.0, 10.0);
    }
    if (!shown) {
      score += deprioritizeShown ? 26.0 : 8.0;
    } else if (deprioritizeShown) {
      score -= 24.0;
    }
    if (history.lastVideos.contains(video.id)) {
      score -= deprioritizeShown ? 28.0 : 16.0;
    }
    score += _engagementBonus(video);
    return score;
  }

  static double _broadScore(
    YoutubeVideo video, {
    required bool deprioritizeShown,
  }) {
    final days = DateTime.now().difference(video.publishedAt).inDays;
    final views = int.tryParse(video.viewCount) ?? 0;
    final partial = VideoHistoryService.isPartiallyWatched(video.id);
    final shown = VideoHistoryService.isShown(video.id);

    double score = _freshnessScore(days);
    if (views > 0) {
      score += min(log(views + 1) / ln10 * 2.2, 11.0);
    }
    if (partial) {
      score += 8.0;
    }
    if (!shown) {
      score += deprioritizeShown ? 24.0 : 4.0;
    } else if (deprioritizeShown && !partial) {
      score -= 22.0;
    }
    score += _engagementBonus(video);
    return score;
  }

  static double _fastScore(YoutubeVideo video) {
    final completed = VideoHistoryService.isCompleted(video.id);
    final partial = VideoHistoryService.isPartiallyWatched(video.id);
    final ch = _channelKey(video);
    final channelAffinity = UserInterestService.getChannelInterestScore(ch);
    final views = int.tryParse(video.viewCount) ?? 0;
    final days = DateTime.now().difference(video.publishedAt).inDays;

    double score = _freshnessScore(days) + channelAffinity * 0.7;
    if (partial) {
      score += 14.0;
    }
    if (completed) {
      score -= 30.0;
    }
    if (views > 0) {
      score += min(log(views + 1) / ln10 * 1.4, 7.0);
    }
    return score;
  }

  static double _freshnessScore(int days) {
    if (days <= 1) {
      return 20.0;
    } else if (days <= 3) {
      return 16.0;
    } else if (days <= 7) {
      return 12.0;
    } else if (days <= 14) {
      return 8.0;
    } else if (days <= 30) {
      return 5.0;
    } else if (days <= 90) {
      return 2.0;
    }
    return 0.5;
  }

  static double _engagementBonus(YoutubeVideo video) {
    final title = video.title.toLowerCase();
    final desc = video.description.toLowerCase();
    double score = 0;

    const keywords = [
      'تفسير',
      'شرح',
      'فتوى',
      'محاضرة',
      'درس',
      'موعظة',
      'رقائق',
      'سيرة',
      'دعاء',
      'ذكر',
      'قرآن',
      'حديث',
      'عقيدة',
      'توحيد',
    ];

    for (final k in keywords) {
      if (title.contains(k) || desc.contains(k)) {
        score += 1.0;
      }
    }

    if (title.contains('سؤال') || title.contains('جواب')) {
      score += 1.2;
    }
    if (title.contains('مؤثر') || title.contains('مهم')) {
      score += 1.0;
    }

    return min(score, 6.0);
  }

  static double _adaptiveBonus(YoutubeVideo video, _Stats stats) {
    final ch = _channelKey(video);
    if (ch.isEmpty) return 0;

    final exp = stats.exposure[ch] ?? 0;
    final clicks = stats.clicks[ch] ?? 0;
    final fast = stats.fastClicks[ch] ?? 0;
    final lastMs = stats.lastInteraction[ch];
    if (exp == 0) return 0;

    final ctr = clicks / exp;
    final fastCtr = fast / exp;
    final recency = _recencyMultiplier(lastMs);

    double adj = 0;
    if (ctr >= 0.45) {
      adj += 10;
    } else if (ctr >= 0.30) {
      adj += 6;
    }
    if (fastCtr >= 0.30) {
      adj += 8;
    } else if (fastCtr >= 0.18) {
      adj += 4;
    }

    return min(adj * recency, 14.0);
  }

  static double _recencyMultiplier(int? ms) {
    if (ms == null || ms == 0) return 0.65;
    final days =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)).inDays;
    if (days <= 1) return 1.2;
    if (days <= 3) return 1.1;
    if (days <= 7) return 1.0;
    if (days <= 14) return 0.85;
    if (days <= 30) return 0.72;
    return 0.55;
  }

  // ═══════════════════════════════════════════════
  //  De-dup, Channel Capping & Strict Anti-Clustering
  // ═══════════════════════════════════════════════
  static List<YoutubeVideo> _removeDuplicates(List<YoutubeVideo> videos) {
    final seen = <String>{};
    final result = <YoutubeVideo>[];

    for (final v in videos) {
      if (v.id.isNotEmpty && seen.add(v.id)) {
        result.add(v);
      }
    }
    return result;
  }

  static List<YoutubeVideo> _limitPerChannel(
    List<YoutubeVideo> videos, {
    required int maxPerChannel,
  }) {
    final counts = <String, int>{};
    final result = <YoutubeVideo>[];

    for (final v in videos) {
      final ch = _channelKey(v);
      if (ch.isEmpty) {
        result.add(v);
        continue;
      }
      final count = counts[ch] ?? 0;
      if (count >= maxPerChannel) continue;
      counts[ch] = count + 1;
      result.add(v);
    }
    return result;
  }

  /// Guarantees no 2 consecutive videos come from the same channel whenever
  /// at least one video from another channel remains.
  static List<YoutubeVideo> _antiClusterStrict(List<YoutubeVideo> videos) {
    if (videos.length < 2) return videos;

    final result = <YoutubeVideo>[];
    final remaining = List<YoutubeVideo>.from(videos);

    while (remaining.isNotEmpty) {
      final prevCh = result.isNotEmpty ? _channelKey(result.last) : '';
      int pickIndex = 0;

      if (prevCh.isNotEmpty && _channelKey(remaining.first) == prevCh) {
        final altIndex = remaining.indexWhere((v) => _channelKey(v) != prevCh);
        if (altIndex != -1) {
          pickIndex = altIndex;
        }
      }

      result.add(remaining.removeAt(pickIndex));
    }

    return result;
  }

  static String _channelKey(YoutubeVideo v) =>
      v.channelId.isNotEmpty ? v.channelId : v.channelTitle;

  static String _categoryFor(
    YoutubeVideo v,
    Map<String, String> scholarCategories,
  ) {
    if (scholarCategories.isNotEmpty) {
      if (v.channelId.isNotEmpty && scholarCategories.containsKey(v.channelId)) {
        return scholarCategories[v.channelId]!;
      }
      if (v.channelTitle.isNotEmpty &&
          scholarCategories.containsKey(v.channelTitle)) {
        return scholarCategories[v.channelTitle]!;
      }
    }
    return ChannelMetadataRegistry.lookup(
          channelId: v.channelId,
          channelTitle: v.channelTitle,
        )?.category ??
        '';
  }

  // ═══════════════════════════════════════════════
  //  Tracking
  // ═══════════════════════════════════════════════
  static Future<void> trackTopFeedExposure(List<YoutubeVideo> videos) async {
    if (videos.isEmpty) return;

    final stats = await _loadStats();
    final exposure = Map<String, int>.from(stats.exposure);
    final now = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    final topIds = <String>[];

    for (final v in videos.take(_topFeedCount)) {
      final ch = _channelKey(v);
      if (ch.isEmpty) continue;
      exposure[ch] = (exposure[ch] ?? 0) + 1;
      topIds.add(v.id);
    }

    await prefs.setString(
      _lastExposureTimeKey,
      json.encode({'time': now, 'topIds': topIds}),
    );

    await _saveStats(stats.copyWith(exposure: exposure));
  }

  static Future<void> trackTopFeedClick(YoutubeVideo video) async {
    final ch = _channelKey(video);
    if (ch.isEmpty) return;

    final stats = await _loadStats();
    final clicks = Map<String, int>.from(stats.clicks);
    final fastClicks = Map<String, int>.from(stats.fastClicks);
    final lastInteraction = Map<String, int>.from(stats.lastInteraction);

    clicks[ch] = (clicks[ch] ?? 0) + 1;
    lastInteraction[ch] = DateTime.now().millisecondsSinceEpoch;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_lastExposureTimeKey);

      if (raw != null && raw.isNotEmpty) {
        final d = Map<String, dynamic>.from(json.decode(raw));
        final time = int.tryParse('${d['time'] ?? 0}') ?? 0;
        final topIds = List<String>.from(d['topIds'] ?? const []);
        final now = DateTime.now().millisecondsSinceEpoch;

        if (topIds.contains(video.id) && ((now - time) / 1000).floor() <= 6) {
          fastClicks[ch] = (fastClicks[ch] ?? 0) + 1;
          lastInteraction[ch] = now;
        }
      }
    } catch (_) {}

    await _saveStats(
      stats.copyWith(
        clicks: clicks,
        fastClicks: fastClicks,
        lastInteraction: lastInteraction,
      ),
    );
  }

  // ═══════════════════════════════════════════════
  //  Storage Helpers
  // ═══════════════════════════════════════════════
  static Future<_History> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_topFeedHistoryKey);
      if (raw == null || raw.isEmpty) return _History.empty();
      return _History.fromJson(Map<String, dynamic>.from(json.decode(raw)));
    } catch (_) {
      return _History.empty();
    }
  }

  static Future<void> _saveHistory(List<YoutubeVideo> videos) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final old = await _loadHistory();

      final top = videos.take(_topFeedCount).toList();
      final ids = top.map((v) => v.id).toList();
      final channels =
          top
              .map(_channelKey)
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList();

      await prefs.setString(
        _topFeedHistoryKey,
        json.encode(
          _History(
            lastVideos: ids,
            prevVideos: old.lastVideos,
            lastChannels: channels,
            prevChannels: old.lastChannels,
          ).toJson(),
        ),
      );
    } catch (_) {}
  }

  static Future<_Stats> _loadStats() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      Map<String, int> decode(String? raw) {
        if (raw == null || raw.isEmpty) return {};
        final d = Map<String, dynamic>.from(json.decode(raw));
        return d.map((k, v) => MapEntry(k, int.tryParse('$v') ?? 0));
      }

      return _Stats(
        exposure: decode(prefs.getString(_exposureKey)),
        clicks: decode(prefs.getString(_clickKey)),
        fastClicks: decode(prefs.getString(_fastClickKey)),
        lastInteraction: decode(prefs.getString(_lastInteractionKey)),
      );
    } catch (_) {
      return _Stats.empty();
    }
  }

  static Future<void> _saveStats(_Stats s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _trim(s.exposure, s.clicks, s.fastClicks, s.lastInteraction);

      await prefs.setString(_exposureKey, json.encode(s.exposure));
      await prefs.setString(_clickKey, json.encode(s.clicks));
      await prefs.setString(_fastClickKey, json.encode(s.fastClicks));
      await prefs.setString(_lastInteractionKey, json.encode(s.lastInteraction));
    } catch (_) {}
  }

  static void _trim(
    Map<String, int> exposure,
    Map<String, int> clicks,
    Map<String, int> fastClicks,
    Map<String, int> lastInteraction,
  ) {
    if (exposure.length > 200) {
      final keys =
          exposure.keys.toList()
            ..sort((a, b) => (exposure[a] ?? 0).compareTo(exposure[b] ?? 0));

      for (int i = 0; i < exposure.length - 200; i++) {
        final k = keys[i];
        exposure.remove(k);
        clicks.remove(k);
        fastClicks.remove(k);
        lastInteraction.remove(k);
      }
    }
  }
}

// ═══════════════════════════════════════════════
//  Data Classes
// ═══════════════════════════════════════════════
class _History {
  final List<String> lastVideos;
  final List<String> prevVideos;
  final List<String> lastChannels;
  final List<String> prevChannels;

  const _History({
    required this.lastVideos,
    required this.prevVideos,
    required this.lastChannels,
    required this.prevChannels,
  });

  Map<String, dynamic> toJson() => {
    'lv': lastVideos,
    'pv': prevVideos,
    'lc': lastChannels,
    'pc': prevChannels,
  };

  factory _History.fromJson(Map<String, dynamic> j) => _History(
    lastVideos: List<String>.from(j['lv'] ?? const []),
    prevVideos: List<String>.from(j['pv'] ?? const []),
    lastChannels: List<String>.from(j['lc'] ?? const []),
    prevChannels: List<String>.from(j['pc'] ?? const []),
  );

  factory _History.empty() => const _History(
    lastVideos: [],
    prevVideos: [],
    lastChannels: [],
    prevChannels: [],
  );
}

class _Stats {
  final Map<String, int> exposure;
  final Map<String, int> clicks;
  final Map<String, int> fastClicks;
  final Map<String, int> lastInteraction;

  const _Stats({
    required this.exposure,
    required this.clicks,
    required this.fastClicks,
    required this.lastInteraction,
  });

  factory _Stats.empty() => const _Stats(
    exposure: {},
    clicks: {},
    fastClicks: {},
    lastInteraction: {},
  );

  _Stats copyWith({
    Map<String, int>? exposure,
    Map<String, int>? clicks,
    Map<String, int>? fastClicks,
    Map<String, int>? lastInteraction,
  }) => _Stats(
    exposure: exposure ?? this.exposure,
    clicks: clicks ?? this.clicks,
    fastClicks: fastClicks ?? this.fastClicks,
    lastInteraction: lastInteraction ?? this.lastInteraction,
  );
}

class _Scored {
  final YoutubeVideo video;
  final double score;
  _Scored({required this.video, required this.score});
}
