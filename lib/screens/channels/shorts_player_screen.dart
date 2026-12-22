import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/screens/channels/services/channel_usage_service.dart';
import 'package:islamic_app/screens/channels/services/channels_prefetch_service.dart';
import 'package:islamic_app/screens/channels/services/share_service.dart';
import 'package:islamic_app/screens/channels/services/user_interest_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/video/services/direct_video_player_session.dart';
import 'package:islamic_app/screens/radio/video/services/video_size_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';
import 'package:islamic_app/screens/radio/widgets/global_radio_mini_bar.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/duration_cache_service.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

@immutable
class _ShortTick {
  final String videoId;
  final double positionSeconds;
  final double durationSeconds;
  final bool isPlaying;
  final bool isReady;
  final bool hasFrame;

  const _ShortTick({
    this.videoId = '',
    this.positionSeconds = 0,
    this.durationSeconds = 0,
    this.isPlaying = false,
    this.isReady = false,
    this.hasFrame = false,
  });

  double get progress =>
      durationSeconds > 0
          ? (positionSeconds / durationSeconds).clamp(0.0, 1.0)
          : 0.0;
}

class ShortsPlayerScreen extends StatefulWidget {
  final List<YoutubeVideo> shorts;
  final int initialIndex;

  const ShortsPlayerScreen({
    super.key,
    required this.shorts,
    required this.initialIndex,
  });

