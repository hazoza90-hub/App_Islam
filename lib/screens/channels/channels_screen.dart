import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/screens/channels/cache/image_cache_config.dart';
import 'package:islamic_app/screens/channels/features/favorites_manager.dart';
import 'package:islamic_app/screens/channels/helpers/time_format_helper.dart';
import 'package:islamic_app/screens/channels/scholar_profile_tiktok_screen.dart';
import 'package:islamic_app/screens/channels/scholar_profile_youtube_screen.dart';
import 'package:islamic_app/screens/channels/services/channel_background_sync_service.dart';
import 'package:islamic_app/screens/channels/services/channel_metadata_registry.dart';
import 'package:islamic_app/screens/channels/services/channel_usage_service.dart';
import 'package:islamic_app/screens/channels/services/channels_feed_recommender_service.dart';
import 'package:islamic_app/screens/channels/services/feed_cache_service.dart';
import 'package:islamic_app/screens/channels/services/search_ranking_service.dart';
import 'package:islamic_app/screens/channels/services/user_interest_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:islamic_app/screens/channels/shorts_player_screen.dart';
import 'package:islamic_app/screens/channels/widgets/channels_theme.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';

class ChannelsScreen extends StatefulWidget {
  final Color? primaryColor;
  final bool isVisible;

  /// Threshold after leaving the tab or backgrounding the app before
  /// returning triggers a smooth local pool rotation (no network wait).
  static const Duration feedRotationThreshold = Duration(minutes: 2);

  /// Returns `true` when the user stayed away at least [threshold].
  @visibleForTesting
  static bool shouldRotateFeedOnReturn({
    required DateTime? leftAt,
    required DateTime now,
    Duration threshold = feedRotationThreshold,
  }) {
    if (leftAt == null) return false;
    return now.difference(leftAt) >= threshold;
  }

  const ChannelsScreen({
    super.key,
    this.primaryColor,
    this.isVisible = true,
  });

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const Duration _staleCacheRefreshThreshold = Duration(minutes: 30);
  static const int _initialFeedBatchSize = 16;
  static const int _nextFeedBatchSize = 10;
  static const int _shortsInterval = 4;

  // ─────────────────────────────────────────────────────────────
  // State
  // ─────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> _scholars = [];
  List<YoutubeVideo> _allVideos = [];
  List<YoutubeVideo> _shortsVideos = [];
  List<Map<String, dynamic>> _tiktokEntries = [];

  final List<YoutubeVideo> _videoPool = [];
  final List<YoutubeVideo> _shortsPool = [];
  final Set<String> _loadedVideoIds = {};
  final Set<String> _sessionHiddenVideoIds = {};

  /// Holds newly discovered videos from silent background refresh until
  /// the user taps "توجد فيديوهات جديدة ↑" (no sudden jump while scrolling!).
  List<YoutubeVideo> _pendingRefreshVideos = [];
  List<YoutubeVideo> _pendingRefreshShorts = [];
  bool _hasNewVideosBanner = false;

  bool _loading = true;
  bool _loadingVideos = true;
  bool _loadingMore = false;
  bool _hasMoreVideos = true;
  bool _showingRecent = true;

  int _loadAttempts = 0;
  int _selectedScholarCategory = 0;
  String _selectedTopic = ChannelMetadataRegistry.topicForYou;
  int _feedSessionSeed = 0;

  String _searchQuery = '';
  bool _searchFocused = false;
  bool _isSearching = false;
  List<YoutubeVideo> _searchResults = [];

  bool _screenInitialized = false;
  bool _refreshInProgress = false;
  bool _progressiveRunning = false;
  bool _prefetchingNextBatch = false;

  List<YoutubeVideo> _prefetchedRegularVideos = [];
  List<YoutubeVideo> _prefetchedShortsVideos = [];

  List<String> _scholarCategories = ['الكل'];
  final Map<String, String> _scholarCategoryMap = {};

  // ─────────────────────────────────────────────────────────────
  // Controllers
  // ─────────────────────────────────────────────────────────────
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _feedScrollController = ScrollController();

  Timer? _feedRebuildDebounce;
  Timer? _searchDebounce;
  DateTime _lastScrollCheck = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastHiddenAt;
  bool _isUserScrolling = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _feedSessionSeed = DateTime.now().millisecondsSinceEpoch;

    _tabController = TabController(length: 3, vsync: this)
      ..addListener(_onTabChanged);

    _feedScrollController.addListener(_onFeedScrollThrottled);

