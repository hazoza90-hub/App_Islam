import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../services/audio_coordinator.dart';
import '../widgets/global_radio_mini_bar.dart';

/// مشغل يوتيوب سينمائي مستقر مبني على WebView (متوافق مع Android 16 / HyperOS).
class YoutubeVideoScreen extends StatefulWidget {
  final String url;
  final String title;
  final String subtitle;
  final Color primary;

  const YoutubeVideoScreen({
    super.key,
    required this.url,
    required this.title,
    required this.subtitle,
    required this.primary,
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
      } else if (host.contains('youtube.com') || host.contains('youtube-nocookie.com')) {
        final v = uri.queryParameters['v']?.trim();
        if (v != null && _isValidVideoId(v)) return v;

        final segments = uri.pathSegments;
        for (int i = 0; i < segments.length - 1; i++) {
          final seg = segments[i].toLowerCase();
          if (seg == 'shorts' || seg == 'live' || seg == 'embed' || seg == 'v') {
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
  static const Color _bgDark = Color(0xFF0B0E14);

  WebViewController? _controller;
  String? _videoId;
  bool _isLoading = true;
  bool _hasError = false;
  bool _isFullscreen = false;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initPlayer());
  }

  Future<void> _initPlayer() async {
    await AudioCoordinator().stopAll();
    if (!mounted) return;
    unawaited(WakelockPlus.enable());

    final id = YoutubeVideoScreen.extractYouTubeVideoId(widget.url);
    if (id == null || id.isEmpty) {
      setState(() {
        _videoId = null;
        _hasError = true;
        _isLoading = false;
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
          ..setBackgroundColor(_bgDark)
          ..setNavigationDelegate(
            NavigationDelegate(
              onPageStarted: (_) {
                if (!mounted) return;
                setState(() {
                  _isLoading = true;
                  _hasError = false;
                });
              },
              onPageFinished: (_) {
                if (!mounted) return;
                setState(() => _isLoading = false);
              },
              onWebResourceError: (error) {
                if (error.isForMainFrame == false) return;
                if (!mounted) return;
                setState(() {
                  _hasError = true;
                  _isLoading = false;
                });
              },
            ),
          );

    final platformController = controller.platform;
    if (platformController is AndroidWebViewController) {
      unawaited(platformController.setMediaPlaybackRequiresUserGesture(false));
    }

    final embedUrl =
        'https://www.youtube-nocookie.com/embed/$videoId'
        '?autoplay=1&playsinline=1&rel=0&modestbranding=1&fs=0&enablejsapi=1&origin=https://www.youtube-nocookie.com';

    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background: #0B0E14; overflow: hidden; }
    iframe { width: 100%; height: 100%; border: 0; display: block; }
  </style>
</head>
<body>
  <iframe
    src="$embedUrl"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
    allowfullscreen>
  </iframe>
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
        _isLoading = true;
        _hasError = false;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_controller?.runJavaScript(
        "var f = document.querySelector('iframe'); if(f) f.contentWindow.postMessage('{\"event\":\"command\",\"func\":\"pauseVideo\",\"args\":\"\"}', '*');",
      ));
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      if (!_hasError && _videoId != null) {
        unawaited(WakelockPlus.enable());
      }
    }
  }

  void _toggleFullscreen() {
    setState(() => _isFullscreen = !_isFullscreen);
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      _restorePortraitMode();
    }
  }

  void _restorePortraitMode() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  }

  Future<void> _openInYouTubeApp() async {
    final watchUrl =
        _videoId != null
            ? 'https://www.youtube.com/watch?v=$_videoId'
            : widget.url;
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

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(
      _controller?.loadHtmlString('<html><body style="background:#0B0E14"></body></html>'),
    );
    unawaited(WakelockPlus.disable());
    _restorePortraitMode();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safeTop = MediaQuery.of(context).padding.top;

    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          _toggleFullscreen();
        }
      },
      child: Scaffold(
        backgroundColor: _bgDark,
        body: Column(
          children: [
            if (!_isFullscreen)
              _buildTopBar(context, safeTop)
            else
              _buildFullscreenHeader(context),
            Expanded(
              child:
                  _isFullscreen
                      ? _buildPlayerViewport(context, expand: true)
                      : Column(
                        children: [
                          _buildPlayerViewport(context, expand: false),
                          Expanded(child: _buildDetailsSection(context)),
                        ],
                      ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, double safeTop) {
    return Container(
      padding: EdgeInsets.fromLTRB(14, safeTop + 8, 14, 10),
      color: _bgDark,
      child: Row(
        children: [
          _circleAction(
            icon: Icons.arrow_back_ios_new_rounded,
            onTap: () => Navigator.pop(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.tr.radioYoutubePlayerTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.cairo(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          _circleAction(
            icon:
                _isFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
            onTap: _videoId != null ? _toggleFullscreen : () {},
          ),
        ],
      ),
    );
  }

  Widget _buildFullscreenHeader(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          children: [
            _circleAction(
              icon: Icons.fullscreen_exit_rounded,
              onTap: _toggleFullscreen,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.cairo(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayerViewport(BuildContext context, {required bool expand}) {
    final content = Stack(
      fit: StackFit.expand,
      children: [
        if (_hasError || _videoId == null)
          _buildErrorView(context)
        else if (_controller != null)
          WebViewWidget(controller: _controller!),
        if (_isLoading && !_hasError)
          Container(
            color: _bgDark,
            child: Center(
              child: CircularProgressIndicator(
                color: widget.primary,
                strokeWidth: 2.5,
              ),
            ),
          ),
      ],
    );

    if (expand) return content;

    return Container(
      color: Colors.black,
      child: AspectRatio(aspectRatio: 16 / 9, child: content),
    );
  }

  Widget _buildErrorView(BuildContext context) {
    return Container(
      color: _bgDark,
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.ondemand_video_rounded,
              color: Colors.redAccent,
              size: 42,
            ),
            const SizedBox(height: 10),
            Text(
              _videoId == null
                  ? context.tr.radioYoutubeInvalidUrl
                  : context.tr.radioVideoLoadFailed,
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (_videoId != null)
                  ElevatedButton.icon(
                    onPressed: () => _setupWebView(_videoId!),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(
                      context.tr.radioRetry,
                      style: GoogleFonts.cairo(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: widget.primary,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed: _openInYouTubeApp,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(
                    context.tr.radioOpenInYoutube,
                    style: GoogleFonts.cairo(fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFF0000),
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailsSection(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: GoogleFonts.cairo(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              height: 1.35,
            ),
          ),
          if (widget.subtitle.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              widget.subtitle,
              style: GoogleFonts.cairo(
                color: Colors.white60,
                fontSize: 13,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _openInYouTubeApp,
              icon: const Icon(Icons.play_circle_filled_rounded, size: 22),
              label: Text(
                context.tr.radioOpenInYoutube,
                style: GoogleFonts.cairo(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF0000),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _circleAction({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: Icon(icon, color: Colors.white, size: 18),
      ),
    );
  }
}
