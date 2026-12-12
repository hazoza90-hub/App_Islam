// lib/screens/radio/video/video_player_screen.dart

import 'dart:async';
import 'dart:io';
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../data/recitation_categories_data.dart';
import '../services/audio_coordinator.dart';
import '../widgets/global_radio_mini_bar.dart';
import 'services/local_streaming_proxy.dart';
import 'services/video_cache_manager.dart';
import 'services/video_download_service.dart';
import 'services/youtube_player_session.dart';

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
  String? _activeNetworkUrl;
  bool _initialized = false;
  bool _hasError = false;
  bool _isRetrying = false;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);
    unawaited(AudioCoordinator().stopAll());
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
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

    final isHttp = url.startsWith('http://') || url.startsWith('https://');
    String? resolvedLocalPath;
    if (!isHttp) {
      resolvedLocalPath = VideoPlayerScreen.resolveLocalVideoPath(url);
      if (resolvedLocalPath == null) {
        if (mounted) setState(() => _hasError = true);
        return;
      }
    } else {
      final videoId = VideoDownloadService.videoIdFromUrl(url);
      final downloadedPath = VideoDownloadService().getLocalPath(videoId);
      resolvedLocalPath = VideoPlayerScreen.resolveLocalVideoPath(
        url,
        downloadedLocalPath: downloadedPath,
      );
    }

    final useNetwork = resolvedLocalPath == null;
    if (useNetwork) {
      // ضمان عدم وجود أي مشغل شبكي آخر يقتسم الباندويث
      VideoCacheManager().disposeNetworkControllers();
      _activeNetworkUrl = url;
    } else {
      _activeNetworkUrl = null;
    }

    final timeout =
        useNetwork ? const Duration(seconds: 35) : const Duration(seconds: 20);
    final maxAttempts = useNetwork ? 2 : 1;

    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      if (!mounted) return;
      if (attempt > 0 && mounted) {
        setState(() => _isRetrying = true);
      }

      VideoPlayerController? controller;
      try {
        if (resolvedLocalPath != null) {
          controller = VideoPlayerController.file(File(resolvedLocalPath));
        } else {
          Uri playUri = Uri.parse(url);
          try {
            playUri = await LocalRangeStreamingProxy().getProxyUri(url);
          } catch (e) {
            debugPrint('⚠️ VideoPlayerScreen proxy fallback: $e');
          }
          controller = VideoPlayerController.networkUrl(
            playUri,
            httpHeaders: const {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
              'Accept': '*/*',
              'Accept-Encoding': 'identity',
              'Connection': 'keep-alive',
            },
          );
        }

        _videoController = controller;
        await controller.initialize().timeout(timeout);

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

        setState(() {
          _initialized = true;
          _isRetrying = false;
          _hasError = false;
        });
        return;
      } catch (e) {
        debugPrint('❌ Video error (attempt ${attempt + 1}): $e');
        if (controller != null) {
          try {
            await controller.dispose();
          } catch (_) {}
          if (identical(_videoController, controller)) {
            _videoController = null;
          }
        }
        if (attempt + 1 < maxAttempts) {
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
        if (mounted) {
          setState(() {
            _hasError = true;
            _isRetrying = false;
          });
        }
      }
    }
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);
    if (_activeNetworkUrl != null) {
      unawaited(LocalRangeStreamingProxy().cancelStream(_activeNetworkUrl!));
    }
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
    final url = widget.item.videoUrl ?? '';
    final isNetwork = url.startsWith('http://') || url.startsWith('https://');
    final vidId = VideoDownloadService.videoIdFromUrl(url);

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: widget.primary),
            const SizedBox(height: 16),
            Text(
              _isRetrying
                  ? context.tr.radioReconnectingVideoServer
                  : context.tr.radioConnectingVideoServer,
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(color: Colors.white70, fontSize: 14),
            ),
            if (isNetwork) ...[
              const SizedBox(height: 16),
              Consumer<VideoDownloadService>(
                builder: (_, dl, __) {
                  final st = dl.getStatus(vidId);
                  final pr = dl.getProgress(vidId);
                  if (st == VideoDownloadStatus.downloading) {
                    return Text(
                      context.tr.radioDownloadingPercent((pr * 100).toInt()),
                      style: GoogleFonts.cairo(
                        color: Colors.orange,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  }
                  if (st == VideoDownloadStatus.downloaded) {
                    return const SizedBox.shrink();
                  }
                  return OutlinedButton.icon(
                    onPressed: () {
                      dl.downloadVideo(
                        videoUrl: url,
                        title: widget.item.title,
                      );
                    },
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: Text(
                      context.tr.radioDownloadForSmoothPlayback,
                      style: GoogleFonts.cairo(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    final url = widget.item.videoUrl ?? '';
    final isNetwork = url.startsWith('http://') || url.startsWith('https://');
    final vidId = VideoDownloadService.videoIdFromUrl(url);

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 12),
            Text(
              context.tr.radioVideoLoadFailed,
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(color: Colors.white70, fontSize: 16),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () async {
                    setState(() {
                      _hasError = false;
                      _initialized = false;
                      _isRetrying = false;
                    });
                    _chewieController?.dispose();
                    _chewieController = null;
                    await _videoController?.dispose();
                    _videoController = null;
                    _initVideo();
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(
                    context.tr.radioRetry,
                    style: GoogleFonts.cairo(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: widget.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                if (isNetwork)
                  Consumer<VideoDownloadService>(
                    builder: (_, dl, __) {
                      final st = dl.getStatus(vidId);
                      final pr = dl.getProgress(vidId);
                      if (st == VideoDownloadStatus.downloading) {
                        return OutlinedButton.icon(
                          onPressed: () => dl.cancelDownload(vidId),
                          icon: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              value: pr > 0 ? pr : null,
                              strokeWidth: 2,
                              color: Colors.orange,
                            ),
                          ),
                          label: Text(
                            '${(pr * 100).toInt()}%',
                            style: GoogleFonts.cairo(
                              color: Colors.orange,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.orange),
                          ),
                        );
                      }
                      if (st == VideoDownloadStatus.downloaded) {
                        return ElevatedButton.icon(
                          onPressed: () {
                            setState(() {
                              _hasError = false;
                              _initialized = false;
                            });
                            _initVideo();
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: Text(
                            context.tr.radioDownloadedTag,
                            style: GoogleFonts.cairo(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                          ),
                        );
                      }
                      return OutlinedButton.icon(
                        onPressed: () {
                          dl.downloadVideo(
                            videoUrl: url,
                            title: widget.item.title,
                          );
                        },
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          context.tr.radioDownloadForSmoothPlayback,
                          style: GoogleFonts.cairo(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white30),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}