    unawaited(_initAndLoad());
  }

  @override
  void didUpdateWidget(covariant ChannelsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isVisible && !widget.isVisible) {
      _lastHiddenAt = DateTime.now();
    } else if (!oldWidget.isVisible && widget.isVisible) {
      _maybeRotateOnReturn();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _lastHiddenAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed && widget.isVisible) {
      _maybeRotateOnReturn();
    }
  }

  void _maybeRotateOnReturn() {
    final leftAt = _lastHiddenAt;
    _lastHiddenAt = null;
    if (!ChannelsScreen.shouldRotateFeedOnReturn(
      leftAt: leftAt,
      now: DateTime.now(),
    )) {
      return;
    }
    _rotateFeedFromLocalPool();
  }

  void _rotateFeedFromLocalPool() {
    if (!mounted || _loadingVideos || _videoPool.isEmpty) return;
    if (_isSearching || _searchQuery.trim().isNotEmpty) return;

    _feedSessionSeed = DateTime.now().millisecondsSinceEpoch;
    unawaited(_applyLocalFeedRotation());
  }

  Future<void> _applyLocalFeedRotation() async {
    await _rebuildFeedFromPool(reset: true, deprioritizeShown: true);
    if (!mounted) return;
    unawaited(
      VideoHistoryService.markManyAsShown(
        _allVideos.take(20).map((v) => v.id).toList(),
      ),
    );
    if (_feedScrollController.hasClients &&
        _feedScrollController.offset > 0) {
      unawaited(
        _feedScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  void _onFeedScrollThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastScrollCheck).inMilliseconds < 180) return;
    _lastScrollCheck = now;

    if (!_feedScrollController.hasClients) return;
    _isUserScrolling = _feedScrollController.position.isScrollingNotifier.value;
    _onFeedScroll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _searchController.dispose();
    _feedScrollController.removeListener(_onFeedScrollThrottled);
    _feedScrollController.dispose();
    _searchDebounce?.cancel();
    _feedRebuildDebounce?.cancel();
    super.dispose();
  }

  // ─────────────────────────────────────────────────────────────
  // Init / Load
  // ─────────────────────────────────────────────────────────────
  Future<void> _initAndLoad() async {
    if (_screenInitialized) return;
    _screenInitialized = true;

    await Future.wait([
      VideoHistoryService.init(),
      ChannelUsageService.init(),
      ChannelBackgroundSyncService.init(),
      UserInterestService.init(),
    ]);

    await _loadData();
  }

  Future<void> _loadData() async {
    try {
      final jsonStr = await rootBundle.loadString('assets/json/channels.json');
      final List<dynamic> data = json.decode(jsonStr);
      final scholars =
          data.map((e) => Map<String, dynamic>.from(e as Map)).toList();

      // Populate global instant 0ms lookup registry
      ChannelMetadataRegistry.loadFromScholars(scholars);

      final cats = <String>{'الكل'};
      final tiktoks = <Map<String, dynamic>>[];
      _scholarCategoryMap.clear();

      for (final s in scholars) {
        final category = s['category']?.toString().trim() ?? '';
        if (category.isNotEmpty) {
          cats.add(category);
        }
        final name = s['name']?.toString().trim() ?? '';
        if (name.isNotEmpty && category.isNotEmpty) {
          _scholarCategoryMap[name] = category;
        }

        final platforms = s['platforms'] as List<dynamic>? ?? [];
        for (final p in platforms) {
          final pm = Map<String, dynamic>.from(p as Map);
          if (pm['icon'] == 'youtube') {
            final cid = pm['channelId']?.toString().trim() ?? '';
            if (cid.isNotEmpty && category.isNotEmpty) {
              _scholarCategoryMap[cid] = category;
            }
          } else if (pm['icon'] == 'tiktok') {
            tiktoks.add({
              'scholarName': s['name'],
              'scholarImage': s['image'],
              'flag': s['flag'],
              ...pm,
            });
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _scholars = scholars;
        _scholarCategories = cats.toList();
        _tiktokEntries = tiktoks;
        _loading = false;
      });

      unawaited(_scheduleBackgroundSyncForScholars(scholars));

      final cached = await FeedCacheService.loadFeed();
      final cacheAge = await FeedCacheService.getCacheAge();

      if (cached != null &&
          (cached.videos.isNotEmpty || cached.shorts.isNotEmpty)) {
        _videoPool
          ..clear()
          ..addAll(cached.videos);
        _shortsPool
          ..clear()
          ..addAll(cached.shorts);
        _loadedVideoIds
          ..clear()
          ..addAll({
            ...cached.videos.map((e) => e.id),
            ...cached.shorts.map((e) => e.id),
          });

        _feedSessionSeed = DateTime.now().millisecondsSinceEpoch;

        // Build personalized feed fast from cache, deprioritizing previously
        // shown videos so every new app launch surfaces fresh items at 0ms.
        await _rebuildFeedFromPool(reset: true, deprioritizeShown: true);

        if (!mounted) return;
        setState(() {
          _loadingVideos = false;
          _showingRecent = cached.showingRecent;
        });

        unawaited(
          ChannelsFeedRecommenderService.trackTopFeedExposure(
            _allVideos.take(7).toList(),
          ),
        );
        unawaited(
          VideoHistoryService.markManyAsShown(
            _allVideos.take(20).map((v) => v.id).toList(),
          ),
        );
        unawaited(
          _precacheInitialFeedImages(
            videos: _allVideos,
            shorts: _shortsVideos,
          ),
        );
        unawaited(_prefetchNextBatch());

        // Only trigger a silent background refresh if cache is older than 30 min.
        if (cacheAge == null || cacheAge >= _staleCacheRefreshThreshold) {
          unawaited(_refreshFeed(silentBackground: true));
        }

        return;
      }

      await _fetchAllVideos(scholars);
    } catch (e) {
      debugPrint('ChannelsScreen load error: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingVideos = false;
      });
    }
  }

  Future<void> _precacheInitialFeedImages({
    required List<YoutubeVideo> videos,
    required List<YoutubeVideo> shorts,
  }) async {
    if (!mounted) return;

    final items = <YoutubeVideo>[...videos.take(5), ...shorts.take(2)];
    for (final video in items) {
      if (!mounted) return;
      if (video.thumbnail.trim().isEmpty) continue;
      try {
        await precacheImage(
          CachedNetworkImageProvider(
            video.thumbnail,
            cacheManager: ImageCacheConfig.customCacheManager,
          ),
          context,
        );
      } catch (_) {}
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Lightweight Feed Building (no fake isolate!)
  // ─────────────────────────────────────────────────────────────
  Future<void> _rebuildFeedFromPool({
    bool reset = true,
    String? topicOverride,
    bool deprioritizeShown = false,
  }) async {
    final topic = topicOverride ?? _selectedTopic;
    final cleanVideos =
        _videoPool
            .where((v) => !_sessionHiddenVideoIds.contains(v.id))
            .toList();
    final cleanShorts =
        _shortsPool
            .where((v) => !_sessionHiddenVideoIds.contains(v.id))
            .toList();

    final built = await ChannelsFeedRecommenderService.buildSmartFeed(
      pool: cleanVideos,
      shortsPool: cleanShorts,
      sessionSeed: _feedSessionSeed,
      selectedTopic: topic,
      scholarCategories: _scholarCategoryMap,
      deprioritizeShown: deprioritizeShown,
    );

    if (!mounted) return;

    final targetCount =
        reset
            ? min(_initialFeedBatchSize, built.videos.length)
            : min(
              _allVideos.length + _nextFeedBatchSize,
              built.videos.length,
            );

    setState(() {
      _allVideos =
          built.videos
              .take(
                max(
                  targetCount,
                  built.videos.isNotEmpty
                      ? min(built.videos.length, _initialFeedBatchSize)
                      : 0,
                ),
              )
              .toList();
      _shortsVideos = built.shorts.take(24).toList();
      _showingRecent = built.showingRecent;
    });

    for (final v in _allVideos.take(10)) {
      unawaited(
        UserInterestService.trackExposure(
          channelId: v.channelId,
          channelTitle: v.channelTitle,
        ),
      );
    }
    unawaited(UserInterestService.saveExposures());
  }

  void _onTopicSelected(String topic) {
    if (_selectedTopic == topic) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedTopic = topic;
      _hasNewVideosBanner = false;
    });
    unawaited(_rebuildFeedFromPool(reset: true, topicOverride: topic));
    if (_feedScrollController.hasClients) {
      unawaited(
        _feedScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _applyPendingNewVideos() {
    if (_pendingRefreshVideos.isEmpty && _pendingRefreshShorts.isEmpty) {
      setState(() => _hasNewVideosBanner = false);
      return;
    }

    final newVids = List<YoutubeVideo>.from(_pendingRefreshVideos);
    final newShorts = List<YoutubeVideo>.from(_pendingRefreshShorts);

    _pendingRefreshVideos = [];
    _pendingRefreshShorts = [];

    final existingV = _videoPool.map((e) => e.id).toSet();
    final existingS = _shortsPool.map((e) => e.id).toSet();

    for (final v in newVids.reversed) {
      if (existingV.add(v.id)) {
        _videoPool.insert(0, v);
        _loadedVideoIds.add(v.id);
      }
    }
    for (final s in newShorts.reversed) {
      if (existingS.add(s.id)) {
        _shortsPool.insert(0, s);
        _loadedVideoIds.add(s.id);
      }
    }

    setState(() {
      _hasNewVideosBanner = false;
      _feedSessionSeed = DateTime.now().millisecondsSinceEpoch;
    });

    unawaited(_rebuildFeedFromPool(reset: true));
    unawaited(
      FeedCacheService.saveFeed(
        videos: _videoPool,
        shorts: _shortsPool,
        showingRecent: _showingRecent,
      ),
    );

    if (_feedScrollController.hasClients) {
      unawaited(
        _feedScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Background sync & fetching
  // ─────────────────────────────────────────────────────────────
  Future<void> _scheduleBackgroundSyncForScholars(
    List<Map<String, dynamic>> scholars,
  ) async {
    final requests = <ChannelSyncRequest>[];

    for (final scholar in scholars) {
      final platforms = scholar['platforms'] as List<dynamic>? ?? [];
      for (final p in platforms) {
        final pm = Map<String, dynamic>.from(p as Map);
        if (pm['icon'] == 'youtube') {
          final url = ChannelMetadataRegistry.extractYoutubePlatformUrl(pm);
          final handle = pm['handle']?.toString();
          if (url.isEmpty) break;

          final providedChannelId = pm['channelId']?.toString();
          final channelId = await YoutubeService.resolveChannelId(
            providedChannelId: providedChannelId,
            channelUrl: url,
            handle: handle,
          );

          if (channelId != null && channelId.isNotEmpty) {
            requests.add(
              ChannelSyncRequest(
                channelId: channelId,
                channelUrl: url,
                handle: handle,
                priorityKey: channelId,
                maxResults: 40,
                mode: ChannelSyncMode.latest,
              ),
            );
          }
          break;
        }
      }
    }

    if (requests.isEmpty) return;

    await ChannelBackgroundSyncService.enqueueChannels(
      requests,
      prioritizeByUsage: true,
    );
  }

  Future<void> _fetchFirstPaintVideos(List<Map<String, dynamic>> scholars) async {
    final allVids = <YoutubeVideo>[];
    final shorts = <YoutubeVideo>[];
    final seenIds = <String>{};

    final prioritized = List<Map<String, dynamic>>.from(scholars)
      ..sort((a, b) {
        final aScore = ChannelUsageService.getPriorityScore(
          _extractYoutubeChannelIdentity(a).$1,
        );
        final bScore = ChannelUsageService.getPriorityScore(
          _extractYoutubeChannelIdentity(b).$1,
        );
        return bScore.compareTo(aScore);
      });

    final topFew = prioritized.take(4).toList();

    await Future.wait(
      topFew.map((scholar) async {
        final platforms = scholar['platforms'] as List<dynamic>? ?? [];
        for (final p in platforms) {
          final pm = Map<String, dynamic>.from(p as Map);
          if (pm['icon'] == 'youtube') {
            try {
              final vids = await YoutubeService.getChannelVideos(
                channelUrl: ChannelMetadataRegistry.extractYoutubePlatformUrl(pm),
                handle: pm['handle']?.toString(),
                channelId: pm['channelId']?.toString(),
                maxResults: 5,
              );

              for (final v in vids) {
                if (v.id.isEmpty || v.title.trim().isEmpty) continue;
                if (seenIds.add(v.id)) {
                  if (YoutubeService.isLikelyShortVideo(v)) {
                    shorts.add(v);
                  } else {
                    allVids.add(v);
                  }
                }
              }
            } catch (_) {}
            break;
          }
        }
      }),
    );

    if (allVids.isEmpty && shorts.isEmpty) return;

    allVids.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    shorts.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));

    _updatePools(
      videos: _limitPerChannel(allVids, maxPerChannel: 3),
      shorts: _limitPerChannel(shorts, maxPerChannel: 2),
      ids: seenIds,
    );

    final feed = await ChannelsFeedRecommenderService.buildFastFeed(
      pool: List.from(_videoPool),
      shortsPool: List.from(_shortsPool),
      sessionSeed: _feedSessionSeed,
    );

    if (!mounted) return;
    setState(() {
      _allVideos = feed.videos;
      _shortsVideos = feed.shorts;
      _showingRecent = feed.showingRecent;
      _loadingVideos = false;
    });

    unawaited(
      _precacheInitialFeedImages(videos: feed.videos, shorts: feed.shorts),
    );
    unawaited(_prefetchNextBatch());
    unawaited(
      ChannelsFeedRecommenderService.trackTopFeedExposure(
        feed.videos.take(7).toList(),
      ),
    );
    unawaited(
      VideoHistoryService.markManyAsShown(
        feed.videos.take(12).map((v) => v.id).toList(),
      ),
    );
  }

  Future<void> _fetchAllVideos(List<Map<String, dynamic>> scholars) async {
    await _fetchFirstPaintVideos(scholars);

    Future.delayed(const Duration(milliseconds: 600), () async {
      if (!mounted) return;
      await _fetchAllVideosProgressive(scholars);
    });
  }

  Future<void> _fetchAllVideosProgressive(
    List<Map<String, dynamic>> scholars,
  ) async {
    if (_progressiveRunning) return;
    _progressiveRunning = true;

    final allVids = List<YoutubeVideo>.from(_videoPool);
    final shorts = List<YoutubeVideo>.from(_shortsPool);
    final seenIds = Set<String>.from(_loadedVideoIds);

    try {
      final shuffled = List<Map<String, dynamic>>.from(scholars)
        ..shuffle(Random());

      shuffled.sort((a, b) {
        final aScore = ChannelUsageService.getPriorityScore(
          _extractYoutubeChannelIdentity(a).$1,
        );
        final bScore = ChannelUsageService.getPriorityScore(
          _extractYoutubeChannelIdentity(b).$1,
        );
        return bScore.compareTo(aScore);
      });

      for (int i = 0; i < shuffled.length; i += 4) {
        if (!mounted) return;
        final batch = shuffled.skip(i).take(4).toList();

        await Future.wait(
          batch.map((s) async {
            final platforms = s['platforms'] as List<dynamic>? ?? [];
            for (final p in platforms) {
              final pm = Map<String, dynamic>.from(p as Map);
              if (pm['icon'] == 'youtube') {
                try {
                  final vids = await YoutubeService.getChannelLatestBatch(
                    channelUrl: ChannelMetadataRegistry.extractYoutubePlatformUrl(pm),
                    handle: pm['handle']?.toString(),
                    channelId: pm['channelId']?.toString(),
                    maxResults: 10,
                  );

                  for (final v in vids) {
                    if (v.id.isEmpty || v.title.trim().isEmpty) continue;
                    if (seenIds.add(v.id)) {
                      if (YoutubeService.isLikelyShortVideo(v)) {
                        shorts.add(v);
                      } else {
                        allVids.add(v);
                      }
                    } else if (v.duration.trim().isNotEmpty) {
                      final idx = allVids.indexWhere((e) => e.id == v.id);
                      if (idx != -1 && allVids[idx].duration.trim().isEmpty) {
                        allVids[idx] = YoutubeService.mergeVideoMetadataLists(
                          primary: [allVids[idx]],
                          secondary: [v],
                        ).first;
                      }
                    }
                  }
                } catch (_) {}
                break;
              }
            }
          }),
        );

        if (i > 0 && i % 12 == 0) {
          allVids.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
          shorts.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
          _updatePools(
            videos: _limitPerChannel(allVids, maxPerChannel: 3),
            shorts: _limitPerChannel(shorts, maxPerChannel: 2),
            ids: seenIds,
          );
          if (!_isUserScrolling) {
            _scheduleRebuildFeed();
          }
        }

        await Future.delayed(const Duration(milliseconds: 50));
      }

      allVids.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      shorts.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      _updatePools(
        videos: _limitPerChannel(allVids, maxPerChannel: 3),
        shorts: _limitPerChannel(shorts, maxPerChannel: 2),
        ids: seenIds,
      );

      if ((_videoPool.isNotEmpty || _shortsPool.isNotEmpty) && mounted) {
        await FeedCacheService.saveFeed(
          videos: _videoPool,
          shorts: _shortsPool,
        );
        await _rebuildFeedFromPool(reset: _allVideos.isEmpty);
      }
    } finally {
      _progressiveRunning = false;
      if (mounted) {
        setState(() => _loadingVideos = false);
      }
    }
  }

  void _scheduleRebuildFeed() {
    if (_refreshInProgress) return;
    _feedRebuildDebounce?.cancel();
    _feedRebuildDebounce = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      if (_isUserScrolling) {
        _scheduleRebuildFeed();
        return;
      }
      unawaited(_rebuildFeedFromPool(reset: _allVideos.isEmpty));
    });
  }

  Future<(List<YoutubeVideo>, List<YoutubeVideo>)> _collectVideosFromScholars({
    required List<Map<String, dynamic>> scholars,
    int maxPerChannel = 6,
  }) async {
    final allVids = <YoutubeVideo>[];
    final shorts = <YoutubeVideo>[];
    final seenIds = <String>{};

    await Future.wait(
      scholars.map((s) async {
        final platforms = s['platforms'] as List<dynamic>? ?? [];
        for (final p in platforms) {
          final pm = Map<String, dynamic>.from(p as Map);
          if (pm['icon'] == 'youtube') {
            try {
              final vids = await YoutubeService.getChannelVideos(
                channelUrl: ChannelMetadataRegistry.extractYoutubePlatformUrl(pm),
                handle: pm['handle']?.toString(),
                channelId: pm['channelId']?.toString(),
                maxResults: maxPerChannel,
              );
              for (final v in vids) {
                if (v.id.isEmpty || v.title.trim().isEmpty) continue;
                if (seenIds.add(v.id)) {
                  if (YoutubeService.isLikelyShortVideo(v)) {
                    shorts.add(v);
                  } else {
                    allVids.add(v);
                  }
                }
              }
            } catch (_) {}
            break;
          }
        }
      }),
    );

    allVids.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    shorts.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return (allVids, shorts);
  }

  Future<void> _refreshFeed({bool silentBackground = false}) async {
    if (_refreshInProgress || _scholars.isEmpty) return;
    _refreshInProgress = true;

    try {
      final sampled = List<Map<String, dynamic>>.from(_scholars)
        ..shuffle(Random());
      final selected = sampled.take(5).toList();

      final (fetchedVideos, fetchedShorts) = await _collectVideosFromScholars(
        scholars: selected,
        maxPerChannel: 5,
      );

      if (fetchedVideos.isEmpty && fetchedShorts.isEmpty) return;

      final currentIds = <String>{
        ..._videoPool.map((e) => e.id),
        ..._shortsPool.map((e) => e.id),
      };

      final brandNewVideos =
          fetchedVideos
              .where(
                (v) =>
                    !currentIds.contains(v.id) &&
                    !_sessionHiddenVideoIds.contains(v.id),
              )
              .toList();
      final brandNewShorts =
          fetchedShorts
              .where(
                (v) =>
                    !currentIds.contains(v.id) &&
                    !_sessionHiddenVideoIds.contains(v.id),
              )
              .toList();

      if (!mounted) return;

      if (silentBackground && _allVideos.isNotEmpty) {
        // NEVER suddenly jump/replace the feed while the user is browsing!
        if (brandNewVideos.isNotEmpty || brandNewShorts.isNotEmpty) {
          _pendingRefreshVideos = brandNewVideos;
          _pendingRefreshShorts = brandNewShorts;
          setState(() => _hasNewVideosBanner = true);
        }
        return;
      }

      // User explicitly pulled to refresh: merge & rebuild immediately
      for (final v in brandNewVideos.reversed) {
        _videoPool.insert(0, v);
        _loadedVideoIds.add(v.id);
      }
      for (final s in brandNewShorts.reversed) {
        _shortsPool.insert(0, s);
        _loadedVideoIds.add(s.id);
      }

      _feedSessionSeed = DateTime.now().millisecondsSinceEpoch;
      _pendingRefreshVideos = [];
      _pendingRefreshShorts = [];
      setState(() => _hasNewVideosBanner = false);

      await _rebuildFeedFromPool(reset: true);

      unawaited(
        FeedCacheService.saveFeed(
          videos: _videoPool,
          shorts: _shortsPool,
          showingRecent: _showingRecent,
        ),
      );
    } catch (e) {
      debugPrint('refreshFeed error: $e');
    } finally {
      _refreshInProgress = false;
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Pagination / Prefetch
  // ─────────────────────────────────────────────────────────────
  void _onFeedScroll() {
    if (_tabController.index != 0) return;
    if (!_feedScrollController.hasClients) return;
    if (_loadingVideos || _searchQuery.isNotEmpty) return;

    final pos = _feedScrollController.position;
    final maxScroll = pos.maxScrollExtent;
    if (maxScroll <= 0) return;

    final ratio = pos.pixels / maxScroll;

    if (!_prefetchingNextBatch &&
        _prefetchedRegularVideos.isEmpty &&
        ratio >= 0.50) {
      unawaited(_prefetchNextBatch());
    }

    if (!_loadingMore && _hasMoreVideos && ratio >= 0.78) {
      unawaited(_autoLoadMore());
    }
  }

  Future<void> _autoLoadMore() async {
    if (_loadingMore || !_hasMoreVideos) return;

    if (_prefetchedRegularVideos.isNotEmpty ||
        _prefetchedShortsVideos.isNotEmpty) {
      await _consumePrefetchedBatch();
      return;
    }

    await _loadMoreVideos();
  }

  Future<void> _prefetchNextBatch() async {
    if (_prefetchingNextBatch || !_hasMoreVideos || _scholars.isEmpty) return;
    _prefetchingNextBatch = true;

    try {
      final selected = _selectDiverseScholars(count: 6);
      final nextRegular = <YoutubeVideo>[];
      final nextShorts = <YoutubeVideo>[];
      final existingIds = <String>{
        ..._loadedVideoIds,
        ..._allVideos.map((v) => v.id),
      };

      final terms = [
        '',
        'محاضرة',
        'درس',
        'خطبة',
        'تفسير',
        'فتوى',
        'شرح',
        'فقه',
        'حديث',
        'قرآن',
        'دعاء',
        'موعظة',
      ];
      final baseIndex = _loadAttempts % terms.length;

      await Future.wait(
        selected.asMap().entries.map((entry) async {
          final i = entry.key;
          final scholar = entry.value;
          final platforms = scholar['platforms'] as List<dynamic>? ?? [];
          for (final p in platforms) {
            final pm = Map<String, dynamic>.from(p as Map);
            if (pm['icon'] == 'youtube') {
              try {
                final term = terms[(baseIndex + i) % terms.length];
                final vids =
                    term.isEmpty
                        ? await YoutubeService.getChannelLatestBatch(
                          channelUrl:
                              ChannelMetadataRegistry.extractYoutubePlatformUrl(
                                pm,
                              ),
                          handle: pm['handle']?.toString(),
                          channelId: pm['channelId']?.toString(),
                          maxResults: 6,
                        )
                        : await YoutubeService.searchInChannelByUrl(
                          channelUrl:
                              ChannelMetadataRegistry.extractYoutubePlatformUrl(
                                pm,
                              ),
                          handle: pm['handle']?.toString(),
                          channelId: pm['channelId']?.toString(),
                          query: term,
                          maxResults: 6,
                        );
                int added = 0;
                for (final v in vids) {
                  if (v.id.isEmpty || v.title.trim().isEmpty) continue;
                  if (existingIds.contains(v.id)) continue;
                  if (nextRegular.any((e) => e.id == v.id) ||
                      nextShorts.any((e) => e.id == v.id)) {
                    continue;
                  }
                  if (YoutubeService.isLikelyShortVideo(v)) {
                    nextShorts.add(v);
                  } else {
                    nextRegular.add(v);
                  }
                  added++;
                  if (added >= 2) break;
                }
              } catch (_) {}
              break;
            }
          }
        }),
      );

      _prefetchedRegularVideos = _limitPerChannel(
        nextRegular,
        maxPerChannel: 2,
      );
      _prefetchedShortsVideos = _limitPerChannel(
        nextShorts,
        maxPerChannel: 2,
      );
    } catch (e) {
      debugPrint('_prefetchNextBatch error: $e');
    } finally {
      _prefetchingNextBatch = false;
    }
  }

  Future<void> _consumePrefetchedBatch() async {
    if (_loadingMore) return;

    final newRegular = List<YoutubeVideo>.from(_prefetchedRegularVideos);
    final newShorts = List<YoutubeVideo>.from(_prefetchedShortsVideos);
    _prefetchedRegularVideos = [];
    _prefetchedShortsVideos = [];

    if (newRegular.isEmpty && newShorts.isEmpty) {
      await _loadMoreVideos();
      return;
    }

    setState(() => _loadingMore = true);
    try {
      final existingIds = {
        ..._loadedVideoIds,
        ..._videoPool.map((v) => v.id),
      };
      final filteredReg =
          newRegular.where((v) => !existingIds.contains(v.id)).toList();
      final filteredShorts =
          newShorts.where((v) => !existingIds.contains(v.id)).toList();

      if (filteredReg.isEmpty && filteredShorts.isEmpty) {
        if (mounted) setState(() => _loadingMore = false);
        await _loadMoreVideos();
        return;
      }

      for (final v in filteredReg) {
        _loadedVideoIds.add(v.id);
        _videoPool.add(v);
      }
      for (final s in filteredShorts) {
        _loadedVideoIds.add(s.id);
        _shortsPool.add(s);
      }

      await _rebuildFeedFromPool(reset: false);
      unawaited(
        FeedCacheService.saveFeed(
          videos: _videoPool,
          shorts: _shortsPool,
          showingRecent: _showingRecent,
        ),
      );
      unawaited(_prefetchNextBatch());
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _loadMoreVideos() async {
    if (_loadingMore || !_hasMoreVideos || !mounted) return;
    if (_loadAttempts >= 5) {
      setState(() => _hasMoreVideos = false);
      return;
    }

    setState(() => _loadingMore = true);
    try {
      final selectedScholars = _selectDiverseScholars(count: 6);
      final (rawVideos, rawShorts) = await _collectVideosFromScholars(
        scholars: selectedScholars,
        maxPerChannel: 6,
      );

      final existingIds = <String>{
        ..._loadedVideoIds,
        ..._videoPool.map((v) => v.id),
      };
      final newRegular =
          rawVideos.where((v) => !existingIds.contains(v.id)).toList();
      final newShorts =
          rawShorts.where((v) => !existingIds.contains(v.id)).toList();

      if (newRegular.isEmpty && newShorts.isEmpty) {
        _loadAttempts++;
        if (_loadAttempts >= 5 && mounted) {
          setState(() => _hasMoreVideos = false);
        }
        return;
      }

      _loadAttempts = 0;
      for (final v in _limitPerChannel(newRegular, maxPerChannel: 2)) {
        _loadedVideoIds.add(v.id);
        _videoPool.add(v);
      }
      for (final s in _limitPerChannel(newShorts, maxPerChannel: 2)) {
        _loadedVideoIds.add(s.id);
        _shortsPool.add(s);
      }

      await _rebuildFeedFromPool(reset: false);
      unawaited(
        FeedCacheService.saveFeed(
          videos: _videoPool,
          shorts: _shortsPool,
          showingRecent: _showingRecent,
        ),
      );
    } catch (e) {
      debugPrint('_loadMoreVideos error: $e');
      _loadAttempts++;
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  List<Map<String, dynamic>> _selectDiverseScholars({required int count}) {
    if (_scholars.isEmpty) return [];
    final shuffled = List<Map<String, dynamic>>.from(_scholars)
      ..shuffle(Random());
    return shuffled.take(count).toList();
  }

  List<YoutubeVideo> _limitPerChannel(
    List<YoutubeVideo> videos, {
    int maxPerChannel = 3,
  }) {
    final counts = <String, int>{};
    final seen = <String>{};
    final result = <YoutubeVideo>[];

    for (final video in videos) {
      if (video.id.isEmpty || !seen.add(video.id)) continue;
      final channelKey =
          video.channelId.isNotEmpty ? video.channelId : video.channelTitle;
      if (channelKey.isEmpty) {
        result.add(video);
        continue;
      }
      final current = counts[channelKey] ?? 0;
      if (current >= maxPerChannel) continue;
      counts[channelKey] = current + 1;
      result.add(video);
    }
    return result;
  }

  void _updatePools({
    required List<YoutubeVideo> videos,
    required List<YoutubeVideo> shorts,
    required Set<String> ids,
  }) {
    _videoPool
      ..clear()
      ..addAll(videos);
    _shortsPool
      ..clear()
      ..addAll(shorts);
    _loadedVideoIds
      ..clear()
      ..addAll(ids);
  }

  (String, String?) _extractYoutubeChannelIdentity(
    Map<String, dynamic> scholar,
  ) {
    final platforms = scholar['platforms'] as List<dynamic>? ?? [];
    for (final p in platforms) {
      final pm = Map<String, dynamic>.from(p as Map);
      if (pm['icon'] == 'youtube') {
        final cid = pm['channelId']?.toString() ?? '';
        final resolvedUrl = ChannelMetadataRegistry.extractYoutubePlatformUrl(pm);
        final key =
            cid.isNotEmpty
                ? cid
                : (resolvedUrl.isNotEmpty
                    ? resolvedUrl
                    : (pm['handle']?.toString() ??
                        scholar['name']?.toString() ??
                        ''));
        return (key, pm['handle']?.toString());
      }
    }
    return (scholar['name']?.toString() ?? '', null);
  }

  // ─────────────────────────────────────────────────────────────
  // Search
  // ─────────────────────────────────────────────────────────────
  void _onSearchChanged(String value) {
    if (!mounted) return;
    setState(() => _searchQuery = value);

    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      if (value.trim().isNotEmpty && _tabController.index == 0) {
        unawaited(_performSearch());
      } else if (value.trim().isEmpty) {
        if (!mounted) return;
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    });
  }

  void _clearSearch() {
    _searchController.clear();
    if (!mounted) return;
    setState(() {
      _searchQuery = '';
      _searchResults = [];
      _isSearching = false;
    });
    HapticFeedback.lightImpact();
  }

  Future<void> _performSearch() async {
    final query = _searchQuery.trim();
    if (query.isEmpty) return;

    if (mounted) {
      setState(() => _isSearching = true);
    }

    try {
      final rawResults = await YoutubeService.searchVideos(
        query: query,
        maxResults: 40,
      );

      final ranked = SearchRankingService.rankResults(
        query: query,
        results: rawResults,
      );

      for (final v in ranked.take(10)) {
        final ch = v.channelId.isNotEmpty ? v.channelId : v.channelTitle;
        if (ch.isNotEmpty) {
          unawaited(ChannelUsageService.markSearchHit(ch));
        }
      }

      if (!mounted) return;
      setState(() {
        _searchResults = ranked;
        _isSearching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSearching = false);
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Quick Actions ("غير مهتم", Watch Later, Favorite, Open Channel)
  // ─────────────────────────────────────────────────────────────
  void _markNotInterested(YoutubeVideo video) {
    final originalIndex = _allVideos.indexWhere((v) => v.id == video.id);
    _sessionHiddenVideoIds.add(video.id);

    unawaited(
      UserInterestService.trackVideoSkip(
        videoId: video.id,
        channelId: video.channelId,
        channelTitle: video.channelTitle,
        videoTitle: video.title,
        description: video.description,
      ),
    );

    setState(() {
      _allVideos = _allVideos.where((v) => v.id != video.id).toList();
      _pendingRefreshVideos =
          _pendingRefreshVideos.where((v) => v.id != video.id).toList();
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'تم إخفاء الفيديو ولن نُكثر من اقتراحه',
            style: GoogleFonts.cairo(fontSize: 13),
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'تراجع',
            onPressed: () {
              _sessionHiddenVideoIds.remove(video.id);
              unawaited(
                UserInterestService.undoVideoSkip(
                  videoId: video.id,
                  channelId: video.channelId,
                  channelTitle: video.channelTitle,
                ),
              );
              if (!mounted) return;
              setState(() {
                final updated = List<YoutubeVideo>.from(_allVideos);
                if (!updated.any((v) => v.id == video.id)) {
                  final insertAt = originalIndex.clamp(0, updated.length);
                  updated.insert(insertAt, video);
                }
                _allVideos = updated;
              });
            },
          ),
        ),
      );
  }

  Future<void> _toggleWatchLater(YoutubeVideo video) async {
    final fav = await FavoritesManager.getInstance();
    await fav.toggleWatchLater(video);
    final added = fav.isInWatchLater(video.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added ? 'تم الحفظ في المشاهدة لاحقاً' : 'تمت الإزالة من المشاهدة لاحقاً',
          style: GoogleFonts.cairo(fontSize: 13),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _toggleFavorite(YoutubeVideo video) async {
    final fav = await FavoritesManager.getInstance();
    await fav.toggleVideoFavorite(video);
    final added = fav.isVideoFavorite(video.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added ? 'تمت الإضافة إلى المفضلة' : 'تمت الإزالة من المفضلة',
          style: GoogleFonts.cairo(fontSize: 13),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openScholarForVideo(YoutubeVideo video) {
    final meta = ChannelMetadataRegistry.lookup(
      channelId: video.channelId,
      channelTitle: video.channelTitle,
    );
    final scholarMap =
        meta?.scholar ??
        ChannelMetadataRegistry.buildFallbackScholar(
          channelId: video.channelId,
          channelTitle: video.channelTitle,
        );
    final key = video.channelId.isNotEmpty ? video.channelId : video.channelTitle;
    if (key.isNotEmpty) {
      unawaited(ChannelUsageService.markChannelOpened(key));
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScholarProfileYoutubeScreen(scholar: scholarMap),
      ),
    );
  }

  void _showVideoMenu(YoutubeVideo video, ChannelsTheme t) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: t.captionColor.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.watch_later_outlined, color: t.textColor),
                  title: Text(
                    'المشاهدة لاحقاً',
                    style: GoogleFonts.cairo(
                      color: t.textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    unawaited(_toggleWatchLater(video));
                  },
                ),
                ListTile(
                  leading: Icon(Icons.favorite_border_rounded, color: t.textColor),
                  title: Text(
                    'أضف للمفضلة',
                    style: GoogleFonts.cairo(
                      color: t.textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    unawaited(_toggleFavorite(video));
                  },
                ),
                ListTile(
                  leading: Icon(Icons.person_outline_rounded, color: t.textColor),
                  title: Text(
                    'فتح قناة الشيخ',
                    style: GoogleFonts.cairo(
                      color: t.textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _openScholarForVideo(video);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.not_interested_rounded,
                    color: Colors.redAccent,
                  ),
                  title: Text(
                    'غير مهتم',
                    style: GoogleFonts.cairo(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _markNotInterested(video);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Resume watching
  // ─────────────────────────────────────────────────────────────
  List<YoutubeVideo> _buildResumeWatchingVideos() {
    final resumeIds = VideoHistoryService.getResumeVideoIds(limit: 12);
    if (resumeIds.isEmpty) return [];

    final map = <String, YoutubeVideo>{};
    for (final v in _videoPool) {
      map[v.id] = v;
    }
    for (final v in _allVideos) {
      map[v.id] = v;
    }

    final items = <YoutubeVideo>[];
    for (final id in resumeIds) {
      final video = map[id];
      if (video != null &&
          !_sessionHiddenVideoIds.contains(video.id) &&
          !YoutubeService.isLikelyShortVideo(video)) {
        items.add(video);
      }
    }
    return items;
  }

  // ─────────────────────────────────────────────────────────────
  // Instant Navigation (NO await analytics, NO dummy route!)
  // ─────────────────────────────────────────────────────────────
  void _openVideoPlayer(YoutubeVideo video) {
    // Fire-and-forget click & exposure tracking (NEVER await before opening!)
    unawaited(
      UserInterestService.trackVideoClick(
        videoId: video.id,
        channelId: video.channelId,
        channelTitle: video.channelTitle,
        videoTitle: video.title,
        description: video.description,
      ),
    );

    final topVisibleIds = _allVideos.take(7).map((v) => v.id).toSet();
    if (topVisibleIds.contains(video.id)) {
      unawaited(ChannelsFeedRecommenderService.trackTopFeedClick(video));
    }

    final channelKey =
        video.channelId.isNotEmpty ? video.channelId : video.channelTitle;
    if (channelKey.isNotEmpty) {
      unawaited(
        ChannelUsageService.markVideoStarted(
          channelId: channelKey,
          videoId: video.id,
        ),
      );
    }

    if (YoutubeService.isLikelyShortVideo(video)) {
      final shortsList = _shortsVideos.isNotEmpty ? _shortsVideos : [video];
      final index = shortsList.indexWhere((v) => v.id == video.id);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (_) => ShortsPlayerScreen(
                shorts: shortsList,
                initialIndex: index >= 0 ? index : 0,
              ),
        ),
      ).then((_) {
        if (mounted && !_loadingVideos) setState(() {});
      });
      return;
    }

    // Instant 0ms open via unified YouTubePlayerSession (no dummy route!)
    final meta = ChannelMetadataRegistry.lookup(
      channelId: video.channelId,
      channelTitle: video.channelTitle,
    );
    final primary =
        widget.primaryColor ?? Theme.of(context).colorScheme.primary;

    unawaited(
      YouTubePlayerSession().open(
        url:
            video.url.isNotEmpty
                ? video.url
                : 'https://www.youtube.com/watch?v=${video.id}',
        title: video.title,
        subtitle: video.channelTitle,
        primary: primary,
        publishedAt: video.publishedAt.toIso8601String(),
        isChannelVideo: true,
        channelId: video.channelId,
        viewCount: YoutubeService.formatViews(video.viewCount),
        channelAvatarUrl: meta?.avatarUrl ?? '',
        channelSubscribers: meta?.subscribersFormatted ?? '',
        description: video.description,
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Build
  // ─────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final t = ChannelsTheme(isDark: isDark);
    final w = MediaQuery.of(context).size.width;
    final canPop = Navigator.of(context).canPop();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: t.scaffoldBg,
          body: SafeArea(
            child:
                _loading
                    ? _LoadingView(theme: t)
                    : Column(
                      children: [
                        _Header(
                          theme: t,
                          w: w,
                          count: _scholars.length,
                          onBack: canPop ? () => Navigator.pop(context) : null,
                        ),
                        _SearchBar(
                          theme: t,
                          w: w,
                          controller: _searchController,
                          focused: _searchFocused,
                          query: _searchQuery,
                          onChanged: _onSearchChanged,
                          onClear: _clearSearch,
                          onFocusChanged: (f) {
                            if (!mounted) return;
                            setState(() => _searchFocused = f);
                          },
                          onSubmit: () => unawaited(_performSearch()),
                        ),
                        SizedBox(height: w * 0.015),
                        _TabBar(theme: t, w: w, controller: _tabController),
                        SizedBox(height: w * 0.01),
                        Expanded(
                          child: TabBarView(
                            controller: _tabController,
                            physics: const BouncingScrollPhysics(),
                            children: [
                              _buildYoutubeTab(t, w),
                              _buildTiktokTab(t, w),
                              _buildScholarsTab(t, w),
                            ],
                          ),
                        ),
                      ],
                    ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Tabs
  // ─────────────────────────────────────────────────────────────
  Widget _buildYoutubeTab(ChannelsTheme t, double w) {
    final hasSearch = _searchQuery.trim().isNotEmpty;

    return Stack(
      children: [
        Column(
          children: [
            if (!hasSearch)
              _TopicFilterBar(
                topics: ChannelMetadataRegistry.feedTopics,
                selectedTopic: _selectedTopic,
                theme: t,
                w: w,
                onSelected: _onTopicSelected,
              ),
            Expanded(child: _buildYoutubeFeedBody(t, w, hasSearch: hasSearch)),
          ],
        ),

        // Floating pill when silent background refresh found new videos
        if (_hasNewVideosBanner && !hasSearch)
          Positioned(
            top: 48,
            left: 0,
            right: 0,
            child: Center(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _applyPendingNewVideos,
                  borderRadius: BorderRadius.circular(24),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: t.primaryColor,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.arrow_upward_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'توجد فيديوهات جديدة',
                          style: t.bannerTitleStyle,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildYoutubeFeedBody(
    ChannelsTheme t,
    double w, {
    required bool hasSearch,
  }) {
    if (_loadingVideos && _allVideos.isEmpty && _shortsVideos.isEmpty) {
      return _VideoShimmer(theme: t, w: w);
    }

    if (_isSearching) {
      return Center(child: CircularProgressIndicator(color: t.primaryColor));
    }

    // Proper empty search state (NEVER fall back to _allVideos!)
    if (hasSearch && _searchResults.isEmpty) {
      return _EmptyView(
        theme: t,
        w: w,
        title: 'لا توجد نتائج لـ "${_searchQuery.trim()}"',
      );
    }

    final videos = hasSearch ? _searchResults : _allVideos;
    final shorts = hasSearch ? const <YoutubeVideo>[] : _shortsVideos;
    final resumeWatching =
        (!hasSearch && _selectedTopic == ChannelMetadataRegistry.topicForYou)
            ? _buildResumeWatchingVideos()
            : const <YoutubeVideo>[];

    if (videos.isEmpty && shorts.isEmpty) {
      return _EmptyView(
        theme: t,
        w: w,
        title:
            _selectedTopic == ChannelMetadataRegistry.topicForYou ||
                    _selectedTopic == ChannelMetadataRegistry.topicAll
                ? 'لا توجد فيديوهات'
                : 'لا توجد فيديوهات في تصنيف "$_selectedTopic"',
      );
    }

    // Build flat feed descriptors on-demand (zero cached Widget trees!)
    final feedEntries = _buildFeedEntries(videos, shorts);

    return RefreshIndicator(
      onRefresh: () => _refreshFeed(silentBackground: false),
      color: t.primaryColor,
      strokeWidth: 2,
      displacement: 28,
      child: CustomScrollView(
        controller: _feedScrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        cacheExtent: 800,
        slivers: [
          if (resumeWatching.isNotEmpty)
            SliverToBoxAdapter(
              child: _ResumeWatchingSection(
                theme: t,
                w: w,
                videos: resumeWatching,
                onTap: _openVideoPlayer,
              ),
            ),

          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final entry = feedEntries[index];
                if (entry.isShorts) {
                  return RepaintBoundary(
                    child: _ShortsSection(
                      key: ValueKey('shorts_${entry.shortsChunkIndex}'),
                      shorts: entry.shortsSlice!,
                      theme: t,
                      w: w,
                      onVideoTap: _openVideoPlayer,
                    ),
                  );
                }
                final video = entry.video!;
                final meta = ChannelMetadataRegistry.lookup(
                  channelId: video.channelId,
                  channelTitle: video.channelTitle,
                );
                return RepaintBoundary(
                  child: _YTVideoCard(
                    key: ValueKey('v_${video.id}'),
                    video: video,
                    channelAvatarUrl: meta?.avatarUrl ?? '',
                    theme: t,
                    w: w,
                    onTap: () => _openVideoPlayer(video),
                    onMoreTap: () => _showVideoMenu(video, t),
                    onChannelTap: () => _openScholarForVideo(video),
                    timeAgo: TimeFormatHelper.timeAgoArabic,
                  ),
                );
              },
              childCount: feedEntries.length,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
              addSemanticIndexes: false,
            ),
          ),

          if (!hasSearch)
            SliverToBoxAdapter(
              child: _FeedFooter(
                isLoading: _loadingMore,
                hasMore: _hasMoreVideos,
                theme: t,
                w: w,
                onRefresh: () => unawaited(_refreshFeed(silentBackground: false)),
              ),
            ),

          SliverPadding(padding: EdgeInsets.only(bottom: w * 0.08)),
        ],
      ),
    );
  }

  /// Interleaves a 2×2 Shorts grid every [_shortsInterval] (4) regular videos.
  List<_FeedEntry> _buildFeedEntries(
    List<YoutubeVideo> videos,
    List<YoutubeVideo> shorts,
  ) {
    final entries = <_FeedEntry>[];
    int shortsCursor = 0;
    int chunkIndex = 0;

    for (int i = 0; i < videos.length; i++) {
      entries.add(_FeedEntry.video(videos[i]));

      if ((i + 1) % _shortsInterval == 0 && shortsCursor < shorts.length) {
        final take = min(4, shorts.length - shortsCursor);
        if (take > 0) {
          entries.add(
            _FeedEntry.shorts(
              shorts.sublist(shortsCursor, shortsCursor + take),
              chunkIndex++,
            ),
          );
          shortsCursor += take;
        }
      }
    }

    return entries;
  }

  Widget _buildTiktokTab(ChannelsTheme t, double w) {
    final query = _searchQuery.trim().toLowerCase();
    final list =
        query.isEmpty
            ? _tiktokEntries
            : _tiktokEntries
                .where(
                  (e) => (e['scholarName'] ?? '')
                      .toString()
                      .toLowerCase()
                      .contains(query),
                )
                .toList();

    if (list.isEmpty) {
      return _EmptyView(theme: t, w: w, title: 'لا توجد حسابات');
    }

    return ListView.separated(
      padding: EdgeInsets.symmetric(horizontal: w * 0.04, vertical: w * 0.02),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      itemCount: list.length,
      separatorBuilder: (_, _) => SizedBox(height: w * 0.025),
      itemBuilder:
          (_, i) => _TiktokCard(
            data: list[i],
            theme: t,
            w: w,
            onTap:
                () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder:
                        (_) => ScholarProfileTiktokScreen(tiktokData: list[i]),
                  ),
                ),
          ),
    );
  }

  Widget _buildScholarsTab(ChannelsTheme t, double w) {
    var list = _scholars;

    if (_selectedScholarCategory > 0 &&
        _selectedScholarCategory < _scholarCategories.length) {
      final selectedCat = _scholarCategories[_selectedScholarCategory];
      list = list.where((s) => s['category'] == selectedCat).toList();
    }

    final query = _searchQuery.trim().toLowerCase();
    if (query.isNotEmpty) {
      list =
          list
              .where(
                (s) => (s['name'] ?? '')
                    .toString()
                    .toLowerCase()
                    .contains(query),
              )
              .toList();
    }

    return Column(
      children: [
        SizedBox(
          height: (w * 0.09).clamp(36.0, 42.0),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: w * 0.04),
            physics: const BouncingScrollPhysics(),
            itemCount: _scholarCategories.length,
            separatorBuilder: (_, _) => SizedBox(width: w * 0.02),
            itemBuilder: (_, i) {
              final sel = i == _selectedScholarCategory;
              return GestureDetector(
                onTap: () {
                  if (!mounted) return;
                  setState(() => _selectedScholarCategory = i);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: EdgeInsets.symmetric(horizontal: w * 0.035),
                  decoration: BoxDecoration(
                    color: sel ? t.primaryColor : t.chipBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: sel ? t.primaryColor : t.chipBorder,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      _scholarCategories[i],
                      style: GoogleFonts.cairo(
                        fontSize: (w * 0.03).clamp(11.0, 14.0),
                        fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                        color: sel ? Colors.white : t.chipText,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(height: w * 0.015),
        Expanded(
          child:
              list.isEmpty
                  ? _EmptyView(theme: t, w: w, title: 'لا توجد نتائج')
                  : ListView.separated(
                    padding: EdgeInsets.symmetric(
                      horizontal: w * 0.04,
                      vertical: w * 0.01,
                    ),
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => SizedBox(height: w * 0.025),
                    itemBuilder:
                        (_, i) => _ScholarCard(
                          scholar: list[i],
                          theme: t,
                          w: w,
                          onTap: () async {
                            final platforms =
                                list[i]['platforms'] as List<dynamic>? ?? [];
                            final hasYT = platforms.any(
                              (p) =>
                                  Map<String, dynamic>.from(p as Map)['icon'] ==
                                  'youtube',
                            );

                            if (hasYT) {
                              final channelIdentity =
                                  _extractYoutubeChannelIdentity(list[i]);
                              if (channelIdentity.$1.isNotEmpty) {
                                unawaited(
                                  ChannelUsageService.markChannelOpened(
                                    channelIdentity.$1,
                                  ),
                                );
                              }

                              if (!mounted) return;
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder:
                                      (_) => ScholarProfileYoutubeScreen(
                                        scholar: list[i],
                                      ),
                                ),
                              );
                            }
                          },
                        ),
                  ),
        ),
      ],
    );
  }
}

class _FeedEntry {
  final YoutubeVideo? video;
  final List<YoutubeVideo>? shortsSlice;
  final int shortsChunkIndex;

  bool get isShorts => shortsSlice != null;

  const _FeedEntry.video(this.video)
    : shortsSlice = null,
      shortsChunkIndex = -1;

  const _FeedEntry.shorts(this.shortsSlice, this.shortsChunkIndex)
    : video = null;
}

// ─────────────────────────────────────────────────────────────────────────────
// Topic Filter Chips Bar (YouTube-style; NO "حديثة" chip)
// ─────────────────────────────────────────────────────────────────────────────
class _TopicFilterBar extends StatelessWidget {
  final List<String> topics;
  final String selectedTopic;
  final ChannelsTheme theme;
  final double w;
  final ValueChanged<String> onSelected;

  const _TopicFilterBar({
    required this.topics,
    required this.selectedTopic,
    required this.theme,
    required this.w,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: w * 0.035),
        physics: const BouncingScrollPhysics(),
        itemCount: topics.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final topic = topics[i];
          final selected = topic == selectedTopic;
          final bgColor =
              selected
                  ? (theme.isDark ? Colors.white : const Color(0xFF0F172A))
                  : theme.chipBg;

          return GestureDetector(
            onTap: () => onSelected(topic),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(10),
                border:
                    selected ? null : Border.all(color: theme.chipBorder),
              ),
              child: Center(
                child: Text(
                  topic,
                  style: selected ? theme.chipSelectedTextStyle : theme.chipTextStyle,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// YouTube-Style Video Card (16:9 + red progress bar + circular logo + menu)
// ─────────────────────────────────────────────────────────────────────────────
class _YTVideoCard extends StatelessWidget {
  final YoutubeVideo video;
  final String channelAvatarUrl;
  final ChannelsTheme theme;
  final double w;
  final VoidCallback onTap;
  final VoidCallback onMoreTap;
  final VoidCallback onChannelTap;
  final String Function(DateTime) timeAgo;

  const _YTVideoCard({
    super.key,
    required this.video,
    required this.channelAvatarUrl,
    required this.theme,
    required this.w,
    required this.onTap,
    required this.onMoreTap,
    required this.onChannelTap,
    required this.timeAgo,
  });

  @override
  Widget build(BuildContext context) {
    final progress = VideoHistoryService.getProgress(video.id);
    final showProgressBar = progress > 0.02 && progress < 0.98;
    final dividerColor =
        theme.isDark ? const Color(0xFF1F2630) : const Color(0xFFE5E7EB);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor:
            theme.isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.black.withValues(alpha: 0.03),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // True YouTube-style full-bleed edge-to-edge 16:9 thumbnail
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _VideoThumbnail(
                    url: video.thumbnail,
                    videoId: video.id,
                    theme: theme,
                  ),

                  if (video.duration.isNotEmpty)
                    Positioned(
                      bottom: showProgressBar ? 10 : 8,
                      right: 8,
                      child: _DurationBadge(
                        duration: video.duration,
                        theme: theme,
                      ),
                    ),

                  // Red YouTube-style watch progress bar
                  if (showProgressBar)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        minHeight: 3.5,
                        backgroundColor: Colors.white.withValues(alpha: 0.35),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFFFF0000),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Metadata row (12px horizontal / 10px vertical)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: onChannelTap,
                    child: _ChannelAvatar(
                      channelTitle: video.channelTitle,
                      avatarUrl: channelAvatarUrl,
                      theme: theme,
                      size: 36,
                    ),
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          video.title,
                          style: theme.videoTitleStyle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _buildSubtitle(),
                          style: theme.videoMetaStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),

                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: onMoreTap,
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: theme.captionColor,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),

            Divider(height: 1, thickness: 0.6, color: dividerColor),
          ],
        ),
      ),
    );
  }

  String _buildSubtitle() {
    final parts = <String>[];
    if (video.channelTitle.isNotEmpty) parts.add(video.channelTitle);

    if (video.viewCount != '0' && video.viewCount.isNotEmpty) {
      parts.add('${YoutubeService.formatViews(video.viewCount)} مشاهدة');
    }

    parts.add(timeAgo(video.publishedAt));
    return parts.join(' • ');
  }
}

class _VideoThumbnail extends StatelessWidget {
  final String url;
  final String videoId;
  final ChannelsTheme theme;

  const _VideoThumbnail({
    required this.url,
    required this.videoId,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = theme.isDark;
    return ImageCacheConfig.videoThumbnail(
      url:
          url.isNotEmpty
              ? url
              : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      fit: BoxFit.cover,
      placeholder: ColoredBox(
        color: isDark ? const Color(0xFF1E2530) : const Color(0xFFE2E8F0),
      ),
      errorWidget: ColoredBox(
        color: isDark ? const Color(0xFF1E2530) : const Color(0xFFE2E8F0),
        child: Center(
          child: Icon(
            Icons.play_circle_outline_rounded,
            size: 36,
            color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }
}

class _DurationBadge extends StatelessWidget {
  final String duration;
  final ChannelsTheme theme;

  const _DurationBadge({required this.duration, required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        duration,
        style: theme.durationBadgeStyle,
      ),
    );
  }
}

class _ChannelAvatar extends StatelessWidget {
  final String channelTitle;
  final String avatarUrl;
  final ChannelsTheme theme;
  final double size;

  const _ChannelAvatar({
    required this.channelTitle,
    required this.avatarUrl,
    required this.theme,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child:
            avatarUrl.isNotEmpty
                ? ImageCacheConfig.channelAvatar(
                  url: avatarUrl,
                  size: size,
                  errorWidget: _fallback(size),
                )
                : _fallback(size),
      ),
    );
  }

  Widget _fallback(double size) {
    return Container(
      width: size,
      height: size,
      color: theme.primaryLight,
      child: Center(
        child: Text(
          channelTitle.isNotEmpty ? channelTitle[0] : '؟',
          style: theme.cairoW700.copyWith(
            fontSize: 14,
            color: theme.primaryColor,
          ),
        ),
      ),
    );
  }
}

class _FeedFooter extends StatelessWidget {
  final bool isLoading;
  final bool hasMore;
  final ChannelsTheme theme;
  final double w;
  final VoidCallback onRefresh;

  const _FeedFooter({
    required this.isLoading,
    required this.hasMore,
    required this.theme,
    required this.w,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return _LoadMoreIndicator(theme: theme, w: w);
    }
    if (!hasMore) {
      return _EndOfFeed(theme: theme, w: w, onRefresh: onRefresh);
    }
    return const SizedBox(height: 24);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// YouTube-Style Shorts Section (2×2 grid of tall 9:16 cards)
// ─────────────────────────────────────────────────────────────────────────────
class _ShortsSection extends StatelessWidget {
  final List<YoutubeVideo> shorts;
  final ChannelsTheme theme;
  final double w;
  final Function(YoutubeVideo) onVideoTap;

  const _ShortsSection({
    super.key,
    required this.shorts,
    required this.theme,
    required this.w,
    required this.onVideoTap,
  });

  static const _gradientDecoration = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.transparent,
        Colors.transparent,
        Color(0xDD000000),
      ],
      stops: [0.0, 0.45, 1.0],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (shorts.isEmpty) return const SizedBox.shrink();

    final hPad = w * 0.035;
    const gap = 8.0;
    final items = shorts.take(4).toList();
    final dividerColor =
        theme.isDark ? const Color(0xFF2B2F36) : const Color(0xFFE5E7EB);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, thickness: 0.6, color: dividerColor),
        SizedBox(height: w * 0.035),

        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: _ShortsSectionHeader(theme: theme, w: w),
        ),

        SizedBox(height: w * 0.03),

        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _ShortCard(
                      video: items[0],
                      theme: theme,
                      gradient: _gradientDecoration,
                      onTap: () => onVideoTap(items[0]),
                    ),
                  ),
                  const SizedBox(width: gap),
                  Expanded(
                    child:
                        items.length > 1
                            ? _ShortCard(
                              video: items[1],
                              theme: theme,
                              gradient: _gradientDecoration,
                              onTap: () => onVideoTap(items[1]),
                            )
                            : const SizedBox.shrink(),
                  ),
                ],
              ),
              if (items.length > 2) ...[
                const SizedBox(height: gap),
                Row(
                  children: [
                    Expanded(
                      child: _ShortCard(
                        video: items[2],
                        theme: theme,
                        gradient: _gradientDecoration,
                        onTap: () => onVideoTap(items[2]),
                      ),
                    ),
                    const SizedBox(width: gap),
                    Expanded(
                      child:
                          items.length > 3
                              ? _ShortCard(
                                video: items[3],
                                theme: theme,
                                gradient: _gradientDecoration,
                                onTap: () => onVideoTap(items[3]),
                              )
                              : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        SizedBox(height: w * 0.035),
        Divider(height: 1, thickness: 0.6, color: dividerColor),
        SizedBox(height: w * 0.02),
      ],
    );
  }
}

class _ShortsSectionHeader extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;

  const _ShortsSectionHeader({required this.theme, required this.w});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: const Color(0xFFFF0000),
            borderRadius: BorderRadius.circular(7),
          ),
          child: const Icon(
            Icons.bolt_rounded,
            color: Colors.white,
            size: 18,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'Shorts',
          style: theme.shortsHeaderStyle,
        ),
      ],
    );
  }
}

class _ShortCard extends StatelessWidget {
  final YoutubeVideo video;
  final ChannelsTheme theme;
  final BoxDecoration gradient;
  final VoidCallback onTap;

  const _ShortCard({
    required this.video,
    required this.theme,
    required this.gradient,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 9 / 16,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImageCacheConfig.shortThumbnail(
                url: video.thumbnail,
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
              ),
              DecoratedBox(decoration: gradient),

              // Red Shorts badge at top-start
              const PositionedDirectional(
                top: 8,
                start: 8,
                child: _ShortsBadge(),
              ),

              Positioned(
                left: 8,
                right: 8,
                bottom: 10,
                child: _ShortCardInfo(video: video, theme: theme),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortsBadge extends StatelessWidget {
  const _ShortsBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFF0000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.bolt_rounded, color: Colors.white, size: 12),
          SizedBox(width: 2),
          Text(
            'Shorts',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortCardInfo extends StatelessWidget {
  final YoutubeVideo video;
  final ChannelsTheme theme;

  const _ShortCardInfo({required this.video, required this.theme});

  @override
  Widget build(BuildContext context) {
    final hasViews = video.viewCount.isNotEmpty && video.viewCount != '0';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          video.title,
          style: theme.shortTitleStyle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (hasViews) ...[
          const SizedBox(height: 2),
          Text(
            '${YoutubeService.formatViews(video.viewCount)} مشاهدة',
            style: theme.shortMetaStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final int count;
  final VoidCallback? onBack;

  const _Header({
    required this.theme,
    required this.w,
    required this.count,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(w * 0.04, w * 0.02, w * 0.04, w * 0.01),
      child: Row(
        children: [
          if (onBack != null) ...[
            GestureDetector(
              onTap: onBack,
              child: Container(
                padding: EdgeInsets.all(w * 0.025),
                decoration: BoxDecoration(
                  color: theme.headerIconBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.cardBorder),
                ),
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: (w * 0.045).clamp(16.0, 20.0),
                  color: theme.textColor,
                ),
              ),
            ),
            SizedBox(width: w * 0.03),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'القنوات العلمية',
                  style: theme.headerTitleStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '$count من العلماء والدعاة',
                  style: theme.headerSubtitleStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: w * 0.02),
          Container(
            padding: EdgeInsets.all(w * 0.025),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: theme.avatarRingGradient.take(2).toList(),
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              Icons.mosque_rounded,
              size: (w * 0.055).clamp(20.0, 26.0),
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final TextEditingController controller;
  final bool focused;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<bool> onFocusChanged;
  final VoidCallback onSubmit;

  const _SearchBar({
    required this.theme,
    required this.w,
    required this.controller,
    required this.focused,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.onFocusChanged,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(w * 0.04, w * 0.01, w * 0.04, 0),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: (w * 0.12).clamp(44.0, 54.0),
        decoration: BoxDecoration(
          color: focused ? theme.searchBgFocused : theme.searchBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: focused ? theme.searchBorderFocused : theme.searchBorder,
          ),
        ),
        child: Row(
          children: [
            SizedBox(width: w * 0.035),
            Icon(
              Icons.search_rounded,
              color: focused ? theme.primaryColor : theme.searchHint,
              size: (w * 0.05).clamp(18.0, 22.0),
            ),
            SizedBox(width: w * 0.02),
            Expanded(
              child: Focus(
                onFocusChange: onFocusChanged,
                child: TextField(
                  controller: controller,
                  onChanged: onChanged,
                  onSubmitted: (_) => onSubmit(),
                  style: GoogleFonts.cairo(
                    fontSize: (w * 0.035).clamp(13.0, 16.0),
                    color: theme.textColor,
                  ),
                  decoration: InputDecoration(
                    hintText: 'ابحث عن شيخ أو فيديو...',
                    hintStyle: GoogleFonts.cairo(
                      fontSize: (w * 0.033).clamp(12.0, 15.0),
                      color: theme.searchHint,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                  textDirection: TextDirection.rtl,
                ),
              ),
            ),
            if (query.isNotEmpty)
              GestureDetector(
                onTap: onClear,
                child: Padding(
                  padding: EdgeInsets.all(w * 0.02),
                  child: Icon(
                    Icons.close_rounded,
                    color: theme.captionColor,
                    size: (w * 0.04).clamp(14.0, 18.0),
                  ),
                ),
              ),
            SizedBox(width: w * 0.02),
          ],
        ),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final TabController controller;

  const _TabBar({
    required this.theme,
    required this.w,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final tabs = [
      (Icons.play_circle_fill_rounded, 'يوتيوب', const Color(0xFFFF0000)),
      (Icons.music_note_rounded, 'تيك توك', const Color(0xFFEE1D52)),
      (Icons.people_alt_rounded, 'المشايخ', theme.primaryColor),
    ];

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: w * 0.04),
      child: Container(
        height: (w * 0.115).clamp(42.0, 50.0),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: theme.chipBg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: TabBar(
          controller: controller,
          indicator: BoxDecoration(
            color: theme.cardBg,
            borderRadius: BorderRadius.circular(11),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 6,
              ),
            ],
          ),
          indicatorSize: TabBarIndicatorSize.tab,
          dividerColor: Colors.transparent,
          labelPadding: EdgeInsets.zero,
          tabs:
              tabs.asMap().entries.map((e) {
                final sel = controller.index == e.key;
                final tab = e.value;
                return Tab(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: w * 0.01),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          tab.$1,
                          size: (w * 0.04).clamp(14.0, 18.0),
                          color: sel ? tab.$3 : theme.inactiveTabText,
                        ),
                        SizedBox(width: w * 0.01),
                        Flexible(
                          child: Text(
                            tab.$2,
                            style: GoogleFonts.cairo(
                              fontSize: (w * 0.028).clamp(10.0, 14.0),
                              fontWeight:
                                  sel ? FontWeight.w700 : FontWeight.w500,
                              color:
                                  sel ? theme.textColor : theme.inactiveTabText,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
        ),
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  final ChannelsTheme theme;

  const _LoadingView({required this.theme});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: CircularProgressIndicator(
        color: theme.primaryColor,
        strokeWidth: 3,
      ),
    );
  }
}

class _VideoShimmer extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;

  const _VideoShimmer({required this.theme, required this.w});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 3,
      itemBuilder:
          (_, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(color: theme.chipBg),
              ),
              Padding(
                padding: EdgeInsets.all(w * 0.03),
                child: Row(
                  children: [
                    Container(
                      width: (w * 0.095).clamp(36.0, 42.0),
                      height: (w * 0.095).clamp(36.0, 42.0),
                      decoration: BoxDecoration(
                        color: theme.chipBg,
                        shape: BoxShape.circle,
                      ),
                    ),
                    SizedBox(width: w * 0.025),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(height: 14, color: theme.chipBg),
                          SizedBox(height: w * 0.015),
                          FractionallySizedBox(
                            widthFactor: 0.6,
                            alignment: AlignmentDirectional.centerStart,
                            child: Container(height: 12, color: theme.chipBg),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: w * 0.02),
            ],
          ),
    );
  }
}

class _EmptyView extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final String title;

  const _EmptyView({
    required this.theme,
    required this.w,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: w * 0.1),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: (w * 0.12).clamp(40.0, 55.0),
              color: theme.captionColor.withValues(alpha: 0.35),
            ),
            SizedBox(height: w * 0.03),
            Text(
              title,
              style: GoogleFonts.cairo(
                fontSize: (w * 0.04).clamp(14.0, 18.0),
                color: theme.subtitleColor,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadMoreIndicator extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;

  const _LoadMoreIndicator({required this.theme, required this.w});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.all(w * 0.05),
      child: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: theme.primaryColor,
          ),
        ),
      ),
    );
  }
}

class _EndOfFeed extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final VoidCallback onRefresh;

  const _EndOfFeed({
    required this.theme,
    required this.w,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.all(w * 0.04),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: (w * 0.07).clamp(24.0, 32.0),
            color: theme.captionColor.withValues(alpha: 0.4),
          ),
          SizedBox(height: w * 0.01),
          Text(
            'تم عرض جميع الفيديوهات',
            style: GoogleFonts.cairo(
              fontSize: (w * 0.03).clamp(11.0, 13.0),
              color: theme.captionColor,
            ),
            textAlign: TextAlign.center,
          ),
          TextButton(
            onPressed: onRefresh,
            child: Text(
              'تحديث',
              style: GoogleFonts.cairo(
                color: theme.primaryColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TiktokCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final ChannelsTheme theme;
  final double w;
  final VoidCallback onTap;

  const _TiktokCard({
    required this.data,
    required this.theme,
    required this.w,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final name = data['scholarName']?.toString() ?? '';
    final handle = data['handle']?.toString() ?? '';
    final subs = data['subscribers']?.toString() ?? '';
    final img =
        data['channel_image']?.toString() ??
        data['scholarImage']?.toString() ??
        '';
    final avatarSize = (w * 0.13).clamp(44.0, 60.0);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(w * 0.035),
        decoration: BoxDecoration(
          color: theme.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.cardBorder),
          boxShadow: theme.cardShadow,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                gradient: SweepGradient(
                  colors: [
                    Color(0xFF69C9D0),
                    Color(0xFFEE1D52),
                    Color(0xFF69C9D0),
                  ],
                ),
                shape: BoxShape.circle,
              ),
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: theme.cardBg,
                  shape: BoxShape.circle,
                ),
                child: ClipOval(
                  child: SizedBox(
                    width: avatarSize,
                    height: avatarSize,
                    child:
                        img.isNotEmpty
                            ? ImageCacheConfig.channelAvatar(
                              url: img,
                              size: avatarSize,
                              errorWidget: _fb(name, theme, w),
                            )
                            : _fb(name, theme, w),
                  ),
                ),
              ),
            ),
            SizedBox(width: w * 0.025),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    style: GoogleFonts.cairo(
                      fontSize: (w * 0.035).clamp(13.0, 16.0),
                      fontWeight: FontWeight.w700,
                      color: theme.textColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (handle.isNotEmpty)
                    Text(
                      handle,
                      style: GoogleFonts.cairo(
                        fontSize: (w * 0.026).clamp(9.0, 12.0),
                        color: theme.captionColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (subs.isNotEmpty) ...[
                    SizedBox(height: w * 0.008),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: w * 0.015,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEE1D52).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$subs متابع',
                        style: GoogleFonts.cairo(
                          fontSize: (w * 0.024).clamp(8.0, 11.0),
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFFEE1D52),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: w * 0.015),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: w * 0.025,
                vertical: w * 0.018,
              ),
              decoration: BoxDecoration(
                color: theme.tiktokBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.music_note_rounded,
                    size: (w * 0.035).clamp(12.0, 16.0),
                    color: theme.tiktokText,
                  ),
                  SizedBox(width: w * 0.008),
                  Text(
                    'فتح',
                    style: GoogleFonts.cairo(
                      fontSize: (w * 0.026).clamp(9.0, 12.0),
                      fontWeight: FontWeight.w700,
                      color: theme.tiktokText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fb(String name, ChannelsTheme theme, double w) => Container(
    color: theme.chipBg,
    child: Center(
      child: Text(
        name.isNotEmpty ? name[0] : '؟',
        style: GoogleFonts.cairo(
          fontSize: (w * 0.055).clamp(18.0, 24.0),
          fontWeight: FontWeight.w700,
          color: theme.primaryColor,
        ),
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// YouTube-Style Scholar / Channel Card (logo + name + formatted subscribers)
// ─────────────────────────────────────────────────────────────────────────────
class _ScholarCard extends StatelessWidget {
  final Map<String, dynamic> scholar;
  final ChannelsTheme theme;
  final double w;
  final VoidCallback onTap;

  const _ScholarCard({
    required this.scholar,
    required this.theme,
    required this.w,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final name = scholar['name']?.toString() ?? '';
    final title = scholar['title']?.toString() ?? '';
    final category = scholar['category']?.toString() ?? '';
    final country = scholar['country']?.toString() ?? '';
    final flag = scholar['flag']?.toString() ?? '';
    final avatarUrl = ChannelMetadataRegistry.extractScholarAvatar(scholar);
    final subsLabel = ChannelMetadataRegistry.extractScholarSubscribers(scholar);
    final platforms =
        (scholar['platforms'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        [];

    final avatarSize = (w * 0.145).clamp(48.0, 64.0);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(w * 0.036),
        decoration: BoxDecoration(
          color: theme.cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.cardBorder),
          boxShadow: theme.cardShadow,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                gradient: SweepGradient(colors: [...theme.avatarRingGradient]),
                shape: BoxShape.circle,
              ),
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: theme.cardBg,
                  shape: BoxShape.circle,
                ),
                child: ClipOval(
                  child: SizedBox(
                    width: avatarSize,
                    height: avatarSize,
                    child:
                        avatarUrl.isNotEmpty
                            ? ImageCacheConfig.channelAvatar(
                              url: avatarUrl,
                              size: avatarSize,
                              errorWidget: _avatarFb(name, theme, w),
                            )
                            : _avatarFb(name, theme, w),
                  ),
                ),
              ),
            ),
            SizedBox(width: w * 0.03),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    style: theme.scholarNameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subsLabel.isNotEmpty || title.isNotEmpty)
                    Text(
                      subsLabel.isNotEmpty ? subsLabel : title,
                      style:
                          subsLabel.isNotEmpty
                              ? theme.scholarSubsStyle
                              : theme.scholarTitleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  SizedBox(height: w * 0.01),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      if (category.isNotEmpty)
                        _chip(
                          category,
                          theme.primaryLight,
                          theme.primaryColor,
                          w,
                        ),
                      if (flag.isNotEmpty && country.isNotEmpty)
                        _chip(
                          '$flag $country',
                          theme.chipBg,
                          theme.captionColor,
                          w,
                        ),
                      ...platforms.map((p) {
                        final icon = p['icon']?.toString() ?? '';
                        final isYT = icon == 'youtube';
                        final isTT = icon == 'tiktok';
                        final color =
                            isYT
                                ? const Color(0xFFFF0000)
                                : isTT
                                ? const Color(0xFFEE1D52)
                                : theme.primaryColor;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isYT
                                    ? Icons.play_circle_fill_rounded
                                    : isTT
                                    ? Icons.music_note_rounded
                                    : Icons.link_rounded,
                                size: 12,
                                color: color,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                p['name']?.toString() ?? '',
                                style: GoogleFonts.cairo(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: theme.textColor,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_back_ios_rounded,
              size: (w * 0.04).clamp(14.0, 18.0),
              color: theme.captionColor,
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String text, Color bg, Color textColor, double w) => Container(
    padding: EdgeInsets.symmetric(horizontal: w * 0.016, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: GoogleFonts.cairo(
        fontSize: (w * 0.024).clamp(9.5, 11.5),
        color: textColor,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _avatarFb(String name, ChannelsTheme theme, double w) => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: theme.avatarRingGradient.take(2).toList(),
      ),
    ),
    child: Center(
      child: Text(
        name.isNotEmpty ? name[0] : '؟',
        style: GoogleFonts.cairo(
          fontSize: (w * 0.055).clamp(18.0, 24.0),
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    ),
  );
}

class _ResumeWatchingSection extends StatelessWidget {
  final ChannelsTheme theme;
  final double w;
  final List<YoutubeVideo> videos;
  final Function(YoutubeVideo) onTap;

  const _ResumeWatchingSection({
    required this.theme,
    required this.w,
    required this.videos,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) return const SizedBox.shrink();

    final cardWidth = (w * 0.62).clamp(200.0, 280.0);
    final thumbHeight = (cardWidth * 0.56).clamp(100.0, 150.0);

    return Padding(
      padding: EdgeInsets.fromLTRB(w * 0.035, w * 0.015, w * 0.035, w * 0.03),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'أكمل المشاهدة',
            style: GoogleFonts.cairo(
              fontSize: (w * 0.04).clamp(14.0, 18.0),
              fontWeight: FontWeight.w800,
              color: theme.textColor,
            ),
          ),
          SizedBox(height: w * 0.02),
          SizedBox(
            height: thumbHeight + (w * 0.17).clamp(58.0, 76.0),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: videos.length,
              separatorBuilder: (_, _) => SizedBox(width: w * 0.025),
              itemBuilder: (_, i) {
                final video = videos[i];
                final progress = VideoHistoryService.getProgress(video.id);

                return GestureDetector(
                  onTap: () => onTap(video),
                  child: SizedBox(
                    width: cardWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            children: [
                              ImageCacheConfig.videoThumbnail(
                                url:
                                    video.thumbnail.isNotEmpty
                                        ? video.thumbnail
                                        : 'https://i.ytimg.com/vi/${video.id}/hqdefault.jpg',
                                width: double.infinity,
                                height: thumbHeight,
                                fit: BoxFit.cover,
                                errorWidget: Container(
                                  height: thumbHeight,
                                  color: theme.chipBg,
                                  child: Icon(
                                    Icons.play_circle_outline_rounded,
                                    color: theme.captionColor,
                                  ),
                                ),
                              ),
                              if (video.duration.isNotEmpty)
                                Positioned(
                                  bottom: 8,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      video.duration,
                                      style: GoogleFonts.cairo(
                                        fontSize: (w * 0.025).clamp(9.0, 11.0),
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                bottom: 0,
                                left: 0,
                                right: 0,
                                child: LinearProgressIndicator(
                                  value: progress.clamp(0.0, 1.0),
                                  minHeight: 3.5,
                                  backgroundColor: Colors.white24,
                                  valueColor: const AlwaysStoppedAnimation<Color>(
                                    Color(0xFFFF0000),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: w * 0.015),
                        Flexible(
                          child: Text(
                            video.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: (w * 0.032).clamp(11.0, 14.0),
                              fontWeight: FontWeight.w700,
                              color: theme.textColor,
                              height: 1.3,
                            ),
                          ),
                        ),
                        SizedBox(height: w * 0.005),
                        Text(
                          '${(progress * 100).round()}% • ${video.channelTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            fontSize: (w * 0.026).clamp(9.0, 12.0),
                            color: theme.captionColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