  /// Safe IFrame HTML builder for Shorts (shared format with YouTubePlayerSession):
  /// - Matches `host` and `origin` on `https://www.youtube-nocookie.com`
  /// - Wraps numeric reads with `Number(...) || 0` (eliminates null->num crashes)
  /// - Exposes `ytLoadVideo`, `ytPlay`, `ytPause` for single-WebView reuse
  @visibleForTesting
  static String buildShortPlayerHtml(String videoId) {
    final safeId = jsonEncode(videoId);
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
    var activeVideoId = $safeId;
    var pendingVideoId = null;

    function disableCaptions() {
      try {
        if (!player) return;
        if (player.unloadModule) {
          player.unloadModule('captions');
          player.unloadModule('cc');
        }
        if (player.setOption) {
          player.setOption('captions', 'track', {});
          player.setOption('cc', 'track', {});
        }
      } catch (e) {}
    }

    function scheduleHideCaptions() {
      if (ccTimer1) clearTimeout(ccTimer1);
      if (ccTimer2) clearTimeout(ccTimer2);
      disableCaptions();
      ccTimer1 = setTimeout(disableCaptions, 400);
      ccTimer2 = setTimeout(disableCaptions, 1200);
    }

    function sendBridge(payload) {
      try {
        if (window.ShortsBridge && window.ShortsBridge.postMessage) {
          window.ShortsBridge.postMessage(JSON.stringify(payload));
        }
      } catch (e) {}
    }

    function sendSnapshot(type) {
      if (!player || !player.getPlayerState) return;
      try {
        var st = Number(player.getPlayerState());
        if (!isFinite(st)) st = -1;
        sendBridge({
          type: type || 'tick',
          videoId: activeVideoId,
          state: st,
          currentTime: Number(player.getCurrentTime ? player.getCurrentTime() : 0) || 0,
          duration: Number(player.getDuration ? player.getDuration() : 0) || 0
        });
      } catch (e) {}
    }

    var tag = document.createElement('script');
    tag.src = 'https://www.youtube.com/iframe_api';
    tag.onerror = function() {
      sendBridge({ type: 'error', videoId: activeVideoId, errorCode: -1 });
    };
    document.head.appendChild(tag);

    window.onYouTubeIframeAPIReady = function() {
      try {
        player = new YT.Player('player', {
          width: '100%',
          height: '100%',
          host: 'https://www.youtube-nocookie.com',
          videoId: activeVideoId,
          playerVars: {
            autoplay: 1,
            controls: 0,
            playsinline: 1,
            rel: 0,
            modestbranding: 1,
            fs: 0,
            iv_load_policy: 3,
            cc_load_policy: 0,
            enablejsapi: 1,
            origin: 'https://www.youtube-nocookie.com'
          },
          events: {
            onReady: function(e) {
              var ifr = e.target && e.target.getIframe ? e.target.getIframe() : null;
              if (ifr) {
                ifr.setAttribute('referrerpolicy', 'strict-origin-when-cross-origin');
              }
              scheduleHideCaptions();
              if (pendingVideoId && pendingVideoId !== activeVideoId) {
                var nextId = pendingVideoId;
                pendingVideoId = null;
                window.ytLoadVideo(nextId);
                return;
              }
              if (e.target && e.target.playVideo) {
                e.target.playVideo();
              }
              sendSnapshot('ready');
              if (tickTimer) clearInterval(tickTimer);
              tickTimer = setInterval(function() { sendSnapshot('tick'); }, 500);
            },
            onApiChange: function() {
              disableCaptions();
            },
            onStateChange: function(e) {
              var st = e && typeof e.data === 'number' ? e.data : -1;
              if (st === 1 || st === 5) {
                scheduleHideCaptions();
              }
              if (st === 0 && player && player.seekTo && player.playVideo) {
                player.seekTo(0, true);
                player.playVideo();
              }
              sendSnapshot('state');
            },
            onError: function(e) {
              sendBridge({
                type: 'error',
                videoId: activeVideoId,
                errorCode: e && typeof e.data === 'number' ? e.data : 150
              });
            }
          }
        });
      } catch (err) {
        sendBridge({ type: 'error', videoId: activeVideoId, errorCode: 150 });
      }
    };

    window.ytPlay = function() {
      try { if (player && player.playVideo) player.playVideo(); } catch (e) {}
    };
    window.ytPause = function() {
      try { if (player && player.pauseVideo) player.pauseVideo(); } catch (e) {}
    };
    window.ytLoadVideo = function(id) {
      if (!id) return;
      activeVideoId = id;
      try {
        if (player && player.loadVideoById) {
          player.loadVideoById({ videoId: id, startSeconds: 0 });
          scheduleHideCaptions();
          sendSnapshot('state');
        } else {
          pendingVideoId = id;
        }
      } catch (e) {}
    };
  </script>
</body>
</html>
''';
  }

  @override
  State<ShortsPlayerScreen> createState() => _ShortsPlayerScreenState();
}

class _ShortsPlayerScreenState extends State<ShortsPlayerScreen>
    with WidgetsBindingObserver {
  static const String _blankHtml =
      '<!DOCTYPE html><html><body style="margin:0;background:#000000"></body></html>';

  late final PageController _pageController;
  WebViewController? _webController;
  bool _webReady = false;
  bool _disposed = false;

  final ValueNotifier<_ShortTick> _tickNotifier = ValueNotifier(
    const _ShortTick(),
  );

  int _currentIndex = 0;
  bool _showOverlay = true;
  bool _hasError = false;
  Timer? _overlayTimer;
  Timer? _progressTimer;

  final Map<String, int> _lastSavedPositionByVideo = {};
  final Set<String> _completedTracked = {};
  final Set<String> _likedShortIds = {};

  YoutubeVideo? get _currentVideo =>
      (_currentIndex >= 0 && _currentIndex < widget.shorts.length)
          ? widget.shorts[_currentIndex]
          : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RadioOverlayController.enterRadioScreen();

    // Enforce single-active-player rule and pause background network work.
    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    YoutubeService.pauseBackgroundSync();
    DirectVideoPlayerSession().closeIfActive(
      clearPairedAudio: true,
      resumeProbes: false,
    );
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    unawaited(AudioCoordinator().stopAll());

    _currentIndex = widget.initialIndex.clamp(
      0,
      widget.shorts.isEmpty ? 0 : widget.shorts.length - 1,
    );
    _pageController = PageController(initialPage: _currentIndex);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);

    final initialVideo = _currentVideo;
    if (initialVideo != null) {
      _tickNotifier.value = _ShortTick(videoId: initialVideo.id);
      _initSingleWebView(initialVideo.id);
    }

    _startOverlayTimer();
    _startProgressTracking();
    _markCurrentShortStarted();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    YoutubeService.setAppInBackground(
      state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.detached,
    );
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      unawaited(_persistCurrentShortProgress());
      _runJs('window.ytPause && window.ytPause();');
    }
  }

  void _initSingleWebView(String initialVideoId) {
    final controller =
        WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.black)
          ..addJavaScriptChannel(
            'ShortsBridge',
            onMessageReceived: _handleBridgeMessage,
          )
          ..setNavigationDelegate(
            NavigationDelegate(
              onWebResourceError: (err) {
                if (_disposed || err.isForMainFrame != true) return;
                if (mounted) {
                  setState(() => _hasError = true);
                }
              },
            ),
          );

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      unawaited(platform.setMediaPlaybackRequiresUserGesture(false));
    }

    _webController = controller;
    unawaited(
      controller.loadHtmlString(
        ShortsPlayerScreen.buildShortPlayerHtml(initialVideoId),
        baseUrl: 'https://www.youtube-nocookie.com/',
      ),
    );
  }

  void _handleBridgeMessage(JavaScriptMessage msg) {
    if (_disposed) return;
    try {
      final data = jsonDecode(msg.message);
      if (data is! Map) return;
      final type = data['type']?.toString() ?? '';
      final videoId = data['videoId']?.toString() ?? '';
      final currentId = _currentVideo?.id ?? '';
      if (videoId.isNotEmpty && currentId.isNotEmpty && videoId != currentId) {
        return;
      }

      if (type == 'error') {
        if (mounted) {
          setState(() => _hasError = true);
        }
        return;
      }

      final state = (data['state'] as num?)?.toInt() ?? -1;
      final pos = (data['currentTime'] as num?)?.toDouble() ?? 0.0;
      final dur = (data['duration'] as num?)?.toDouble() ?? 0.0;
      final isPlaying = state == 1;
      final isReady = type == 'ready' || state == 1 || state == 2 || state == 3;
      final prev = _tickNotifier.value;
      final hasFrame =
          (prev.videoId == currentId && prev.hasFrame) ||
          state == 1 ||
          pos > 0.05;

      if (type == 'ready') {
        _webReady = true;
      }

      _tickNotifier.value = _ShortTick(
        videoId: currentId,
        positionSeconds: pos.isFinite ? pos : prev.positionSeconds,
        durationSeconds: dur.isFinite && dur > 0 ? dur : prev.durationSeconds,
        isPlaying: isPlaying,
        isReady: isReady,
        hasFrame: hasFrame,
      );

      if (_hasError && (isPlaying || state == 2)) {
        if (mounted) {
          setState(() => _hasError = false);
        }
      }
    } catch (_) {}
  }

  void _runJs(String script) {
    if (_disposed || _webController == null) return;
    unawaited(_webController!.runJavaScript(script).catchError((_) {}));
  }

  Future<void> _markCurrentShortStarted() async {
    final video = _currentVideo;
    if (video == null) return;
    final channelKey =
        video.channelId.isNotEmpty ? video.channelId : video.channelTitle;

    await ChannelUsageService.markVideoStarted(
      channelId: channelKey,
      videoId: video.id,
    );
    await VideoHistoryService.markAsShown(video.id);
  }

  void _startProgressTracking() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_persistCurrentShortProgress());
    });
  }

  Future<void> _persistCurrentShortProgress() async {
    final video = _currentVideo;
    if (video == null) return;

    final tick = _tickNotifier.value;
    if (tick.videoId != video.id) return;

    final duration = tick.durationSeconds.round();
    final position = tick.positionSeconds.round();
    if (duration <= 0 || position <= 0) return;

    final lastPosition = _lastSavedPositionByVideo[video.id] ?? 0;
    final delta = position - lastPosition;

    if (delta > 0 && delta <= 8) {
      final channelKey =
          video.channelId.isNotEmpty ? video.channelId : video.channelTitle;
      await ChannelUsageService.addWatchTime(
        channelId: channelKey,
        watchedSeconds: delta,
      );
    }

    _lastSavedPositionByVideo[video.id] = position;

    await VideoHistoryService.saveProgressSnapshot(
      videoId: video.id,
      positionSeconds: position,
      durationSeconds: duration,
    );

    final progress = VideoHistoryService.getProgress(video.id);
    final isCompleted = progress >= 0.85;
    if (isCompleted && !_completedTracked.contains(video.id)) {
      _completedTracked.add(video.id);
      final channelKey =
          video.channelId.isNotEmpty ? video.channelId : video.channelTitle;
      await ChannelUsageService.markVideoCompleted(
        channelId: channelKey,
        videoId: video.id,
      );
      await VideoHistoryService.markAsWatched(video.id);
    }

    if (delta > 0 || isCompleted) {
      await UserInterestService.trackVideoWatch(
        videoId: video.id,
        channelId: video.channelId,
        channelTitle: video.channelTitle,
        videoTitle: video.title,
        description: video.description,
        watchedSeconds: delta > 0 ? delta : 0,
        totalSeconds: duration,
        completed: isCompleted,
      );
    }
  }

  void _toggleLike(YoutubeVideo video) {
    setState(() {
      if (_likedShortIds.contains(video.id)) {
        _likedShortIds.remove(video.id);
      } else {
        _likedShortIds.add(video.id);
      }
    });
  }

  Future<void> _copyShortLink(YoutubeVideo video) async {
    final url = 'https://www.youtube.com/shorts/${video.id}';
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم نسخ الرابط', style: GoogleFonts.cairo()),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showCommentsSheet(YoutubeVideo video) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF181818),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.55,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text(
                        'التعليقات',
                        style: GoogleFonts.cairo(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        video.commentCount != '0' ? video.commentCount : '0',
                        style: GoogleFonts.cairo(
                          color: Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Expanded(
                    child: Center(
                      child: Text(
                        'عرض التعليقات الكاملة يمكن ربطه لاحقاً\nحالياً هذه نافذة جاهزة للواجهة',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.cairo(
                          color: Colors.white70,
                          fontSize: 13,
                          height: 1.7,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showMoreSheet(YoutubeVideo video) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF181818),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.copy_rounded, color: Colors.white),
                  title: Text(
                    'نسخ الرابط',
                    style: GoogleFonts.cairo(color: Colors.white),
                  ),
                  onTap: () async {
                    Navigator.pop(context);
                    await _copyShortLink(video);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.open_in_new_rounded,
                    color: Colors.white,
                  ),
                  title: Text(
                    'فتح في يوتيوب',
                    style: GoogleFonts.cairo(color: Colors.white),
                  ),
                  onTap: () async {
                    Navigator.pop(context);
                    await _openYoutube(video);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.person_rounded, color: Colors.white),
                  title: Text(
                    'فتح القناة',
                    style: GoogleFonts.cairo(color: Colors.white),
                  ),
                  onTap: () async {
                    Navigator.pop(context);
                    await _openChannel(video);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _onPageChanged(int index) async {
    await _persistCurrentShortProgress();
    if (_disposed) return;

    _currentIndex = index;
    _hasError = false;
    final video = _currentVideo;
    if (video != null) {
      _tickNotifier.value = _ShortTick(
        videoId: video.id,
        isReady: _webReady,
      );
      if (_webController == null) {
        _initSingleWebView(video.id);
      } else {
        _runJs(
          'window.ytLoadVideo && window.ytLoadVideo(${jsonEncode(video.id)});',
        );
      }
    }

    _showOverlayTemporarily();
    unawaited(_markCurrentShortStarted());
    if (mounted) setState(() {});
  }

  void _toggleOverlay() {
    setState(() => _showOverlay = !_showOverlay);
    if (_showOverlay) {
      _startOverlayTimer();
    } else {
      _overlayTimer?.cancel();
    }
  }

  void _showOverlayTemporarily() {
    if (!mounted) return;
    setState(() => _showOverlay = true);
    _startOverlayTimer();
  }

  void _startOverlayTimer() {
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _showOverlay = false);
      }
    });
  }

  void _togglePlayPause() {
    final tick = _tickNotifier.value;
    if (tick.isPlaying) {
      _runJs('window.ytPause && window.ytPause();');
    } else {
      _runJs('window.ytPlay && window.ytPlay();');
    }
    _showOverlayTemporarily();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    RadioOverlayController.exitRadioScreen();
    unawaited(_persistCurrentShortProgress());
    _progressTimer?.cancel();
    _overlayTimer?.cancel();

    final controller = _webController;
    _webController = null;
    if (controller != null) {
      unawaited(controller.runJavaScript('window.ytPause && window.ytPause();').catchError((_) {}));
      unawaited(controller.loadHtmlString(_blankHtml).catchError((_) {}));
    }

    _tickNotifier.dispose();
    _pageController.dispose();

    if (!AudioCoordinator().hasActivePlayer &&
        !DirectVideoPlayerSession().isActive &&
        YouTubePlayerSession().isHidden) {
      DurationCacheService().resumeBackgroundProbes();
      RecitationCategoriesData.resumeBackgroundSync();
      ChannelsPrefetchService.resumeAfterMedia();
      VideoSizeService().resumeAfterMedia();
      YoutubeService.resumeBackgroundSync();
    }

    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: const [SystemUiOverlay.top, SystemUiOverlay.bottom],
    );

    super.dispose();
  }

  Future<void> _openYoutube(YoutubeVideo video) async {
    final url = Uri.parse('https://www.youtube.com/shorts/${video.id}');
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _openChannel(YoutubeVideo video) async {
    if (video.channelId.isEmpty) return;
    final url = Uri.parse('https://www.youtube.com/channel/${video.channelId}');
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Single persistent WebView behind the PageView (never recreated on swipe).
            if (_webController != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: WebViewWidget(controller: _webController!),
                ),
              ),

            PageView.builder(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              itemCount: widget.shorts.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (context, index) {
                final video = widget.shorts[index];
                final isCurrent = index == _currentIndex;

                return _ShortPage(
                  video: video,
                  tickNotifier: _tickNotifier,
                  isCurrent: isCurrent,
                  hasError: isCurrent && _hasError,
                  currentIndex: index + 1,
                  totalCount: widget.shorts.length,
                  showOverlay: _showOverlay,
                  isLiked: _likedShortIds.contains(video.id),
                  onBack: () => Navigator.pop(context),
                  onOpenYoutube: () => _openYoutube(video),
                  onOpenChannel: () => _openChannel(video),
                  onTapScreen: _toggleOverlay,
                  onTogglePlayPause: _togglePlayPause,
                  onLike: () => _toggleLike(video),
                  onComments: () => _showCommentsSheet(video),
                  onShare: () {
                    ShareService.showShareOptions(
                      context: context,
                      video: video,
                      isDark: true,
                    );
                  },
                  onMore: () => _showMoreSheet(video),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortPage extends StatelessWidget {
  final YoutubeVideo video;
  final ValueNotifier<_ShortTick> tickNotifier;
  final bool isCurrent;
  final bool hasError;
  final int currentIndex;
  final int totalCount;
  final bool showOverlay;
  final VoidCallback onBack;
  final VoidCallback onOpenYoutube;
  final VoidCallback onOpenChannel;
  final VoidCallback onTapScreen;
  final VoidCallback onTogglePlayPause;
  final bool isLiked;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onShare;
  final VoidCallback onMore;

  const _ShortPage({
    required this.video,
    required this.tickNotifier,
    required this.isCurrent,
    required this.hasError,
    required this.currentIndex,
    required this.totalCount,
    required this.showOverlay,
    required this.onBack,
    required this.onOpenYoutube,
    required this.onOpenChannel,
    required this.onTapScreen,
    required this.onTogglePlayPause,
    required this.isLiked,
    required this.onLike,
    required this.onComments,
    required this.onShare,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final safeTop = MediaQuery.of(context).padding.top;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    final thumbUrl =
        video.thumbnail.isNotEmpty
            ? video.thumbnail
            : 'https://i.ytimg.com/vi/${video.id}/hqdefault.jpg';

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTapScreen,
      onDoubleTap: onTogglePlayPause,
      child: ValueListenableBuilder<_ShortTick>(
        valueListenable: tickNotifier,
        builder: (context, tick, _) {
          final isThisTick = tick.videoId == video.id;
          final showVideoSurface = isCurrent && isThisTick && tick.hasFrame && !hasError;
          final progress = isThisTick ? tick.progress : 0.0;
          final isPlaying = isCurrent && isThisTick && tick.isPlaying;

          return Stack(
            children: [
              // Thumbnail covers inactive pages AND active page until first video frame arrives.
              if (!showVideoSurface)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CachedImageWidget(
                          imageUrl: thumbUrl,
                          fit: BoxFit.cover,
                        ),
                        if (isCurrent && !hasError)
                          const Center(
                            child: CircularProgressIndicator(
                              color: Colors.white,
                            ),
                          ),
                        if (hasError)
                          Center(
                            child: Container(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 28,
                              ),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: Colors.white,
                                    size: 36,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'تعذّر تشغيل هذا المقطع داخل التطبيق',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.cairo(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  ElevatedButton.icon(
                                    onPressed: onOpenYoutube,
                                    icon: const Icon(Icons.open_in_new_rounded),
                                    label: Text(
                                      'فتح في يوتيوب',
                                      style: GoogleFonts.cairo(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // overlay gradient
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(
                            alpha: showOverlay ? 0.30 : 0.12,
                          ),
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black.withValues(
                            alpha: showOverlay ? 0.78 : 0.45,
                          ),
                        ],
                        stops: const [0.0, 0.16, 0.54, 1.0],
                      ),
                    ),
                  ),
                ),
              ),

              // play icon in center
              AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity:
                    showOverlay && showVideoSurface && !isPlaying ? 1 : 0,
                child: Center(
                  child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 54,
                    ),
                  ),
                ),
              ),

              // top progress bars
              Positioned(
                top: safeTop + 8,
                left: 10,
                right: 10,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: Column(
                    children: [
                      Row(
                        children: List.generate(
                          totalCount > 8 ? 8 : totalCount,
                          (i) {
                            final normalizedIndex =
                                totalCount > 8
                                    ? (i == 7
                                        ? currentIndex == totalCount
                                            ? totalCount
                                            : -1
                                        : i + 1)
                                    : i + 1;
                            final active = normalizedIndex == currentIndex;
                            return Expanded(
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                height: 3,
                                decoration: BoxDecoration(
                                  color:
                                      active
                                          ? Colors.white
                                          : Colors.white.withValues(
                                            alpha: 0.23,
                                          ),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 2.8,
                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // top buttons
              Positioned(
                top: safeTop + 22,
                right: 12,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: _circleBtn(Icons.arrow_back_ios_new_rounded, onBack),
                ),
              ),
              Positioned(
                top: safeTop + 22,
                left: 12,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: _circleBtn(Icons.open_in_new_rounded, onOpenYoutube),
                ),
              ),

              // index badge
              Positioned(
                top: safeTop + 74,
                left: 14,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      '$currentIndex / $totalCount',
                      style: GoogleFonts.cairo(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),

              // side actions
              Positioned(
                right: 12,
                bottom: safeBottom + 88,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: Column(
                    children: [
                      _sideAction(
                        icon: Icons.thumb_up_alt_rounded,
                        label:
                            video.likeCount != '0'
                                ? YoutubeService.formatCount(video.likeCount)
                                : '',
                        onTap: onLike,
                        active: isLiked,
                      ),
                      const SizedBox(height: 18),
                      _sideAction(
                        icon: Icons.comment_rounded,
                        label:
                            video.commentCount != '0'
                                ? YoutubeService.formatCount(video.commentCount)
                                : '',
                        onTap: onComments,
                      ),
                      const SizedBox(height: 18),
                      _sideAction(
                        icon: Icons.share_rounded,
                        label: 'مشاركة',
                        onTap: onShare,
                      ),
                      const SizedBox(height: 18),
                      _sideAction(
                        icon: Icons.more_horiz_rounded,
                        label: '',
                        onTap: onMore,
                      ),
                    ],
                  ),
                ),
              ),

              // bottom text area
              Positioned(
                left: 14,
                right: 72,
                bottom: safeBottom + 16,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: showOverlay ? 1 : 0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: onOpenChannel,
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.2),
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  video.channelTitle.isNotEmpty
                                      ? video.channelTitle[0]
                                      : '؟',
                                  style: GoogleFonts.cairo(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                video.channelTitle,
                                style: GoogleFonts.cairo(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.18),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Text(
                                'اشتراك',
                                style: GoogleFonts.cairo(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        video.title,
                        style: GoogleFonts.cairo(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.4,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (video.viewCount.isNotEmpty &&
                              video.viewCount != '0')
                            Flexible(
                              child: Text(
                                '${YoutubeService.formatViews(video.viewCount)} مشاهدة',
                                style: GoogleFonts.cairo(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.music_note_rounded,
                              color: Colors.white,
                              size: 15,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                video.channelTitle.isNotEmpty
                                    ? '${video.channelTitle} • الصوت الأصلي'
                                    : 'الصوت الأصلي',
                                style: GoogleFonts.cairo(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _circleBtn(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.46),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    );
  }

  Widget _sideAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color:
                  active
                      ? const Color(0xFFFF0000)
                      : Colors.black.withValues(alpha: 0.42),
              shape: BoxShape.circle,
              border: Border.all(
                color:
                    active
                        ? const Color(0xFFFF0000)
                        : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 23),
          ),
          if (label.isNotEmpty) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 56),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: GoogleFonts.cairo(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
