// lib/screens/radio/video/services/youtube_player_session.dart

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../channels/services/channel_metadata_registry.dart';
import '../../../channels/services/channel_usage_service.dart';
import '../../../channels/services/channels_prefetch_service.dart';
import '../../../channels/services/feed_cache_service.dart';
import '../../../channels/services/user_interest_service.dart';
import '../../../channels/services/video_history_service.dart';
import '../../../channels/services/youtube_service.dart';
import '../../data/recitation_categories_data.dart';
import '../../services/audio_coordinator.dart';
import '../../widgets_recitations_screen/services/duration_cache_service.dart';
import 'direct_video_player_session.dart';
import 'playback_position_service.dart';
import 'video_size_service.dart';

enum YouTubePlayerViewMode { hidden, expanded, fullscreen, minimized }

enum YouTubeErrorKind { none, embedBlocked, notFound, invalidId, networkOrTimeout }

@immutable
class YouTubePlaybackTick {
  final double currentSeconds;
  final double durationSeconds;
  final double bufferedFraction;

  const YouTubePlaybackTick({
    this.currentSeconds = 0,
    this.durationSeconds = 0,
    this.bufferedFraction = 0,
  });

  double get bufferedSeconds =>
      (durationSeconds * bufferedFraction).clamp(0.0, durationSeconds);

  @override
  bool operator ==(Object other) =>
      other is YouTubePlaybackTick &&
      other.currentSeconds == currentSeconds &&
      other.durationSeconds == durationSeconds &&
      other.bufferedFraction == bufferedFraction;

  @override
  int get hashCode =>
      Object.hash(currentSeconds, durationSeconds, bufferedFraction);
}

/// جلسة مشغل يوتيوب موحدة ودائمة طوال حياة التطبيق.
/// تحتفظ بـ WebViewController و GlobalKey ثابتين لتجنب إعادة تحميل الفيديو
/// عند التكبير أو التصغير أو التحويل إلى النافذة المصغرة العائمة.
class YouTubePlayerSession extends ChangeNotifier {
  static final YouTubePlayerSession _instance =
      YouTubePlayerSession._internal();
  factory YouTubePlayerSession() => _instance;
  YouTubePlayerSession._internal();

  /// مفتاح ثابت دائماً للـ WebViewWidget داخل الشجرة الموحدة.
  final GlobalKey webViewKey = GlobalKey(debugLabel: 'global_youtube_webview');

  WebViewController? _controller;
  YouTubePlayerViewMode _viewMode = YouTubePlayerViewMode.hidden;

  List<RecitationSubItem> _playlist = const [];
  int _currentIndex = 0;

  String? _videoId;
  String _url = '';
  String _title = '';
  String _subtitle = '';
  String? _publishedAt;
  Color _primaryColor = const Color(0xFF123C33);
  bool _isChannelVideo = false;
  String _channelId = '';
  String _viewCount = '';
  String _channelAvatarUrl = '';
  String _channelSubscribers = '';
  String _videoDescription = '';

  static const String _qualityPrefKey = 'yt_selected_quality';
  static const String _captionsPrefKey = 'yt_captions_enabled';
  static const String _autoplayNextPrefKey = 'yt_autoplay_next_enabled';
  static const int autoplayCountdownStart = 5;
  static const Duration readyTimeoutDuration = Duration(seconds: 18);
  static const List<String> availableQualities = [
    'auto',
    'hd1080',
    'hd720',
    'large',
    'medium',
    'small',
  ];

  bool _isIframeApiLoaded = false;
  bool _isPageLoading = false;
  bool _isReady = false;
  bool _hasError = false;
  YouTubeErrorKind _errorKind = YouTubeErrorKind.none;
  int? _errorCode;
  bool _isSpeedMenuOpen = false;
  bool _isQualityMenuOpen = false;
  bool _isJsSwitchPending = false;
  bool _qualityLoaded = false;
  String _selectedQuality = 'auto';
  bool _captionsEnabled = false;
  bool _autoplayNext = true;
  YoutubeVideo? _suggestedNextVideo;
  bool _isEndedCountdownActive = false;
  int _endedCountdownSeconds = autoplayCountdownStart;
  Timer? _endedCountdownTimer;
  int _lastReportedWatchSecond = 0;
  bool _currentVideoCompletedReported = false;
  int _loadGeneration = 0;
  int _ytState = -1; // -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering, 5 cued
  double _currentSeconds = 0;
  double _durationSeconds = 0;
  double _bufferedFraction = 0.0;
  int _lastSavedSecond = -1;
  double _playbackRate = 1.0;
  bool _isMuted = false;

  /// Emits high-frequency 500ms playback progress ticks separately so the
  /// overlay shell, WebView wrapper, and playlist do NOT rebuild twice/sec.
  final ValueNotifier<YouTubePlaybackTick> tickNotifier =
      ValueNotifier<YouTubePlaybackTick>(const YouTubePlaybackTick());

  Timer? _readyTimeoutTimer;
  Timer? _resizeTimer120;
  Timer? _resizeTimer350;
  Timer? _resizeTimer650;
  int? _pendingTimeoutGeneration;
  String? _pendingTimeoutVideoId;
  bool _pendingTimeoutAllowHtmlFallback = false;

  // Test mode flags & counters
  bool _testMode = false;
  int _webViewFullLoadCountForTest = 0;
  int _loadVideoByIdCountForTest = 0;

  @visibleForTesting
  void Function({
    required String videoId,
    required String channelId,
    required String channelTitle,
    required String videoTitle,
    required String description,
    required int watchedSeconds,
    required int totalSeconds,
    required int positionSeconds,
    required bool completed,
  })? watchProgressReporterForTest;

  // Getters
  WebViewController? get controller => _controller;
  YouTubePlayerViewMode get viewMode => _viewMode;
  bool get isHidden => _viewMode == YouTubePlayerViewMode.hidden;
  bool get isExpanded => _viewMode == YouTubePlayerViewMode.expanded;
  bool get isFullscreen => _viewMode == YouTubePlayerViewMode.fullscreen;
  bool get isMinimized => _viewMode == YouTubePlayerViewMode.minimized;

  List<RecitationSubItem> get playlist => _playlist;
  int get currentIndex => _currentIndex;
  String? get videoId => _videoId;
  String get url => _url;
  String get title => _title;
  String get subtitle => _subtitle;
  String? get publishedAt => _publishedAt;
  Color get primaryColor => _primaryColor;
  bool get isChannelVideo => _isChannelVideo;
  String get channelId => _channelId;
  String get viewCount => _viewCount;
  String get channelAvatarUrl => _channelAvatarUrl;
  String get channelSubscribers => _channelSubscribers;
  bool get autoplayNext => _autoplayNext;
  YoutubeVideo? get suggestedNextVideo => _suggestedNextVideo;
  bool get isEndedCountdownActive => _isEndedCountdownActive;
  int get endedCountdownSeconds => _endedCountdownSeconds;

