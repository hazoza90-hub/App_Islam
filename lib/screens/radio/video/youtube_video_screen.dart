import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../models/recitation_models.dart';
import '../services/audio_coordinator.dart';
import '../widgets/cached_image_widget.dart';
import '../widgets/global_radio_mini_bar.dart';

/// مشغل يوتيوب بتصميم مماثل لإسلام تيوب على محرك webview_flutter + YouTube IFrame JS API
/// مستقر بالكامل على Android 16 بدون youtube_player_flutter المسبّب للكرش.
class YoutubeVideoScreen extends StatefulWidget {
  final String url;
  final String title;
  final String subtitle;
  final Color primary;
  final String? publishedAt;
  final List<RecitationSubItem>? playlist;
  final int initialIndex;

  const YoutubeVideoScreen({
    super.key,
    required this.url,
    required this.title,
    required this.subtitle,
    required this.primary,
    this.publishedAt,
    this.playlist,
    this.initialIndex = 0,
  });

  /// استخراج معرّف الفيديو من جميع صيغ روابط يوتيوب الشائعة.
  @visibleForTesting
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

  @override
  State<YoutubeVideoScreen> createState() => _YoutubeVideoScreenState();
}

class _YoutubeVideoScreenState extends State<YoutubeVideoScreen>
    with WidgetsBindingObserver {
  static const List<double> _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  WebViewController? _controller;
  late List<RecitationSubItem> _playlist;
  late int _currentIndex;

  String? _videoId;
  bool _isPageLoading = true;
  bool _playerReady = false;
  bool _hasError = false;
  bool _isFullscreen = false;
  Timer? _readyTimeoutTimer;

  // حالة المشغل من YT.Player عبر PlayerBridge
  int _ytState = 3; // -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering, 5 cued
  double _currentTime = 0;
  double _duration = 0;
  double _playbackRate = 1.0;
  bool _isMuted = false;

  // شريط التقديم والتحكم
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0;
  bool _showControls = true;
  Timer? _hideControlsTimer;

  // مؤشر التقديم/التأخير بالضغط المزدوج
  bool _showSeekBadge = false;
  bool _seekBadgeForward = true;
  Timer? _seekBadgeTimer;

  RecitationSubItem get _currentItem {
    if (_playlist.isNotEmpty &&
        _currentIndex >= 0 &&
        _currentIndex < _playlist.length) {
      return _playlist[_currentIndex];
    }
    return RecitationSubItem(
      title: widget.title,
      subtitle: widget.subtitle,
      emoji: '🎥',
      audioUrl: '',
      videoUrl: widget.url,
      videoSource: VideoSource.youtube,
      mediaType: MediaType.video,
      publishedAt: widget.publishedAt,
    );
  }

  bool get _hasPrevious => _playlist.length > 1 && _currentIndex > 0;
  bool get _hasNext =>
      _playlist.length > 1 && _currentIndex < _playlist.length - 1;
  bool get _isPlaying => _ytState == 1;
  bool get _isBuffering => _isPageLoading || _ytState == 3;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);

    final rawList =
        widget.playlist
            ?.where((v) => v.isYouTube && v.hasVideo)
            .toList() ??
        const <RecitationSubItem>[];
    if (rawList.isNotEmpty) {
      _playlist = rawList;
      _currentIndex = widget.initialIndex.clamp(0, _playlist.length - 1);
    } else {
      _playlist = [_currentItem];
      _currentIndex = 0;
    }

    unawaited(_initPlayer());
  }

  Future<void> _initPlayer() async {
    await AudioCoordinator().stopAll();
    if (!mounted) return;

    final item = _currentItem;
    final id = YoutubeVideoScreen.extractYouTubeVideoId(
      item.videoUrl ?? widget.url,
    );
    if (id == null || id.isEmpty) {
      setState(() {
        _videoId = null;
        _hasError = true;
        _isPageLoading = false;
      });
      return;
    }

    _videoId = id;
    _setupWebView(id);
  }

  void _setupWebView(String videoId) {
    final controller =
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
                if (!mounted) return;
                setState(() {
                  _isPageLoading = true;
                  _hasError = false;
                });
              },
              onPageFinished: (_) {
                if (!mounted) return;
                setState(() => _isPageLoading = false);
              },
              onWebResourceError: (error) {
                if (error.isForMainFrame == false) return;
                if (!mounted) return;
                setState(() {
                  _hasError = true;
                  _isPageLoading = false;
                });
                unawaited(WakelockPlus.disable());
              },
            ),
          );

    final platformController = controller.platform;
    if (platformController is AndroidWebViewController) {
      unawaited(platformController.setMediaPlaybackRequiresUserGesture(false));
    }

    final safeId = jsonEncode(videoId);
    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background: #000000; overflow: hidden; }
    #player { width: 100%; height: 100%; pointer-events: none; }
  </style>
