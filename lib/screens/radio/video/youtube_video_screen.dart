import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import '../services/audio_coordinator.dart';

/// مشغل يوتيوب محلي داخل صفحة مستقلة.
/// لا ينقل المتحكم إلى مشغل عام ولا يمرر رابط يوتيوب إلى just_audio.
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

  @override
  State<YoutubeVideoScreen> createState() => _YoutubeVideoScreenState();
}

class _YoutubeVideoScreenState extends State<YoutubeVideoScreen>
    with WidgetsBindingObserver {
  YoutubePlayerController? _controller;
  String? _error;
  bool _wasFullScreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(AudioCoordinator().stopAll());
    unawaited(WakelockPlus.enable());

    final id = YoutubePlayer.convertUrlToId(widget.url);
    if (id == null || id.isEmpty) {
      _error = 'invalid';
      return;
    }
    _controller = YoutubePlayerController(
      initialVideoId: id,
      flags: const YoutubePlayerFlags(
        autoPlay: true,
        mute: false,
        enableCaption: true,
        forceHD: false,
      ),
    )..addListener(_syncFullscreenState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _controller?.pause();
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      if (_controller?.value.isPlaying == true) {
        unawaited(WakelockPlus.enable());
      }
    }
  }

  void _syncFullscreenState() {
    final isFullScreen = _controller?.value.isFullScreen ?? false;
    if (isFullScreen == _wasFullScreen) return;
    _wasFullScreen = isFullScreen;
    if (isFullScreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      _restorePortraitMode();
    }
    if (mounted) setState(() {});
  }

  void _restorePortraitMode() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(WakelockPlus.disable());
    _controller?.removeListener(_syncFullscreenState);
    _controller?.dispose();
    _restorePortraitMode();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : const Color(0xFF17171A);
    final muted = isDark ? Colors.white60 : const Color(0xFF64646D);

    if (_error != null || _controller == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            context.tr.radioYoutubePlayerTitle,
            style: GoogleFonts.cairo(fontSize: 17),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.tr.radioYoutubeInvalidUrl,
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(color: muted),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !(_controller?.value.isFullScreen ?? false),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && (_controller?.value.isFullScreen ?? false)) {
          _controller?.toggleFullScreenMode();
        }
      },
      child: YoutubePlayerBuilder(
        player: YoutubePlayer(
          controller: _controller!,
          showVideoProgressIndicator: true,
          progressIndicatorColor: widget.primary,
          progressColors: ProgressBarColors(
            playedColor: widget.primary,
            handleColor: widget.primary,
          ),
        ),
        builder: (context, player) {
          return Scaffold(
            appBar: AppBar(
              title: Text(
                context.tr.radioYoutubePlayerTitle,
                style: GoogleFonts.cairo(fontSize: 17),
              ),
            ),
            body: ListView(
              children: [
                player,
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: GoogleFonts.cairo(
                          color: foreground,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.subtitle,
                        style: GoogleFonts.cairo(color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