  bool get isPageLoading => _isPageLoading;
  bool get isReady => _isReady;
  bool get hasError => _hasError;
  YouTubeErrorKind get errorKind => _errorKind;
  int? get errorCode => _errorCode;
  bool get isSpeedMenuOpen => _isSpeedMenuOpen;
  bool get isQualityMenuOpen => _isQualityMenuOpen;
  String get selectedQuality => _selectedQuality;
  bool get captionsEnabled => _captionsEnabled;
  bool get isPlaying => _ytState == 1;
  bool get isBuffering => _isPageLoading || _ytState == 3;
  double get currentSeconds => _currentSeconds;
  double get durationSeconds => _durationSeconds;
  double get bufferedFraction => _bufferedFraction;
  double get bufferedSeconds =>
      (_durationSeconds * _bufferedFraction).clamp(0.0, _durationSeconds);
  double get playbackRate => _playbackRate;
  bool get isMuted => _isMuted;

  bool get hasPrevious => _playlist.length > 1 && _currentIndex > 0;
  bool get hasNext =>
      _playlist.length > 1 && _currentIndex < _playlist.length - 1;

  RecitationSubItem get currentItem {
    if (_playlist.isNotEmpty &&
        _currentIndex >= 0 &&
        _currentIndex < _playlist.length) {
      return _playlist[_currentIndex];
    }
    return RecitationSubItem(
      title: _title,
      subtitle: _subtitle,
      emoji: '🎥',
      audioUrl: '',
      videoUrl: _url,
      videoSource: VideoSource.youtube,
      mediaType: MediaType.video,
      publishedAt: _publishedAt,
    );
  }

  /// استخراج معرّف الفيديو من جميع صيغ روابط يوتيوب الشائعة.
  static String? extractYouTubeVideoId(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri != null) {
      final host = uri.host.toLowerCase();
      if (host.contains('youtu.be')) {
        if (uri.pathSegments.isNotEmpty) {
          final id = uri.pathSegments.first.trim();
          if (_isValidVideoId(id)) return id;
        }
      } else if (host.contains('youtube.com') ||
          host.contains('youtube-nocookie.com')) {
        final v = uri.queryParameters['v']?.trim();
        if (v != null && _isValidVideoId(v)) return v;

        final segments = uri.pathSegments;
        for (int i = 0; i < segments.length - 1; i++) {
          final seg = segments[i].toLowerCase();
          if (seg == 'shorts' ||
              seg == 'live' ||
              seg == 'embed' ||
              seg == 'v') {
            final id = segments[i + 1].trim();
            if (_isValidVideoId(id)) return id;
          }
        }
      }
    }