</head>
<body>
  <div id="player"></div>
  <script>
    var player = null;
    var tickTimer = null;
    var initialVideoId = $safeId;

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
          playbackRate: Number(player.getPlaybackRate ? player.getPlaybackRate() : 1) || 1,
          muted: Boolean(player.isMuted ? player.isMuted() : false)
        });
      } catch (e) {}
    }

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
              if (e.target && e.target.playVideo) {
                e.target.playVideo();
              }
              sendStateSnapshot('ready');
              if (tickTimer) clearInterval(tickTimer);
              tickTimer = setInterval(function() { sendStateSnapshot('tick'); }, 500);
            },
            onStateChange: function() {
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
        sendStateSnapshot('state');
      }
    };
  </script>
</body>
</html>
''';

    unawaited(
      controller.loadHtmlString(
        html,
        baseUrl: 'https://www.youtube-nocookie.com',
      ),
    );

    if (mounted) {
      setState(() {
        _controller = controller;
        _isPageLoading = true;
        _playerReady = false;
        _hasError = false;
        _ytState = 3;
        _currentTime = 0;
        _duration = 0;
      });
    }
    _readyTimeoutTimer?.cancel();
    _readyTimeoutTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || _playerReady || _hasError) return;
      unawaited(WakelockPlus.disable());
      setState(() {
        _hasError = true;
        _isPageLoading = false;
        _ytState = -1;
      });
    });
    _resetAutoHideTimer();
  }

  void _handleBridgeMessage(JavaScriptMessage msg) {
    if (!mounted) return;
    try {
      final data = jsonDecode(msg.message);
      if (data is! Map) return;
      final type = data['type']?.toString() ?? '';
      if (type == 'error') {
        _readyTimeoutTimer?.cancel();
        unawaited(WakelockPlus.disable());
        setState(() {
          _playerReady = false;
          _hasError = true;
          _isPageLoading = false;
          _ytState = -1;
        });
        return;
      }

      if (type == 'ready' || data['state'] is num) {
        _playerReady = true;
        _readyTimeoutTimer?.cancel();
      }

      final newState = (data['state'] as num?)?.toInt() ?? _ytState;
      final newTime = (data['currentTime'] as num?)?.toDouble() ?? _currentTime;
      final newDuration = (data['duration'] as num?)?.toDouble() ?? _duration;
      final newRate = (data['playbackRate'] as num?)?.toDouble() ?? _playbackRate;
      final newMuted = (data['muted'] as bool?) ?? _isMuted;

      final wasPlaying = _isPlaying;
      final prevState = _ytState;

      setState(() {
        _isPageLoading = false;
        _ytState = newState;
        if (!_isDraggingSlider) {
          _currentTime = newTime.clamp(0, newDuration > 0 ? newDuration : double.infinity);
        }
        _duration = newDuration;
        _playbackRate = newRate;
        _isMuted = newMuted;
      });

      if (newState == 1 && !wasPlaying) {
        unawaited(WakelockPlus.enable());
        _resetAutoHideTimer();
      } else if (newState != 1 && wasPlaying) {
        unawaited(WakelockPlus.disable());
        _hideControlsTimer?.cancel();
      }

      // الانتقال التلقائي للفيديو التالي عند الانتهاء
      if (newState == 0 && prevState != 0 && _hasNext) {
        _playAtIndex(_currentIndex + 1);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_controller?.runJavaScript('window.ytPause && window.ytPause();'));
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      if (_isPlaying && !_hasError && _videoId != null) {
        unawaited(WakelockPlus.enable());
      }
    }
  }

  void _resetAutoHideTimer() {
    _hideControlsTimer?.cancel();
    if (!_isPlaying) return;
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isPlaying && !_isDraggingSlider) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _resetAutoHideTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _togglePlayPause() {
    HapticFeedback.lightImpact();
    if (_hasError) {
      _retryCurrent();
      return;
    }
    if (_isPlaying) {
      unawaited(_controller?.runJavaScript('window.ytPause && window.ytPause();'));
      setState(() {
        _ytState = 2;
        _showControls = true;
      });
      _hideControlsTimer?.cancel();
      unawaited(WakelockPlus.disable());
    } else {
      unawaited(_controller?.runJavaScript('window.ytPlay && window.ytPlay();'));
      setState(() => _ytState = 1);
      _resetAutoHideTimer();
      unawaited(WakelockPlus.enable());
    }
  }

  void _seekRelative(int deltaSeconds) {
    if (_duration <= 0 && deltaSeconds < 0 && _currentTime <= 0) return;
    HapticFeedback.selectionClick();
    final target = (_currentTime + deltaSeconds).clamp(
      0.0,
      _duration > 0 ? _duration : _currentTime + deltaSeconds,
    );
    unawaited(_controller?.runJavaScript('window.ytSeekTo && window.ytSeekTo($target);'));

    _seekBadgeTimer?.cancel();
    setState(() {
      _currentTime = target;
      _seekBadgeForward = deltaSeconds > 0;
      _showSeekBadge = true;
    });
    _seekBadgeTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showSeekBadge = false);
    });
    _resetAutoHideTimer();
  }

  void _seekTo(double seconds) {
    final target = seconds.clamp(0.0, _duration > 0 ? _duration : seconds);
    unawaited(_controller?.runJavaScript('window.ytSeekTo && window.ytSeekTo($target);'));
    setState(() => _currentTime = target);
    _resetAutoHideTimer();
  }

  void _toggleMute() {
    HapticFeedback.selectionClick();
    final nextMuted = !_isMuted;
    unawaited(
      _controller?.runJavaScript('window.ytSetMuted && window.ytSetMuted($nextMuted);'),
    );
    setState(() => _isMuted = nextMuted);
    _resetAutoHideTimer();
  }

  void _setPlaybackSpeed(double speed) {
    unawaited(_controller?.runJavaScript('window.ytSetRate && window.ytSetRate($speed);'));
    setState(() => _playbackRate = speed);
    _resetAutoHideTimer();
  }

  void _playAtIndex(int index) {
    if (index < 0 || index >= _playlist.length) return;
    HapticFeedback.lightImpact();
    final bool hadError = _hasError;
    final nextItem = _playlist[index];
    final nextId = YoutubeVideoScreen.extractYouTubeVideoId(
      nextItem.videoUrl ?? '',
    );
    setState(() {
      _currentIndex = index;
      _currentTime = 0;
      _duration = 0;
      _hasError = false;
      _showControls = true;
    });

    if (nextId == null || nextId.isEmpty) {
      setState(() {
        _videoId = null;
        _hasError = true;
      });
      return;
    }

    _videoId = nextId;
    if (_controller == null || hadError || !_playerReady) {
      _setupWebView(nextId);
    } else {
      setState(() => _ytState = 3);
      unawaited(
        _controller!.runJavaScript(
          'window.ytLoadVideo && window.ytLoadVideo(${jsonEncode(nextId)});',
        ),
      );
      _resetAutoHideTimer();
    }
  }

  void _retryCurrent() {
    final id = YoutubeVideoScreen.extractYouTubeVideoId(
      _currentItem.videoUrl ?? widget.url,
    );
    if (id == null || id.isEmpty) return;
    _videoId = id;
    _setupWebView(id);
  }

  void _toggleFullscreen() {
    setState(() {
      _isFullscreen = !_isFullscreen;
      _showControls = true;
    });
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      _restorePortraitMode();
    }
    _resetAutoHideTimer();
  }

  void _restorePortraitMode() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: const [SystemUiOverlay.top, SystemUiOverlay.bottom],
    );
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  Future<void> _openInYouTubeApp() async {
    final watchUrl =
        _videoId != null
            ? 'https://www.youtube.com/watch?v=$_videoId'
            : (_currentItem.videoUrl ?? widget.url);
    final uri = Uri.tryParse(watchUrl);
    if (uri == null) return;
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) return;
    } catch (_) {}
    try {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    } catch (_) {}
  }

  Future<void> _shareCurrentVideo() async {
    final item = _currentItem;
    final watchUrl =
        _videoId != null
            ? 'https://www.youtube.com/watch?v=$_videoId'
            : (item.videoUrl ?? widget.url);
    final text =
        item.subtitle.isNotEmpty
            ? '${item.title}\n${item.subtitle}\n$watchUrl'
            : '${item.title}\n$watchUrl';
    await Share.share(text);
  }

  void _showSpeedSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1A1F2E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Text(
                  context.tr.radioSpeedLabel,
                  style: GoogleFonts.cairo(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children:
                      _speeds.map((s) {
                        final selected = (_playbackRate - s).abs() < 0.05;
                        return ChoiceChip(
                          label: Text(
                            '${s == 1.0 ? '1' : s}x',
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.w700,
                              color:
                                  selected
                                      ? Colors.white
                                      : (isDark
                                          ? Colors.white70
                                          : Colors.black87),
                            ),
                          ),
                          selected: selected,
                          selectedColor: widget.primary,
                          onSelected: (_) {
                            _setPlaybackSpeed(s);
                            Navigator.pop(context);
                          },
                        );
                      }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _formatSeconds(double seconds) {
    final safe = seconds.isNaN || seconds < 0 ? 0 : seconds.toInt();
    final d = Duration(seconds: safe);
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String? _formatPublishedDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final dt = DateTime.tryParse(raw);
    if (dt == null) return null;
    final local = dt.toLocal();
    final y = local.year.toString();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y/$m/$d';
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);
    _readyTimeoutTimer?.cancel();
    _hideControlsTimer?.cancel();
    _seekBadgeTimer?.cancel();
    unawaited(_controller?.runJavaScript('window.ytPause && window.ytPause();'));
    unawaited(
      _controller?.loadHtmlString('<html><body style="background:#000000"></body></html>'),
    );
    unawaited(WakelockPlus.disable());
    _restorePortraitMode();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F0F0F) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1A1F2E) : const Color(0xFFF6F7F9);
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    final subColor = isDark ? const Color(0xFFAAAAAA) : const Color(0xFF606060);
    final borderColor =
        isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFE5E7EB);

    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          _toggleFullscreen();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
        ),
        child: Scaffold(
          backgroundColor: _isFullscreen ? Colors.black : bgColor,
          body:
              _isFullscreen
                  ? _buildPlayerBox(expand: true)
                  : SafeArea(
                    bottom: false,
                    child: Column(
                      children: [
                        _buildPlayerBox(expand: false),
                        Expanded(
                          child: CustomScrollView(
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            slivers: [
                              SliverToBoxAdapter(
                                child: _buildTitleAndChannelSection(
                                  textColor: textColor,
                                  subColor: subColor,
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: _buildQuickActionsBar(
                                  cardBg: cardBg,
                                  textColor: textColor,
                                  borderColor: borderColor,
                                ),
                              ),
                              if (_playlist.length > 1)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      14,
                                      16,
                                      8,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.playlist_play_rounded,
                                          color: widget.primary,
                                          size: 22,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          context.tr.radioMoreVideos,
                                          style: GoogleFonts.cairo(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w800,
                                            color: textColor,
                                          ),
                                        ),
                                        const Spacer(),
                                        Text(
                                          '${_currentIndex + 1} / ${_playlist.length}',
                                          style: GoogleFonts.poppins(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: subColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (_playlist.length > 1)
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(
                                    16,
                                    4,
                                    16,
                                    MediaQuery.of(context).padding.bottom + 24,
                                  ),
                                  sliver: SliverList(
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) => _buildPlaylistRow(
                                        index: index,
                                        item: _playlist[index],
                                        isActive: index == _currentIndex,
                                        cardBg: cardBg,
                                        textColor: textColor,
                                        subColor: subColor,
                                        borderColor: borderColor,
                                      ),
                                      childCount: _playlist.length,
                                    ),
                                  ),
                                )
                              else
                                SliverToBoxAdapter(
                                  child: SizedBox(
                                    height:
                                        MediaQuery.of(context).padding.bottom +
                                        24,
                                  ),
                                ),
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

  Widget _buildPlayerBox({required bool expand}) {
    final viewport = Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller != null && !_hasError)
            WebViewWidget(controller: _controller!),

          // مناطق الضغط (الضغط الواحد لإظهار/إخفاء التحكم + المزدوج -10/+10)
          if (!_hasError)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _toggleControls,
                      onDoubleTap: () => _seekRelative(-10),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _toggleControls,
                      onDoubleTap: () => _seekRelative(10),
                    ),
                  ),
                ],
              ),
            ),

          if (_showSeekBadge)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _seekBadgeForward
                          ? Icons.forward_10_rounded
                          : Icons.replay_10_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _seekBadgeForward
                          ? context.tr.radioSeekForward10
                          : context.tr.radioSeekBackward10,
                      style: GoogleFonts.cairo(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (!_hasError)
            IgnorePointer(
              ignoring: !_showControls,
              child: AnimatedOpacity(
                opacity: _showControls ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: _buildControlsOverlay(),
              ),
            ),

          if (_hasError) _buildErrorOverlay(),
        ],
      ),
    );

    if (expand) {
      return SizedBox.expand(child: viewport);
    }
    return AspectRatio(aspectRatio: 16 / 9, child: viewport);
  }

  Widget _buildControlsOverlay() {
    final maxVal = _duration > 0 ? _duration : 1.0;
    final sliderVal =
        _isDraggingSlider
            ? _dragSliderValue.clamp(0.0, maxVal)
            : _currentTime.clamp(0.0, maxVal);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _toggleControls,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.72),
              Colors.black.withValues(alpha: 0.16),
              Colors.black.withValues(alpha: 0.24),
              Colors.black.withValues(alpha: 0.80),
            ],
            stops: const [0.0, 0.28, 0.65, 1.0],
          ),
        ),
        child: Column(
          children: [
            // الشريط العلوي فوق الفيديو
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {
                      if (_isFullscreen) {
                        _toggleFullscreen();
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      _currentItem.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _toggleFullscreen,
                    tooltip: context.tr.radioFullscreen,
                    icon: Icon(
                      _isFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                ],
              ),
            ),

            const Spacer(),

            // أزرار المنتصف: السابق / تشغيل-إيقاف / التالي
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_playlist.length > 1)
                  IconButton(
                    onPressed:
                        _hasPrevious
                            ? () => _playAtIndex(_currentIndex - 1)
                            : null,
                    icon: Icon(
                      Icons.skip_previous_rounded,
                      color:
                          _hasPrevious
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.35),
                      size: 32,
                    ),
                  ),
                if (_playlist.length > 1) const SizedBox(width: 18),
                GestureDetector(
                  onTap: _togglePlayPause,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: widget.primary.withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                    child:
                        _isBuffering
                            ? const Padding(
                              padding: EdgeInsets.all(15),
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                            : Icon(
                              _isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                  ),
                ),
                if (_playlist.length > 1) const SizedBox(width: 18),
                if (_playlist.length > 1)
                  IconButton(
                    onPressed:
                        _hasNext ? () => _playAtIndex(_currentIndex + 1) : null,
                    icon: Icon(
                      Icons.skip_next_rounded,
                      color:
                          _hasNext
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.35),
                      size: 32,
                    ),
                  ),
              ],
            ),

            const Spacer(),

            // الشريط السفلي: Slider + الوقت + الصوت + السرعة + ملء الشاشة
            Directionality(
              textDirection: TextDirection.ltr,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 8, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12,
                        ),
                        activeTrackColor: widget.primary,
                        inactiveTrackColor: Colors.white30,
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        value: sliderVal,
                        min: 0.0,
                        max: maxVal,
                        onChangeStart: (v) {
                          _hideControlsTimer?.cancel();
                          setState(() {
                            _isDraggingSlider = true;
                            _dragSliderValue = v;
                          });
                        },
                        onChanged: (v) {
                          setState(() => _dragSliderValue = v);
                        },
                        onChangeEnd: (v) {
                          setState(() => _isDraggingSlider = false);
                          _seekTo(v);
                        },
                      ),
                    ),
                    Row(
                      children: [
                        Text(
                          '${_formatSeconds(sliderVal)} / ${_formatSeconds(_duration)}',
                          style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: _toggleMute,
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              _isMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: Colors.white,
                              size: 19,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: _showSpeedSheet,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_playbackRate == 1.0 ? '1' : _playbackRate}x',
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: _toggleFullscreen,
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              _isFullscreen
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorOverlay() {
    return Container(
      color: const Color(0xFF0B0E14),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () {
                  if (_isFullscreen) {
                    _toggleFullscreen();
                  } else {
                    Navigator.pop(context);
                  }
                },
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
              const Spacer(),
            ],
          ),
          const Spacer(),
          const Icon(
            Icons.ondemand_video_rounded,
            color: Colors.redAccent,
            size: 38,
          ),
          const SizedBox(height: 8),
          Text(
            context.tr.radioYoutubeEmbedBlocked,
            textAlign: TextAlign.center,
            style: GoogleFonts.cairo(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: _openInYouTubeApp,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(
                  context.tr.radioOpenInYoutube,
                  style: GoogleFonts.cairo(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _retryCurrent,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white30),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(
                  context.tr.radioRetry,
                  style: GoogleFonts.cairo(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildTitleAndChannelSection({
    required Color textColor,
    required Color subColor,
  }) {
    final item = _currentItem;
    final dateStr = _formatPublishedDate(item.publishedAt);
    final channelText =
        item.subtitle.isNotEmpty ? item.subtitle : widget.subtitle;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.title,
            style: GoogleFonts.cairo(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              height: 1.38,
              color: textColor,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: widget.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.podcasts_rounded,
                      size: 14,
                      color: widget.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      channelText,
                      style: GoogleFonts.cairo(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: widget.primary,
                      ),
                    ),
                  ],
                ),
              ),
              if (dateStr != null)
                Text(
                  dateStr,
                  style: GoogleFonts.poppins(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: subColor,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsBar({
    required Color cardBg,
    required Color textColor,
    required Color borderColor,
  }) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          _ActionPill(
            icon: Icons.share_rounded,
            label: context.tr.radioShare,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: _shareCurrentVideo,
          ),
          const SizedBox(width: 8),
          _ActionPill(
            icon: Icons.open_in_new_rounded,
            label: context.tr.radioOpenInYoutube,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: _openInYouTubeApp,
          ),
          const SizedBox(width: 8),
          _ActionPill(
            icon: Icons.speed_rounded,
            label:
                '${context.tr.radioSpeedLabel} ${_playbackRate == 1.0 ? '1' : _playbackRate}x',
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: _showSpeedSheet,
          ),
          const SizedBox(width: 8),
          _ActionPill(
            icon: Icons.fullscreen_rounded,
            label: context.tr.radioFullscreen,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: _toggleFullscreen,
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistRow({
    required int index,
    required RecitationSubItem item,
    required bool isActive,
    required Color cardBg,
    required Color textColor,
    required Color subColor,
    required Color borderColor,
  }) {
    final vidId = YoutubeVideoScreen.extractYouTubeVideoId(item.videoUrl ?? '');
    final thumbUrl =
        (item.imageUrl != null && item.imageUrl!.isNotEmpty)
            ? item.imageUrl
            : (vidId != null
                ? 'https://i.ytimg.com/vi/$vidId/hqdefault.jpg'
                : null);
    final dateStr = _formatPublishedDate(item.publishedAt);

    return GestureDetector(
      onTap: () => _playAtIndex(index),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color:
              isActive
                  ? widget.primary.withValues(alpha: 0.12)
                  : cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color:
                isActive
                    ? widget.primary.withValues(alpha: 0.55)
                    : borderColor,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 112,
                height: 64,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (thumbUrl != null)
                      CachedImageWidget(
                        imageUrl: thumbUrl,
                        fit: BoxFit.cover,
                      )
                    else
                      Container(
                        color: widget.primary.withValues(alpha: 0.15),
                        child: Icon(
                          Icons.play_circle_filled_rounded,
                          color: widget.primary,
                        ),
                      ),
                    if (isActive)
                      Container(
                        color: Colors.black.withValues(alpha: 0.45),
                        child: Icon(
                          _isPlaying
                              ? Icons.equalizer_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.cairo(
                      fontSize: 13,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w700,
                      color: isActive ? widget.primary : textColor,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.subtitle.isNotEmpty
                              ? item.subtitle
                              : widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            fontSize: 11,
                            color: subColor,
                          ),
                        ),
                      ),
                      if (dateStr != null) ...[
                        Text(
                          ' • ',
                          style: TextStyle(color: subColor, fontSize: 11),
                        ),
                        Text(
                          dateStr,
                          style: GoogleFonts.poppins(
                            fontSize: 10.5,
                            color: subColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color cardBg;
  final Color textColor;
  final Color borderColor;
  final VoidCallback onTap;

  const _ActionPill({
    required this.icon,
    required this.label,
    required this.cardBg,
    required this.textColor,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: textColor),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
