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

import '../../models/recitation_models.dart';
import '../../services/audio_coordinator.dart';
import 'direct_video_player_session.dart';

enum YouTubePlayerViewMode { hidden, expanded, fullscreen, minimized }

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

  static const String _qualityPrefKey = 'yt_selected_quality';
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
  bool _isSpeedMenuOpen = false;
  bool _isQualityMenuOpen = false;
  bool _isJsSwitchPending = false;
  bool _qualityLoaded = false;
  String _selectedQuality = 'auto';
  int _loadGeneration = 0;
  int _ytState = -1; // -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering, 5 cued
  double _currentSeconds = 0;
  double _durationSeconds = 0;
  double _bufferedFraction = 0.0;
  double _playbackRate = 1.0;
  bool _isMuted = false;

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

  bool get isPageLoading => _isPageLoading;
  bool get isReady => _isReady;
  bool get hasError => _hasError;
  bool get isSpeedMenuOpen => _isSpeedMenuOpen;
  bool get isQualityMenuOpen => _isQualityMenuOpen;
  String get selectedQuality => _selectedQuality;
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
    _cancelReadyTimeout();
    notifyListeners();
  }

  @visibleForTesting
  void simulateErrorForTest() {
    _cancelReadyTimeout();
    _isIframeApiLoaded = false;
    _isReady = false;
    _isJsSwitchPending = false;
    _isPageLoading = false;
    _hasError = true;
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
    _isIframeApiLoaded = false;
    _isPageLoading = false;
    _isReady = false;
    _hasError = false;
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _isJsSwitchPending = false;
    _qualityLoaded = false;
    _selectedQuality = 'auto';
    _ytState = -1;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _playbackRate = 1.0;
    _isMuted = false;
    _webViewFullLoadCountForTest = 0;
    _loadVideoByIdCountForTest = 0;
    _testMode = false;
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
  }) async {
    if (!_testMode) {
      await _ensureQualityLoaded();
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

    _primaryColor = primary;
    _url = targetUrl;
    _title = activeItem.title.isNotEmpty ? activeItem.title : title;
    _subtitle = activeItem.subtitle.isNotEmpty ? activeItem.subtitle : subtitle;
    _publishedAt = activeItem.publishedAt ?? publishedAt;

    if (newId == null || newId.isEmpty) {
      _cancelReadyTimeout();
      _loadGeneration++;
      _videoId = null;
      _hasError = true;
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
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _viewMode = YouTubePlayerViewMode.expanded;
    _enableWakelock();

    // إذا كان YT.Player محمّلاً وجاهزاً: بدّل الفيديو فوراً بـ ytLoadVideo مع مهلة أمان وfallback تلقائي
    if (_isIframeApiLoaded && (_controller != null || _testMode)) {
      _switchVideoViaJs(newId);
      return;
    }

    await _loadPlayerHtml(newId);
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
    } catch (_) {}
  }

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
    _isSpeedMenuOpen = false;
    _isQualityMenuOpen = false;
    _isJsSwitchPending = false;
    _ytState = -1;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _videoId = null;
    _url = '';
    _viewMode = YouTubePlayerViewMode.hidden;

    _restorePortraitMode();
    _disableWakelock();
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
      _runJs('window.ytPause && window.ytPause();');
      _ytState = 2;
      _disableWakelock();
    } else {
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
    notifyListeners();
  }

  void seekTo(double seconds) {
    final maxVal = _durationSeconds > 0 ? _durationSeconds : seconds;
    final target = seconds.clamp(0.0, maxVal);
    _runJs('window.ytSeekTo && window.ytSeekTo($target);');
    _currentSeconds = target;
    notifyListeners();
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
    _hasError = false;

    if (nextId == null || nextId.isEmpty) {
      _videoId = null;
      _hasError = true;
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

  void _switchVideoViaJs(String videoId) {
    final gen = ++_loadGeneration;
    _isReady = false;
    _isJsSwitchPending = true;
    _isPageLoading = false;
    _hasError = false;
    _bufferedFraction = 0.0;
    _ytState = 3;
    _loadVideoByIdCountForTest++;
    notifyListeners();

    _runJs('window.ytLoadVideo && window.ytLoadVideo(${jsonEncode(videoId)});');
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

    _readyTimeoutTimer = Timer(const Duration(seconds: 12), () {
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
    _isPageLoading = false;
    _isJsSwitchPending = false;
    _ytState = -1;
    notifyListeners();
  }

  void retryCurrent() {
    final id = extractYouTubeVideoId(currentItem.videoUrl ?? _url);
    if (id == null || id.isEmpty) return;
    _videoId = id;
    unawaited(_loadPlayerHtml(id));
  }

  void handleAppLifecycleState(AppLifecycleState state) {
    if (_viewMode == YouTubePlayerViewMode.hidden) return;
    if (state == AppLifecycleState.paused) {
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

  Future<void> _loadPlayerHtml(String videoId) async {
    final gen = ++_loadGeneration;
    _isPageLoading = true;
    _isReady = false;
    _isIframeApiLoaded = false;
    _isJsSwitchPending = false;
    _hasError = false;
    _ytState = 3;
    _currentSeconds = 0;
    _durationSeconds = 0;
    _bufferedFraction = 0.0;
    _webViewFullLoadCountForTest++;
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
    final html = _buildPlayerHtml(videoId);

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
  String buildPlayerHtmlForTest(String videoId) => _buildPlayerHtml(videoId);

  String _buildPlayerHtml(String videoId) {
    final safeId = jsonEncode(videoId);
    final safeQuality = jsonEncode(_selectedQuality);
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
    var initialVideoId = $safeId;
    var preferredQuality = $safeQuality;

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
            enablejsapi: 1,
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
              if (e.target && e.target.playVideo) {
                e.target.playVideo();
              }
              window.ytResize(true);
              sendStateSnapshot('ready');
              if (tickTimer) clearInterval(tickTimer);
              tickTimer = setInterval(function() { sendStateSnapshot('tick'); }, 500);
            },
            onStateChange: function() {
              if (preferredQuality && preferredQuality !== 'auto') {
                window.ytSetQuality(preferredQuality);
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
    window.ytLoadVideo = function(id) {
      if (player && player.loadVideoById) {
        player.loadVideoById({ videoId: id });
        if (preferredQuality && preferredQuality !== 'auto') {
          window.ytSetQuality(preferredQuality);
        }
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
      _cancelReadyTimeout();
      _disableWakelock();
      _isReady = false;
      _isIframeApiLoaded = false;
      _isJsSwitchPending = false;
      _hasError = true;
      _isPageLoading = false;
      _bufferedFraction = 0.0;
      _ytState = -1;
      notifyListeners();
      return;
    }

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

    final wasPlaying = isPlaying;
    final prevState = _ytState;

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

    if (newState == 1 && !wasPlaying) {
      _enableWakelock();
    } else if (newState != 1 && wasPlaying) {
      _disableWakelock();
    }

    notifyListeners();

    // الانتقال التلقائي للفيديو التالي عند الانتهاء
    if (newState == 0 && prevState != 0 && hasNext) {
      playAtIndex(_currentIndex + 1);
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
    unawaited(WakelockPlus.enable());
  }

  void _disableWakelock() {
    if (_testMode) return;
    unawaited(WakelockPlus.disable());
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
