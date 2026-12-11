// lib/screens/radio/video/video_player_screen.dart

import 'dart:async';
import 'dart:io';
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../data/recitation_categories_data.dart';
import '../services/audio_coordinator.dart';
import '../widgets/global_radio_mini_bar.dart';
import 'services/video_download_service.dart';

class VideoPlayerScreen extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;

  const VideoPlayerScreen({
    super.key,
    required this.item,
    required this.primary,
  });

  /// التحقق مما إذا كان رابط الفيديو يشير لملف محلي مباشر أو له نسخة محمّلة محلياً
  @visibleForTesting
  static String? resolveLocalVideoPath(
    String url, {
    String? downloadedLocalPath,
    bool Function(String path)? fileExists,
  }) {
    final exists = fileExists ?? (p) => File(p).existsSync();
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final isHttp =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    if (!isHttp && exists(trimmed)) {
      return trimmed;
    }
    if (downloadedLocalPath != null &&
        downloadedLocalPath.isNotEmpty &&
        exists(downloadedLocalPath)) {
      return downloadedLocalPath;
    }
    return null;
  }

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen>
    with WidgetsBindingObserver {
  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _initialized = false;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);
    unawaited(AudioCoordinator().stopAll());
    unawaited(WakelockPlus.enable());
    _initVideo();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      try {
        _videoController?.pause();
      } catch (_) {}
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      if (_videoController?.value.isPlaying == true) {
        unawaited(WakelockPlus.enable());
      }
    }
  }

  Future<void> _initVideo() async {
    final url = widget.item.videoUrl;
    if (url == null || url.isEmpty) {
      if (mounted) setState(() => _hasError = true);
      return;
    }

    VideoPlayerController? controller;
    try {
      final isHttp = url.startsWith('http://') || url.startsWith('https://');
      if (!isHttp) {
        final directLocalPath = VideoPlayerScreen.resolveLocalVideoPath(url);
        if (directLocalPath == null) {
          throw FileSystemException('Local video file not found', url);
        }
        controller = VideoPlayerController.file(File(directLocalPath));
      } else {
        final videoId = VideoDownloadService.videoIdFromUrl(url);
        final downloadedPath = VideoDownloadService().getLocalPath(videoId);
        final resolvedLocalPath = VideoPlayerScreen.resolveLocalVideoPath(
          url,
          downloadedLocalPath: downloadedPath,
        );

        if (resolvedLocalPath != null) {
          controller = VideoPlayerController.file(File(resolvedLocalPath));
        } else {
          controller = VideoPlayerController.networkUrl(
            Uri.parse(url),
            httpHeaders: {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/91.0.4472.120 Mobile Safari/537.36',
              'Accept': '*/*',
              'Accept-Encoding': 'identity',
              'Connection': 'keep-alive',
            },
          );
        }
      }

      _videoController = controller;
      await controller.initialize().timeout(const Duration(seconds: 20));

      if (!mounted) {
        await controller.dispose();
        if (identical(_videoController, controller)) {
          _videoController = null;
        }
        return;
      }

      _chewieController = ChewieController(
        videoPlayerController: controller,
        autoPlay: true,
        looping: false,
        autoInitialize: false,
        allowFullScreen: true,
        allowMuting: true,
        showControls: true,
        materialProgressColors: ChewieProgressColors(
          playedColor: widget.primary,
          handleColor: widget.primary,
          backgroundColor: Colors.white24,
          bufferedColor: widget.primary.withValues(alpha: 0.3),
        ),
        placeholder: Container(color: Colors.black),
        errorBuilder: (_, errorMessage) => _buildError(),
      );

      setState(() => _initialized = true);
    } catch (e) {
      debugPrint('❌ Video error: $e');
      if (controller != null) {
        try {
          await controller.dispose();
        } catch (_) {}
        if (identical(_videoController, controller)) {
          _videoController = null;
        }
      }
      if (mounted) setState(() => _hasError = true);
    }
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);
    _chewieController?.dispose();
    _chewieController = null;
    _videoController?.dispose();
    _videoController = null;
    unawaited(WakelockPlus.disable());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_initialized && _chewieController != null)
            Chewie(controller: _chewieController!)
          else if (_hasError)
            _buildError()
          else
            _buildLoading(),

          // زر الرجوع + العنوان
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(context).padding.top + 8,
                16,
                12,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent],
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.item.title,
                          style: GoogleFonts.cairo(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (widget.item.subtitle.isNotEmpty)
                          Text(
                            widget.item.subtitle,
                            style: GoogleFonts.cairo(
                              fontSize: 11,
                              color: Colors.white60,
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
      ),
    );
  }

  Widget _buildLoading() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: widget.primary),
          const SizedBox(height: 16),
          Text(
            context.tr.radioVideoLoading,
            style: GoogleFonts.cairo(color: Colors.white70, fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.red, size: 48),
          const SizedBox(height: 12),
          Text(
            context.tr.radioVideoLoadFailed,
            style: GoogleFonts.cairo(color: Colors.white70, fontSize: 16),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () async {
              setState(() {
                _hasError = false;
                _initialized = false;
              });
              _chewieController?.dispose();
              _chewieController = null;
              await _videoController?.dispose();
              _videoController = null;
              _initVideo();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: widget.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                context.tr.radioRetry,
                style: GoogleFonts.cairo(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}