    final match = RegExp(
      r'(?:v=|youtu\.be/|youtube\.com/(?:shorts|live|embed|v)/)([A-Za-z0-9_-]{6,})',
      caseSensitive: false,
    ).firstMatch(trimmed);
    return match?.group(1);
  }

  static bool _isValidVideoId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{6,}$').hasMatch(id);

  // ══════════════════════════════════════════════
  // واجهة الاختبارات
  // ══════════════════════════════════════════════
  @visibleForTesting
  int get webViewFullLoadCountForTest => _webViewFullLoadCountForTest;

  @visibleForTesting
  int get loadVideoByIdCountForTest => _loadVideoByIdCountForTest;

  @visibleForTesting
  void configureForTest({bool testMode = true}) {
    _testMode = testMode;
  }

  @visibleForTesting
  void handleBridgePayloadForTest(Map<String, dynamic> payload) =>
      _applyBridgePayload(payload);

  @visibleForTesting
  void simulateReadyForTest({double duration = 120}) {
    _isIframeApiLoaded = true;
    _isReady = true;
    _isJsSwitchPending = false;
    _isPageLoading = false;
    _hasError = false;
    _ytState = 1;
    _durationSeconds = duration;
    _emitTick();
    _cancelReadyTimeout();
    notifyListeners();
  }

  void _emitTick() {
    final next = YouTubePlaybackTick(
      currentSeconds: _currentSeconds,
      durationSeconds: _durationSeconds,
      bufferedFraction: _bufferedFraction,
    );
    if (tickNotifier.value != next) {
      tickNotifier.value = next;
    }
  }

  static YouTubeErrorKind classifyErrorCode(int? code) {
    switch (code) {
      case 101:
      case 150:
        return YouTubeErrorKind.embedBlocked;
      case 100:
        return YouTubeErrorKind.notFound;
      case 2:
        return YouTubeErrorKind.invalidId;
      default:
        return YouTubeErrorKind.networkOrTimeout;
    }
  }

  void _pauseBackgroundServices() {
    if (_testMode) return;
    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    YoutubeService.pauseBackgroundSync();
  }

  void _resumeBackgroundServicesIfIdle() {
    if (_testMode) return;
    if (!AudioCoordinator().hasActivePlayer &&
        !DirectVideoPlayerSession().isActive) {
      DurationCacheService().resumeBackgroundProbes();
      RecitationCategoriesData.resumeBackgroundSync();
      ChannelsPrefetchService.resumeAfterMedia();
      VideoSizeService().resumeAfterMedia();
      YoutubeService.resumeBackgroundSync();
    }
  }

  void _saveCurrentPositionNow() {
    if (_testMode) return;
    final id = _videoId;
    if (id == null || id.isEmpty) return;
    final sec = _currentSeconds.floor();
    if (sec <= 3) return;
    if (_durationSeconds > 0 && _currentSeconds >= _durationSeconds * 0.95) {
      unawaited(PlaybackPositionService().clearPosition('yt_$id'));
      _lastSavedSecond = -1;
      return;
    }
    _lastSavedSecond = sec;
    unawaited(
      PlaybackPositionService().savePosition(
        'yt_$id',
        Duration(seconds: sec),
      ),
    );
  }

  /// Reports channel video watch progress & completion into
  /// [VideoHistoryService], [ChannelUsageService], and [UserInterestService].
  void _reportChannelWatchProgress({bool completed = false}) {
    if (!_isChannelVideo) return;
    final vid = _videoId;
    if (vid == null || vid.isEmpty) return;

    final positionSec = _currentSeconds.floor().clamp(0, 864000);
    final totalSec = _durationSeconds.floor().clamp(0, 864000);
    final ratio = totalSec > 0 ? positionSec / totalSec : 0.0;
    final isCompleted = completed || (totalSec > 0 && ratio >= 0.85);

    final delta =
        positionSec > _lastReportedWatchSecond
            ? positionSec - _lastReportedWatchSecond
            : 0;
    if (positionSec > _lastReportedWatchSecond) {
      _lastReportedWatchSecond = positionSec;
    }

    // Avoid duplicate empty reports when nothing progressed and not completed.
    if (delta <= 0 && !(isCompleted && !_currentVideoCompletedReported)) {
      return;
    }
    if (isCompleted) {
      _currentVideoCompletedReported = true;
    }

    final reporter = watchProgressReporterForTest;
    if (reporter != null) {
      reporter(
        videoId: vid,
        channelId: _channelId,
        channelTitle: _subtitle,
        videoTitle: _title,
        description: _videoDescription,
        watchedSeconds: delta,
        totalSeconds: totalSec,
        positionSeconds: positionSec,
        completed: isCompleted,
      );
    }

    if (_testMode) return;

    final channelKey = _channelId.isNotEmpty ? _channelId : _subtitle;
    if (totalSec > 0 && positionSec > 0) {
      unawaited(
        VideoHistoryService.saveProgressSnapshot(
          videoId: vid,
          positionSeconds: positionSec,
          durationSeconds: totalSec,
        ),
      );
    }
    if (isCompleted) {
      unawaited(VideoHistoryService.markAsWatched(vid));
      if (channelKey.isNotEmpty) {
        unawaited(
          ChannelUsageService.markVideoCompleted(
            channelId: channelKey,
            videoId: vid,
          ),
        );
      }
    }
    if (delta > 0 && channelKey.isNotEmpty) {
      unawaited(
        ChannelUsageService.addWatchTime(
          channelId: channelKey,
          watchedSeconds: delta,
        ),
      );
    }
    unawaited(
      UserInterestService.trackVideoWatch(
        videoId: vid,
        channelId: _channelId,
        channelTitle: _subtitle,
        videoTitle: _title,
        description: _videoDescription,
        watchedSeconds: delta,
        totalSeconds: totalSec,
        completed: isCompleted,
      ),
    );
  }

  Future<int> _loadStartSeconds(String videoId) async {
    if (_testMode) return 0;
    final saved = await PlaybackPositionService().getPositionAsync(
      'yt_$videoId',
    );
    return saved.inSeconds > 3 ? saved.inSeconds : 0;
  }

  @visibleForTesting
  void simulateErrorForTest({int code = 150}) {
    _cancelReadyTimeout();
    _isIframeApiLoaded = false;
    _isReady = false;
    _isJsSwitchPending = false;
    _isPageLoading = false;
    _hasError = true;
    _errorCode = code;
    _errorKind = classifyErrorCode(code);
    _ytState = -1;
    notifyListeners();
  }

  @visibleForTesting
  void triggerReadyTimeoutForTest() {
    final gen = _pendingTimeoutGeneration;
    final vid = _pendingTimeoutVideoId;
    if (gen == null || vid == null) return;
    _onReadyTimeoutFired(
      generation: gen,
      videoId: vid,
      allowHtmlFallback: _pendingTimeoutAllowHtmlFallback,
    );
  }

  @visibleForTesting
  void resetForTesting() {
    _cancelReadyTimeout();
    _cancelResizeTimers();
    _cancelEndedCountdown(notify: false);
    _loadGeneration++;
    _controller = null;
    _viewMode = YouTubePlayerViewMode.hidden;
    _playlist = const [];
    _currentIndex = 0;
    _videoId = null;
    _url = '';
    _title = '';
    _subtitle = '';
    _publishedAt = null;
    _isChannelVideo = false;
    _channelId = '';
    _viewCount = '';
    _channelAvatarUrl = '';
    _channelSubscribers = '';
    _videoDescription = '';
    _suggestedNextVideo = null;
    _autoplayNext = true;
    _lastReportedWatchSecond = 0;
    _currentVideoCompletedReported = false;
    watchProgressReporterForTest = null;
    _isIframeApiLoaded = false;
    _isPageLoading = false;
    _isReady = false;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _isJsSwitchPending = false;
    _qualityLoaded = false;
    _selectedQuality = 'auto';
    _captionsEnabled = false;
    _ytState = -1;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _lastSavedSecond = -1;
    _playbackRate = 1.0;
    _isMuted = false;
    _webViewFullLoadCountForTest = 0;
    _loadVideoByIdCountForTest = 0;
    _testMode = false;
    tickNotifier.value = const YouTubePlaybackTick();
    notifyListeners();
  }

  // ══════════════════════════════════════════════
  // الفتح وإدارة الأوضاع
  // ══════════════════════════════════════════════
  Future<void> open({
    required String url,
    required String title,
    required String subtitle,
    required Color primary,
    String? publishedAt,
    List<RecitationSubItem>? playlist,
    int initialIndex = 0,
    bool isChannelVideo = false,
    String channelId = '',
    String viewCount = '',
    String channelAvatarUrl = '',
    String channelSubscribers = '',
    String description = '',
  }) async {
    _cancelEndedCountdown(notify: false);
    _reportChannelWatchProgress();
    _saveCurrentPositionNow();
    if (!_testMode) {
      await _ensureQualityLoaded();
      _pauseBackgroundServices();
      DirectVideoPlayerSession().closeIfActive(
        clearPairedAudio: true,
        resumeProbes: false,
      );
      await AudioCoordinator().stopAll();
    }

    final filteredPlaylist =
        playlist?.where((v) => v.isYouTube && v.hasVideo).toList() ??
        const <RecitationSubItem>[];

    if (filteredPlaylist.isNotEmpty) {
      _playlist = filteredPlaylist;
      _currentIndex = initialIndex.clamp(0, _playlist.length - 1);
    } else {
      _playlist = [
        RecitationSubItem(
          title: title,
          subtitle: subtitle,
          emoji: '🎥',
          audioUrl: '',
          videoUrl: url,
          videoSource: VideoSource.youtube,
          mediaType: MediaType.video,
          publishedAt: publishedAt,
        ),
      ];
      _currentIndex = 0;
    }

    final activeItem = currentItem;
    final targetUrl =
        (activeItem.videoUrl != null && activeItem.videoUrl!.isNotEmpty)
            ? activeItem.videoUrl!
            : url;
    final newId = extractYouTubeVideoId(targetUrl);

    final registryMeta =
        isChannelVideo
            ? ChannelMetadataRegistry.lookup(
              channelId: channelId,
              channelTitle:
                  activeItem.subtitle.isNotEmpty
                      ? activeItem.subtitle
                      : subtitle,
            )
            : null;
    _primaryColor = primary;
    _url = targetUrl;
    _title = activeItem.title.isNotEmpty ? activeItem.title : title;
    _subtitle = activeItem.subtitle.isNotEmpty ? activeItem.subtitle : subtitle;
    _publishedAt = activeItem.publishedAt ?? publishedAt;
    _isChannelVideo = isChannelVideo;
    _channelId =
        channelId.isNotEmpty ? channelId : (registryMeta?.channelId ?? '');
    _viewCount = viewCount;
    _channelAvatarUrl =
        channelAvatarUrl.isNotEmpty
            ? channelAvatarUrl
            : (registryMeta?.avatarUrl ?? '');
    _channelSubscribers =
        channelSubscribers.isNotEmpty
            ? channelSubscribers
            : (registryMeta?.subscribersFormatted ?? '');
    _videoDescription = description;
    _suggestedNextVideo = null;
    _lastReportedWatchSecond = 0;
    _currentVideoCompletedReported = false;

    if (newId == null || newId.isEmpty) {
      _cancelReadyTimeout();
      _loadGeneration++;
      _videoId = null;
      _hasError = true;
      _errorKind = YouTubeErrorKind.invalidId;
      _errorCode = 2;
      _isPageLoading = false;
      _isReady = false;
      _isSpeedMenuOpen = false;
      _isQualityMenuOpen = false;
      _isJsSwitchPending = false;
      _viewMode = YouTubePlayerViewMode.expanded;
      notifyListeners();
      return;
    }

    // إذا كان نفس الفيديو مفتوحاً بالفعل بدون خطأ، وسّعه فقط دون إعادة تحميل
    if (_videoId == newId &&
        !_hasError &&
        _viewMode != YouTubePlayerViewMode.hidden) {
      if (_viewMode == YouTubePlayerViewMode.fullscreen) {
        _restorePortraitMode();
      }
      _isSpeedMenuOpen = false;
      _isQualityMenuOpen = false;
      _viewMode = YouTubePlayerViewMode.expanded;
      _scheduleWebViewResize();
      notifyListeners();
      return;
    }

    if (_viewMode == YouTubePlayerViewMode.fullscreen) {
      _restorePortraitMode();
    }

    _videoId = newId;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _lastSavedSecond = -1;
    _emitTick();
    _viewMode = YouTubePlayerViewMode.expanded;
    _enableWakelock();

    final startSeconds = await _loadStartSeconds(newId);
    if (_videoId != newId || _viewMode == YouTubePlayerViewMode.hidden) return;

    // إذا كان YT.Player محمّلاً وجاهزاً: بدّل الفيديو فوراً بـ ytLoadVideo مع مهلة أمان وfallback تلقائي
    if (_isIframeApiLoaded && (_controller != null || _testMode)) {
      _switchVideoViaJs(newId, startSeconds: startSeconds);
      return;
    }

    await _loadPlayerHtml(newId, startSeconds: startSeconds);
  }

  void setSpeedMenuOpen(bool open) {
    if (_isSpeedMenuOpen == open && (!open || !_isQualityMenuOpen)) return;
    _isSpeedMenuOpen = open;
    if (open) _isQualityMenuOpen = false;
    notifyListeners();
  }

  void closeSpeedMenu() => setSpeedMenuOpen(false);

  void setQualityMenuOpen(bool open) {
    if (_isQualityMenuOpen == open && (!open || !_isSpeedMenuOpen)) return;
    _isQualityMenuOpen = open;
    if (open) _isSpeedMenuOpen = false;
    notifyListeners();
  }

  void closeQualityMenu() => setQualityMenuOpen(false);

  Future<void> _ensureQualityLoaded() async {
    if (_qualityLoaded) return;
    _qualityLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_qualityPrefKey);
      if (saved != null && availableQualities.contains(saved)) {
        _selectedQuality = saved;
      }
      _captionsEnabled = prefs.getBool(_captionsPrefKey) ?? false;
      _autoplayNext = prefs.getBool(_autoplayNextPrefKey) ?? true;
    } catch (_) {}
  }

  Future<void> setAutoplayNext(bool enabled) async {
    if (_autoplayNext == enabled) return;
    _autoplayNext = enabled;
    if (!enabled) {
      _cancelEndedCountdown(notify: false);
    }
    notifyListeners();
    if (!_testMode) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_autoplayNextPrefKey, enabled);
      } catch (_) {}
    }
  }

  Future<void> toggleAutoplayNext() => setAutoplayNext(!_autoplayNext);

  void setSuggestedNextVideo(YoutubeVideo? video) {
    _suggestedNextVideo = video;
  }

  void cancelAutoplayCountdown() {
    if (!_isEndedCountdownActive) return;
    _cancelEndedCountdown(notify: true);
  }

  void _cancelEndedCountdown({bool notify = true}) {
    _endedCountdownTimer?.cancel();
    _endedCountdownTimer = null;
    final wasActive = _isEndedCountdownActive;
    _isEndedCountdownActive = false;
    _endedCountdownSeconds = autoplayCountdownStart;
    if (notify && wasActive) {
      notifyListeners();
    }
  }

  void _startEndedCountdown() {
    if (_suggestedNextVideo == null || !_autoplayNext) return;
    _endedCountdownTimer?.cancel();
    _isEndedCountdownActive = true;
    _endedCountdownSeconds = autoplayCountdownStart;
    notifyListeners();

    if (_testMode) return;
    _endedCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_isEndedCountdownActive ||
          _viewMode == YouTubePlayerViewMode.hidden ||
          !_autoplayNext ||
          _suggestedNextVideo == null) {
        timer.cancel();
        _cancelEndedCountdown(notify: true);
        return;
      }
      if (_endedCountdownSeconds <= 1) {
        timer.cancel();
        playSuggestedNextNow();
        return;
      }
      _endedCountdownSeconds--;
      notifyListeners();
    });
  }

  void playSuggestedNextNow() {
    final next = _suggestedNextVideo;
    _cancelEndedCountdown(notify: false);
    if (next == null) {
      notifyListeners();
      return;
    }
    final meta = ChannelMetadataRegistry.lookup(
      channelId: next.channelId,
      channelTitle: next.channelTitle,
    );
    unawaited(
      open(
        url:
            next.url.isNotEmpty
                ? next.url
                : 'https://www.youtube.com/watch?v=${next.id}',
        title: next.title,
        subtitle: next.channelTitle,
        primary: _primaryColor,
        publishedAt: next.publishedAt.toIso8601String(),
        isChannelVideo: true,
        channelId: next.channelId,
        viewCount: next.viewCount,
        channelAvatarUrl: meta?.avatarUrl ?? '',
        channelSubscribers: meta?.subscribersFormatted ?? '',
        description: next.description,
      ),
    );
  }

  @visibleForTesting
  void tickEndedCountdownForTest() {
    if (!_isEndedCountdownActive) return;
    if (_endedCountdownSeconds <= 1) {
      playSuggestedNextNow();
      return;
    }
    _endedCountdownSeconds--;
    notifyListeners();
  }

  Future<void> setCaptionsEnabled(bool enabled) async {
    if (_captionsEnabled == enabled) return;
    _captionsEnabled = enabled;
    notifyListeners();
    _runJs(
      'window.ytSetCaptions && window.ytSetCaptions(${enabled ? 'true' : 'false'});',
    );
    if (!_testMode) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_captionsPrefKey, enabled);
      } catch (_) {}
    }
  }

  Future<void> toggleCaptions() => setCaptionsEnabled(!_captionsEnabled);

  Future<void> setQuality(String quality) async {
    if (!availableQualities.contains(quality)) return;
    _selectedQuality = quality;
    _isQualityMenuOpen = false;
    notifyListeners();
    _runJs('window.ytSetQuality && window.ytSetQuality(${jsonEncode(quality)});');
    if (!_testMode) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_qualityPrefKey, quality);
      } catch (_) {}
    }
  }

  void enterFullscreen() {
    if (_viewMode == YouTubePlayerViewMode.hidden ||
        _viewMode == YouTubePlayerViewMode.fullscreen) {
      return;
    }
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _viewMode = YouTubePlayerViewMode.fullscreen;
    if (!_testMode) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    }
    _scheduleWebViewResize();
    notifyListeners();
  }

  void exitFullscreen() {
    if (_viewMode != YouTubePlayerViewMode.fullscreen) return;
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _viewMode = YouTubePlayerViewMode.expanded;
    _restorePortraitMode();
    _scheduleWebViewResize();
    notifyListeners();
  }

  void toggleFullscreen() {
    if (_viewMode == YouTubePlayerViewMode.fullscreen) {
      exitFullscreen();
    } else if (_viewMode != YouTubePlayerViewMode.hidden) {
      enterFullscreen();
    }
  }

  void minimize() {
    if (_viewMode == YouTubePlayerViewMode.hidden ||
        _viewMode == YouTubePlayerViewMode.minimized) {
      return;
    }
    if (_viewMode == YouTubePlayerViewMode.fullscreen) {
      _restorePortraitMode();
    }
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _viewMode = YouTubePlayerViewMode.minimized;
    _scheduleWebViewResize();
    notifyListeners();
  }

  void expand() {
    if (_viewMode == YouTubePlayerViewMode.hidden) return;
    if (_viewMode == YouTubePlayerViewMode.fullscreen) {
      _restorePortraitMode();
    }
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _viewMode = YouTubePlayerViewMode.expanded;
    _scheduleWebViewResize();
    notifyListeners();
  }

  Future<void> close() async {
    if (_viewMode == YouTubePlayerViewMode.hidden && _videoId == null) return;
    _cancelEndedCountdown(notify: false);
    _reportChannelWatchProgress();
    _saveCurrentPositionNow();
    _cancelReadyTimeout();
    _cancelResizeTimers();
    _loadGeneration++;

    _runJs('window.ytPause && window.ytPause();');
    if (!_testMode && _controller != null) {
      try {
        await _controller!.loadHtmlString(
          '<html><body style="background:#000000"></body></html>',
        );
      } catch (_) {}
    }

    _isIframeApiLoaded = false;
    _isPageLoading = false;
    _isReady = false;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _isJsSwitchPending = false;
    _isChannelVideo = false;
    _channelId = '';
    _viewCount = '';
    _channelAvatarUrl = '';
    _channelSubscribers = '';
    _videoDescription = '';
    _suggestedNextVideo = null;
    _lastReportedWatchSecond = 0;
    _currentVideoCompletedReported = false;
    _ytState = -1;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _lastSavedSecond = -1;
    _videoId = null;
    _url = '';
    _viewMode = YouTubePlayerViewMode.hidden;
    _emitTick();

    _restorePortraitMode();
    _disableWakelock();
    _resumeBackgroundServicesIfIdle();
    notifyListeners();
  }

  /// معالجة زر الرجوع في أندرويد:
  /// قائمة السرعة/الجودة مفتوحة -> إغلاقها (true)
  /// fullscreen -> expanded (true)
  /// expanded -> minimized (true)
  /// minimized / hidden -> false (يتنقل التطبيق بشكل طبيعي)
  bool handleBackNavigation() {
    if (_isSpeedMenuOpen) {
      closeSpeedMenu();
      return true;
    }
    if (_isQualityMenuOpen) {
      closeQualityMenu();
      return true;
    }
    switch (_viewMode) {
      case YouTubePlayerViewMode.fullscreen:
        exitFullscreen();
        return true;
      case YouTubePlayerViewMode.expanded:
        minimize();
        return true;
      case YouTubePlayerViewMode.minimized:
      case YouTubePlayerViewMode.hidden:
        return false;
    }
  }

  // ══════════════════════════════════════════════
  // التحكم بالتشغيل
  // ══════════════════════════════════════════════
  void togglePlayPause() {
    HapticFeedback.lightImpact();
    if (_hasError) {
      retryCurrent();
      return;
    }
    if (isPlaying) {
      _reportChannelWatchProgress();
      _saveCurrentPositionNow();
      _runJs('window.ytPause && window.ytPause();');
      _ytState = 2;
      _disableWakelock();
    } else {
      _cancelEndedCountdown(notify: false);
      _pauseBackgroundServices();
      _runJs('window.ytPlay && window.ytPlay();');
      _ytState = 1;
      _enableWakelock();
    }
    notifyListeners();
  }

  void seekRelative(int deltaSeconds) {
    if (_durationSeconds <= 0 && deltaSeconds < 0 && _currentSeconds <= 0) {
      return;
    }
    HapticFeedback.selectionClick();
    final maxVal =
        _durationSeconds > 0
            ? _durationSeconds
            : _currentSeconds + deltaSeconds;
    final target = (_currentSeconds + deltaSeconds).clamp(0.0, maxVal);
    _runJs('window.ytSeekTo && window.ytSeekTo($target);');
    _currentSeconds = target;
    _emitTick();
    _saveCurrentPositionNow();
  }

  void seekTo(double seconds) {
    final maxVal = _durationSeconds > 0 ? _durationSeconds : seconds;
    final target = seconds.clamp(0.0, maxVal);
    _runJs('window.ytSeekTo && window.ytSeekTo($target);');
    _currentSeconds = target;
    _emitTick();
    _saveCurrentPositionNow();
  }

  void toggleMute() {
    HapticFeedback.selectionClick();
    final nextMuted = !_isMuted;
    _runJs('window.ytSetMuted && window.ytSetMuted($nextMuted);');
    _isMuted = nextMuted;
    notifyListeners();
  }

  void setPlaybackRate(double rate) {
    _runJs('window.ytSetRate && window.ytSetRate($rate);');
    _playbackRate = rate;
    notifyListeners();
  }

  void playAtIndex(int index) {
    if (index < 0 || index >= _playlist.length) return;
    HapticFeedback.lightImpact();
    _cancelEndedCountdown(notify: false);
    _reportChannelWatchProgress();
    _saveCurrentPositionNow();

    final bool hadError = _hasError;
    final nextItem = _playlist[index];
    final nextUrl = nextItem.videoUrl ?? '';
    final nextId = extractYouTubeVideoId(nextUrl);

    _currentIndex = index;
    _url = nextUrl;
    _title = nextItem.title;
    _subtitle = nextItem.subtitle;
    _publishedAt = nextItem.publishedAt;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _lastSavedSecond = -1;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _emitTick();

    if (nextId == null || nextId.isEmpty) {
      _videoId = null;
      _hasError = true;
      _errorKind = YouTubeErrorKind.invalidId;
      _errorCode = 2;
      notifyListeners();
      return;
    }

    _videoId = nextId;
    if ((!_testMode && _controller == null) || hadError || !_isIframeApiLoaded) {
      unawaited(_loadPlayerHtml(nextId));
    } else {
      _switchVideoViaJs(nextId);
    }
  }

  void _switchVideoViaJs(String videoId, {int startSeconds = 0}) {
    final gen = ++_loadGeneration;
    _isReady = false;
    _isJsSwitchPending = true;
    _isPageLoading = false;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _bufferedFraction = 0.0;
    _ytState = 3;
    _loadVideoByIdCountForTest++;
    _emitTick();
    notifyListeners();

    final startArg = startSeconds > 3 ? startSeconds : 0;
    _runJs(
      'window.ytLoadVideo && window.ytLoadVideo(${jsonEncode(videoId)}, $startArg);',
    );
    _startReadyTimeout(
      generation: gen,
      videoId: videoId,
      allowHtmlFallback: true,
    );
  }

  void _cancelReadyTimeout() {
    _readyTimeoutTimer?.cancel();
    _readyTimeoutTimer = null;
    _pendingTimeoutGeneration = null;
    _pendingTimeoutVideoId = null;
    _pendingTimeoutAllowHtmlFallback = false;
  }

  void _startReadyTimeout({
    required int generation,
    required String videoId,
    required bool allowHtmlFallback,
  }) {
    _cancelReadyTimeout();
    _pendingTimeoutGeneration = generation;
    _pendingTimeoutVideoId = videoId;
    _pendingTimeoutAllowHtmlFallback = allowHtmlFallback;
    if (_testMode) return;

    _readyTimeoutTimer = Timer(readyTimeoutDuration, () {
      _onReadyTimeoutFired(
        generation: generation,
        videoId: videoId,
        allowHtmlFallback: allowHtmlFallback,
      );
    });
  }

  void _onReadyTimeoutFired({
    required int generation,
    required String videoId,
    required bool allowHtmlFallback,
  }) {
    _pendingTimeoutGeneration = null;
    _pendingTimeoutVideoId = null;
    _pendingTimeoutAllowHtmlFallback = false;
    if (generation != _loadGeneration ||
        _isReady ||
        _hasError ||
        _viewMode == YouTubePlayerViewMode.hidden) {
      return;
    }
    if (allowHtmlFallback) {
      _isJsSwitchPending = false;
      unawaited(_loadPlayerHtml(videoId));
      return;
    }
    _disableWakelock();
    _hasError = true;
    _errorKind = YouTubeErrorKind.networkOrTimeout;
    _errorCode = -1;
    _isPageLoading = false;
    _isJsSwitchPending = false;
    _ytState = -1;
    notifyListeners();
  }

  void retryCurrent() {
    final id = extractYouTubeVideoId(currentItem.videoUrl ?? _url);
    if (id == null || id.isEmpty) return;
    _videoId = id;
    unawaited(_loadPlayerHtml(id, startSeconds: _currentSeconds.floor()));
  }

  void handleAppLifecycleState(AppLifecycleState state) {
    final inBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (!_testMode) {
      YoutubeService.setAppInBackground(inBackground);
      if (inBackground) {
        unawaited(FeedCacheService.flushPendingSave());
      }
    }
    if (_viewMode == YouTubePlayerViewMode.hidden) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _reportChannelWatchProgress();
      _saveCurrentPositionNow();
      _runJs('window.ytPause && window.ytPause();');
      _disableWakelock();
    } else if (state == AppLifecycleState.resumed) {
      if (isPlaying && !_hasError && _videoId != null) {
        _enableWakelock();
      }
    }
  }

  // ══════════════════════════════════════════════
  // تهيئة WebView الداخلي (مرة واحدة)
  // ══════════════════════════════════════════════
  WebViewController _ensureController() {
    if (_controller != null) return _controller!;

    final ctrl =
        WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.black)
          ..addJavaScriptChannel(
            'PlayerBridge',
            onMessageReceived: _handleBridgeMessage,
          )
          ..setNavigationDelegate(
            NavigationDelegate(
              onPageStarted: (_) {
                _isPageLoading = true;
                _hasError = false;
                notifyListeners();
              },
              onPageFinished: (_) {
                _isPageLoading = false;
                notifyListeners();
              },
              onWebResourceError: (error) {
                if (error.isForMainFrame == false) return;
                _readyTimeoutTimer?.cancel();
                _isIframeApiLoaded = false;
                _isReady = false;
                _hasError = true;
                _errorKind = YouTubeErrorKind.networkOrTimeout;
                _errorCode = error.errorCode;
                _isPageLoading = false;
                _disableWakelock();
                notifyListeners();
              },
            ),
          );

    final platformController = ctrl.platform;
    if (platformController is AndroidWebViewController) {
      unawaited(platformController.setMediaPlaybackRequiresUserGesture(false));
    }

    _controller = ctrl;
    return ctrl;
  }

  Future<void> _loadPlayerHtml(String videoId, {int startSeconds = 0}) async {
    final gen = ++_loadGeneration;
    _isPageLoading = true;
    _isReady = false;
    _isIframeApiLoaded = false;
    _isJsSwitchPending = false;
    _hasError = false;
    _errorKind = YouTubeErrorKind.none;
    _errorCode = null;
    _ytState = 3;
    _currentSeconds = startSeconds > 3 ? startSeconds.toDouble() : 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _webViewFullLoadCountForTest++;
    _emitTick();
    notifyListeners();

    if (_testMode) {
      _startReadyTimeout(
        generation: gen,
        videoId: videoId,
        allowHtmlFallback: false,
      );
      return;
    }

    final ctrl = _ensureController();
    final html = _buildPlayerHtml(videoId, startSeconds: startSeconds);

    unawaited(
      ctrl.loadHtmlString(html, baseUrl: 'https://www.youtube-nocookie.com'),
    );

    _startReadyTimeout(
      generation: gen,
      videoId: videoId,
      allowHtmlFallback: false,
    );
  }

  @visibleForTesting
  String buildPlayerHtmlForTest(String videoId, {int startSeconds = 0}) =>
      _buildPlayerHtml(videoId, startSeconds: startSeconds);

  String _buildPlayerHtml(String videoId, {int startSeconds = 0}) {
    final safeId = jsonEncode(videoId);
    final safeQuality = jsonEncode(_selectedQuality);
    final safeCaptions = _captionsEnabled ? 'true' : 'false';
    final safeStart = startSeconds > 3 ? startSeconds : 0;
    return '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100vw; height: 100vh; margin: 0; padding: 0; background: #000000; overflow: hidden; }
    #player, iframe { position: fixed; inset: 0; width: 100vw !important; height: 100vh !important; border: 0; display: block; pointer-events: none; }
  </style>
</head>
<body>
  <div id="player"></div>
  <script>
    var player = null;
    var tickTimer = null;
    var ccTimer1 = null;
    var ccTimer2 = null;
    var initialVideoId = $safeId;
    var preferredQuality = $safeQuality;
    var captionsEnabled = $safeCaptions;

    function applyCaptionsState() {
      try {
        if (!player) return;
        if (!captionsEnabled) {
          if (player.unloadModule) {
            player.unloadModule('captions');
            player.unloadModule('cc');
          }
          if (player.setOption) {
            player.setOption('captions', 'track', {});
            player.setOption('cc', 'track', {});
          }
        } else {
          if (player.loadModule) {
            player.loadModule('captions');
          }
        }
      } catch (e) {}
    }

    function scheduleCaptionGuard() {
      if (ccTimer1) clearTimeout(ccTimer1);
      if (ccTimer2) clearTimeout(ccTimer2);
      applyCaptionsState();
      if (!captionsEnabled) {
        ccTimer1 = setTimeout(applyCaptionsState, 400);
        ccTimer2 = setTimeout(applyCaptionsState, 1200);
      }
    }

    window.ytSetCaptions = function(on) {
      captionsEnabled = !!on;
      scheduleCaptionGuard();
    };

    function sendBridge(payload) {
      try {
        if (window.PlayerBridge && window.PlayerBridge.postMessage) {
          window.PlayerBridge.postMessage(JSON.stringify(payload));
        }
      } catch (e) {}
    }

    function sendStateSnapshot(type) {
      if (!player || !player.getPlayerState) return;
      try {
        sendBridge({
          type: type || 'tick',
          state: player.getPlayerState(),
          currentTime: Number(player.getCurrentTime ? player.getCurrentTime() : 0) || 0,
          duration: Number(player.getDuration ? player.getDuration() : 0) || 0,
          loadedFraction: Number(player.getVideoLoadedFraction ? player.getVideoLoadedFraction() : 0) || 0,
          playbackRate: Number(player.getPlaybackRate ? player.getPlaybackRate() : 1) || 1,
          muted: Boolean(player.isMuted ? player.isMuted() : false)
        });
      } catch (e) {}
    }

    var lastW = 0, lastH = 0;

    window.ytResize = function(force) {
      try {
        var w = window.innerWidth || 0;
        var h = window.innerHeight || 0;
        if (!w || !h) return;
        if (!force && w === lastW && h === lastH) return;
        lastW = w;
        lastH = h;
        if (player && player.setSize) {
          player.setSize(w, h);
        }
      } catch (e) {}
    };

    window.addEventListener('resize', function() {
      window.ytResize(false);
    });
    if (typeof ResizeObserver !== 'undefined') {
      try {
        var ro = new ResizeObserver(function() {
          window.ytResize(false);
        });
        ro.observe(document.documentElement);
      } catch (e) {}
    }

    window.ytSetQuality = function(q) {
      preferredQuality = q || 'auto';
      try {
        if (!player) return;
        if (!q || q === 'auto') {
          if (player.setPlaybackQualityRange) player.setPlaybackQualityRange('small', 'highres');
          if (player.setPlaybackQuality) player.setPlaybackQuality('default');
          return;
        }
        if (player.setPlaybackQualityRange) player.setPlaybackQualityRange(q, q);
        if (player.setPlaybackQuality) player.setPlaybackQuality(q);
      } catch (e) {}
    };

    var tag = document.createElement('script');
    tag.src = 'https://www.youtube.com/iframe_api';
    tag.onerror = function() {
      sendBridge({ type: 'error', errorCode: -1 });
    };
    document.head.appendChild(tag);

    window.onYouTubeIframeAPIReady = function() {
      try {
        player = new YT.Player('player', {
          width: '100%',
          height: '100%',
          host: 'https://www.youtube-nocookie.com',
          videoId: initialVideoId,
          playerVars: {
            autoplay: 1,
            controls: 0,
            playsinline: 1,
            rel: 0,
            modestbranding: 1,
            fs: 0,
            iv_load_policy: 3,
            cc_load_policy: ${_captionsEnabled ? 1 : 0},
            enablejsapi: 1,
            start: $safeStart,
            origin: 'https://www.youtube-nocookie.com'
          },
          events: {
            onReady: function(e) {
              var ifr = e.target && e.target.getIframe ? e.target.getIframe() : null;
              if (ifr) {
                ifr.setAttribute('referrerpolicy', 'strict-origin-when-cross-origin');
              }
              if (preferredQuality && preferredQuality !== 'auto') {
                window.ytSetQuality(preferredQuality);
              }
              scheduleCaptionGuard();
              if (e.target && e.target.playVideo) {
                e.target.playVideo();
              }
              window.ytResize(true);
              sendStateSnapshot('ready');
              if (tickTimer) clearInterval(tickTimer);
              tickTimer = setInterval(function() { sendStateSnapshot('tick'); }, 500);
            },
            onApiChange: function() {
              applyCaptionsState();
            },
            onStateChange: function(e) {
              if (preferredQuality && preferredQuality !== 'auto') {
                window.ytSetQuality(preferredQuality);
              }
              if (e && (e.data === 1 || e.data === 5)) {
                scheduleCaptionGuard();
              }
              sendStateSnapshot('state');
            },
            onPlaybackRateChange: function() {
              sendStateSnapshot('rate');
            },
            onError: function(e) {
              sendBridge({ type: 'error', errorCode: e && e.data ? e.data : 150 });
            }
          }
        });
      } catch (err) {
        sendBridge({ type: 'error', errorCode: 150 });
      }
    };

    window.ytPlay = function() { if (player && player.playVideo) player.playVideo(); };
    window.ytPause = function() { if (player && player.pauseVideo) player.pauseVideo(); };
    window.ytSeekTo = function(sec) { if (player && player.seekTo) { player.seekTo(sec, true); sendStateSnapshot('seek'); } };
    window.ytSetRate = function(rate) { if (player && player.setPlaybackRate) { player.setPlaybackRate(rate); sendStateSnapshot('rate'); } };
    window.ytSetMuted = function(m) {
      if (!player) return;
      if (m) { if (player.mute) player.mute(); } else { if (player.unMute) player.unMute(); }
      sendStateSnapshot('mute');
    };
    window.ytLoadVideo = function(id, startSec) {
      if (player && player.loadVideoById) {
        var opts = { videoId: id };
        if (startSec && startSec > 3) { opts.startSeconds = startSec; }
        player.loadVideoById(opts);
        if (preferredQuality && preferredQuality !== 'auto') {
          window.ytSetQuality(preferredQuality);
        }
        scheduleCaptionGuard();
        sendStateSnapshot('state');
      }
    };
  </script>
</body>
</html>
''';
  }

  void _handleBridgeMessage(JavaScriptMessage msg) {
    if (_viewMode == YouTubePlayerViewMode.hidden) return;
    try {
      final data = jsonDecode(msg.message);
      if (data is! Map) return;
      _applyBridgePayload(data);
    } catch (_) {}
  }

  void _applyBridgePayload(Map<dynamic, dynamic> data) {
    if (_viewMode == YouTubePlayerViewMode.hidden) return;
    final type = data['type']?.toString() ?? '';

    if (type == 'error') {
      final code = (data['errorCode'] as num?)?.toInt();
      _cancelReadyTimeout();
      _disableWakelock();
      _isReady = false;
      _isIframeApiLoaded = false;
      _isJsSwitchPending = false;
      _hasError = true;
      _errorCode = code;
      _errorKind = classifyErrorCode(code);
      _isPageLoading = false;
      _bufferedFraction = 0.0;
      _ytState = -1;
      _emitTick();
      notifyListeners();
      return;
    }

    final prevReady = _isReady;
    final prevPageLoading = _isPageLoading;
    final prevRate = _playbackRate;
    final prevMuted = _isMuted;
    final prevHasError = _hasError;
    final prevState = _ytState;
    final wasPlaying = isPlaying;

    final parsedState = (data['state'] as num?)?.toInt();
    if (type == 'ready' ||
        parsedState == 1 ||
        parsedState == 2 ||
        (!_isJsSwitchPending && parsedState != null)) {
      _isReady = true;
      _isIframeApiLoaded = true;
      _isJsSwitchPending = false;
      _cancelReadyTimeout();
    }

    final newState = parsedState ?? _ytState;
    final newTime =
        (data['currentTime'] as num?)?.toDouble() ?? _currentSeconds;
    final newDuration =
        (data['duration'] as num?)?.toDouble() ?? _durationSeconds;
    final rawLoadedFraction = (data['loadedFraction'] as num?)?.toDouble();
    final newRate =
        (data['playbackRate'] as num?)?.toDouble() ?? _playbackRate;
    final newMuted = (data['muted'] as bool?) ?? _isMuted;

    _isPageLoading = false;
    _ytState = newState;
    _durationSeconds = newDuration;
    _currentSeconds = newTime.clamp(
      0.0,
      newDuration > 0 ? newDuration : double.infinity,
    );
    if (rawLoadedFraction != null && rawLoadedFraction.isFinite) {
      _bufferedFraction = rawLoadedFraction.clamp(0.0, 1.0);
    }
    _playbackRate = newRate;
    _isMuted = newMuted;

    // Emit high-frequency tick via ValueNotifier without rebuilding the whole overlay.
    _emitTick();

    // Persist watch position every ~5 seconds (and immediately on pause/end).
    final sec = _currentSeconds.floor();
    if (sec > 3 && (_lastSavedSecond < 0 || (sec - _lastSavedSecond).abs() >= 5)) {
      _saveCurrentPositionNow();
    }
    if (newState == 2 && wasPlaying) {
      _reportChannelWatchProgress();
      _saveCurrentPositionNow();
    }

    // Cancel any ended countdown if user resumes playback manually.
    if (newState == 1 && _isEndedCountdownActive) {
      _cancelEndedCountdown(notify: false);
    }

    if (newState == 1 && !wasPlaying) {
      _enableWakelock();
    } else if (newState != 1 && wasPlaying) {
      _disableWakelock();
    }

    final structuralChanged =
        type != 'tick' ||
        prevReady != _isReady ||
        prevPageLoading != _isPageLoading ||
        prevState != _ytState ||
        prevRate != _playbackRate ||
        prevMuted != _isMuted ||
        prevHasError != _hasError;
    if (structuralChanged) {
      notifyListeners();
    }

    // الانتقال التلقائي للفيديو التالي عند الانتهاء
    if (newState == 0 && prevState != 0) {
      _reportChannelWatchProgress(completed: true);
      _saveCurrentPositionNow();
      if (hasNext) {
        playAtIndex(_currentIndex + 1);
      } else if (_isChannelVideo &&
          _autoplayNext &&
          _suggestedNextVideo != null) {
        _startEndedCountdown();
      }
    }
  }

  void _cancelResizeTimers() {
    _resizeTimer120?.cancel();
    _resizeTimer120 = null;
    _resizeTimer350?.cancel();
    _resizeTimer350 = null;
    _resizeTimer650?.cancel();
    _resizeTimer650 = null;
  }

  void _scheduleWebViewResize() {
    if (_testMode) return;
    _cancelResizeTimers();
    _resizeTimer120 = Timer(const Duration(milliseconds: 120), () {
      _runJs('window.ytResize && window.ytResize(true);');
    });
    _resizeTimer350 = Timer(const Duration(milliseconds: 350), () {
      _runJs('window.ytResize && window.ytResize(true);');
    });
    _resizeTimer650 = Timer(const Duration(milliseconds: 650), () {
      _runJs('window.ytResize && window.ytResize(true);');
    });
  }

  void _runJs(String script) {
    if (_testMode || _controller == null) return;
    unawaited(_controller!.runJavaScript(script));
  }

  void _enableWakelock() {
    if (_testMode) return;
    unawaited(WakelockPlus.enable().catchError((_) {}));
  }

  void _disableWakelock() {
    if (_testMode) return;
    unawaited(WakelockPlus.disable().catchError((_) {}));
  }

  void _restorePortraitMode() {
    if (_testMode) return;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
        overlays: const [SystemUiOverlay.top, SystemUiOverlay.bottom],
      ),
    );
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]),
    );
  }
}
