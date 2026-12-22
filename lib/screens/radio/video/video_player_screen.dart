// lib/screens/radio/video/video_player_screen.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../channels/services/channels_prefetch_service.dart';
import '../data/recitation_categories_data.dart';
import '../services/audio_coordinator.dart';
import '../widgets/global_radio_mini_bar.dart';
import '../widgets_recitations_screen/services/duration_cache_service.dart';
import 'services/direct_video_player_session.dart';
import 'services/playback_position_service.dart';
import 'services/smart_video_controller.dart';
import 'services/video_cache_manager.dart';
import 'services/video_download_service.dart';
import 'services/video_size_service.dart';
import 'services/youtube_player_session.dart';

class VideoPlayerScreen extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;
  final SmartVideoController? initialController;

  const VideoPlayerScreen({
    super.key,
    required this.item,
    required this.primary,
    this.initialController,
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
  static const List<double> _speedOptions = [0.75, 1.0, 1.25, 1.5, 2.0];

  SmartVideoController? _controller;
  bool _initialized = false;
  bool _hasError = false;
  bool _isRetrying = false;
  bool _disposed = false;
  bool _showControls = true;
  bool _isFullscreen = false;
  bool _isSpeedMenuOpen = false;
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0.0;
  bool _transferredToMiniPlayer = false;
  String? _seekFeedbackLabel;
  String? _lastErrorDetail;

  Timer? _hideControlsTimer;
  Timer? _seekFeedbackTimer;
  String? _playKey;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);
    if (AudioCoordinator().hasActivePlayer) {
      unawaited(AudioCoordinator().stopAll());
    }
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    unawaited(WakelockPlus.enable().catchError((_) {}));

    final adopted = widget.initialController;
    if (adopted != null && !adopted.isDisposed) {
      _controller = adopted;
      final rawUrl = widget.item.videoUrl ?? '';
      final videoId = VideoDownloadService.videoIdFromUrl(rawUrl);
      final downloadedPath =
          rawUrl.isNotEmpty
              ? VideoDownloadService().getLocalPath(videoId)
              : null;
      _playKey =
          VideoPlayerScreen.resolveLocalVideoPath(
            rawUrl,
            downloadedLocalPath: downloadedPath,
          ) ??
          rawUrl;
      _initialized = adopted.value.isInitialized;
      _showControls = true;
      _startAutoHideTimer();
    } else {
      DirectVideoPlayerSession().closeIfActive(
        clearPairedAudio: true,
        resumeProbes: false,
      );
      unawaited(_initVideo());
    }
  }

  void _minimizeAndPop() {
    if (_isFullscreen) {
      _toggleFullscreen();
      return;
    }
    final c = _controller;
    if (_initialized && c != null && !c.isDisposed) {
      _saveCurrentPosition();
      _transferredToMiniPlayer = true;
      _controller = null;
      final rawUrl = widget.item.videoUrl ?? '';
      final isLocal =
          _playKey != null && rawUrl.isNotEmpty && _playKey != rawUrl;
      DirectVideoPlayerSession().minimizeFromVideoPlayer(
        controller: c,
        item: widget.item,
        primary: widget.primary,
        isLocal: isLocal,
      );
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused) {
      _saveCurrentPosition();
      try {
        unawaited(_controller?.pause() ?? Future<void>.value());
      } catch (_) {}
      unawaited(WakelockPlus.disable().catchError((_) {}));
    } else if (state == AppLifecycleState.resumed) {
      if (_controller?.value.isPlaying == true) {
        unawaited(WakelockPlus.enable().catchError((_) {}));
      }
    }
  }

  void _saveCurrentPosition() {
    final key = _playKey;
    final c = _controller;
    if (key == null || key.isEmpty || c == null || c.isDisposed) return;
    final pos = c.value.position;
    if (pos.inSeconds > 0) {
      VideoCacheManager().savePosition(key, pos);
      PlaybackPositionService().savePosition(key, pos);
    }
  }

  Future<void> _initVideo() async {
    final url = widget.item.videoUrl;
    if (url == null || url.isEmpty) {
      if (mounted && !_disposed) {
        setState(() {
          _hasError = true;
          _lastErrorDetail = 'Empty video URL';
        });
      }
      return;
    }

    final isHttp = url.startsWith('http://') || url.startsWith('https://');
    String? resolvedLocalPath;
    if (!isHttp) {
      resolvedLocalPath = VideoPlayerScreen.resolveLocalVideoPath(url);
      if (resolvedLocalPath == null) {
        if (mounted && !_disposed) {
          setState(() {
            _hasError = true;
            _lastErrorDetail = 'Local video file not found';
          });
        }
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
    _playKey = resolvedLocalPath ?? url;

    if (useNetwork) {
      // ضمان عدم وجود أي مشغل شبكي آخر يقتسم الباندويث
      VideoCacheManager().disposeNetworkControllers();
    }

    final savedPos =
        VideoCacheManager().getSavedPosition(_playKey!) ??
        await PlaybackPositionService().getPositionAsync(_playKey!);
    if (_disposed || !mounted) return;

    final timeout =
        useNetwork
            ? VideoCacheManager.networkInitTimeout
            : VideoCacheManager.localInitTimeout;
    final maxAttempts = useNetwork ? 2 : 1;

    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      if (_disposed || !mounted) return;
      if (attempt > 0 && mounted && !_disposed) {
        setState(() => _isRetrying = true);
      }

      SmartVideoController? candidate;
      try {
        candidate =
            resolvedLocalPath != null
                ? SmartVideoController.file(
                  File(resolvedLocalPath),
                  initialPosition: savedPos.inSeconds > 3 ? savedPos : null,
                )
                : SmartVideoController.networkUrl(
                  Uri.parse(url),
                  initialPosition: savedPos.inSeconds > 3 ? savedPos : null,
                  httpHeaders: const {
                    'User-Agent':
                        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
                    'Accept': '*/*',
                    'Accept-Encoding': 'identity',
                    'Connection': 'keep-alive',
                  },
                );

        if (_disposed || !mounted) {
          unawaited(candidate.dispose());
          return;
        }

        _controller = candidate;
        await candidate.initialize().timeout(timeout);

        if (_disposed || !mounted) {
          if (identical(_controller, candidate)) {
            _controller = null;
          }
          unawaited(candidate.dispose());
          return;
        }

        await candidate.play();

        if (_disposed || !mounted) {
          if (identical(_controller, candidate)) {
            _controller = null;
          }
          unawaited(candidate.dispose());
          return;
        }

        setState(() {
          _initialized = true;
          _isRetrying = false;
          _hasError = false;
          _lastErrorDetail = null;
          _showControls = true;
        });
        _startAutoHideTimer();
        return;
      } catch (e) {
        debugPrint('❌ Video error (attempt ${attempt + 1}): $e');
        final candidateErr = candidate?.value.errorDescription ?? e.toString();
        if (candidate != null) {
          if (identical(_controller, candidate)) {
            _controller = null;
          }
          unawaited(candidate.dispose());
        }

        if (_disposed || !mounted) return;

        if (attempt + 1 < maxAttempts) {
          await Future.delayed(const Duration(milliseconds: 500));
          if (_disposed || !mounted) return;
          continue;
        }

        setState(() {
          _hasError = true;
          _isRetrying = false;
          _lastErrorDetail = candidateErr;
        });
      }
    }
  }

  void _startAutoHideTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (_disposed || !mounted) return;
      if (_controller?.value.isPlaying == true && !_isSpeedMenuOpen) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    if (_disposed || !mounted) return;
    setState(() {
      _showControls = !_showControls;
      if (!_showControls) {
        _isSpeedMenuOpen = false;
      }
    });
    if (_showControls) {
      _startAutoHideTimer();
    }
  }

  void _seekRelative(int secondsDelta) {
    final c = _controller;
    if (c == null || !_initialized) return;
    final durMs = c.value.duration.inMilliseconds;
    final targetMs = (c.value.position.inMilliseconds + secondsDelta * 1000)
        .clamp(0, durMs > 0 ? durMs : 0x7fffffff);
    unawaited(c.seekTo(Duration(milliseconds: targetMs)));

    _seekFeedbackTimer?.cancel();
    setState(() {
      _seekFeedbackLabel =
          secondsDelta >= 0 ? '+${secondsDelta}s' : '${secondsDelta}s';
    });
    _seekFeedbackTimer = Timer(const Duration(milliseconds: 700), () {
      if (!_disposed && mounted) {
        setState(() => _seekFeedbackLabel = null);
      }
    });
    _startAutoHideTimer();
  }

  void _toggleFullscreen() {
    final next = !_isFullscreen;
    setState(() => _isFullscreen = next);
    if (next) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    } else {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _startAutoHideTimer();
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mins:$secs';
    }
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _disposed = true;
    _hideControlsTimer?.cancel();
    _seekFeedbackTimer?.cancel();
    _saveCurrentPosition();

    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);

    final c = _controller;
    _controller = null;
    if (!_transferredToMiniPlayer && c != null && !c.isDisposed) {
      unawaited(c.dispose());
    }
    if (!_transferredToMiniPlayer &&
        !AudioCoordinator().hasActivePlayer &&
        !DirectVideoPlayerSession().isActive &&
        YouTubePlayerSession().isHidden) {
      DurationCacheService().resumeBackgroundProbes();
      RecitationCategoriesData.resumeBackgroundSync();
      ChannelsPrefetchService.resumeAfterMedia();
      VideoSizeService().resumeAfterMedia();
    }

    unawaited(WakelockPlus.disable().catchError((_) {}));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _minimizeAndPop();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_initialized && c != null)
              _buildPlayerSurface(c)
            else if (_hasError)
              _buildError(_lastErrorDetail)
            else
              _buildLoading(),

            if (_showControls || !_initialized || _hasError)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _buildTopHeader(context),
              ),

            if (_isSpeedMenuOpen && _initialized && c != null)
              ListenableBuilder(
                listenable: c,
                builder: (_, __) => _buildSpeedMenuOverlay(c, c.value),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayerSurface(SmartVideoController c) {
    final safeBottom = MediaQuery.of(context).padding.bottom;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Stable Texture subtree rebuilt only on size/rotation/error changes
        ListenableBuilder(
          listenable: c,
          builder: (_, __) {
            final v = c.value;
            if (v.hasError) {
              return _buildError(v.errorDescription ?? _lastErrorDetail);
            }
            return Center(
              child: AspectRatio(
                aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
                child: c.buildTextureWidget(),
              ),
            );
          },
        ),

        // Double-tap seek & tap controls layer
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

        // Always-visible buffering indicator even when controls are hidden
        ListenableBuilder(
          listenable: c,
          builder: (_, __) {
            if (!c.value.isBuffering || c.value.hasError || _showControls) {
              return const SizedBox.shrink();
            }
            return IgnorePointer(
              child: Center(
                child: Container(
                  key: const ValueKey('video_player_buffering_indicator'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: BoxShape.circle,
                  ),
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: widget.primary,
                  ),
                ),
              ),
            );
          },
        ),

        if (_seekFeedbackLabel != null)
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                _seekFeedbackLabel!,
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),

        if (_showControls)
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final val = c.value;
              if (val.hasError) return const SizedBox.shrink();
              final totalMs = val.duration.inMilliseconds.toDouble();
              final sliderMax = totalMs > 0 ? totalMs : 1.0;
              final sliderPos =
                  _isDraggingSlider
                      ? _dragSliderValue.clamp(0.0, sliderMax)
                      : val.position.inMilliseconds.toDouble().clamp(
                        0.0,
                        sliderMax,
                      );
              final sliderBuffered = val.bufferedEnd.inMilliseconds
                  .toDouble()
                  .clamp(0.0, sliderMax);

              return IgnorePointer(
                ignoring: false,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.55),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.78),
                      ],
                      stops: const [0.0, 0.25, 0.65, 1.0],
                    ),
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _CircleControlBtn(
                                icon: Icons.replay_10_rounded,
                                size: 46,
                                onTap: () => _seekRelative(-10),
                              ),
                              const SizedBox(width: 24),
                              GestureDetector(
                                onTap: () {
                                  if (val.isPlaying) {
                                    unawaited(c.pause());
                                  } else {
                                    unawaited(c.play());
                                  }
                                  _startAutoHideTimer();
                                },
                                child: Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: widget.primary.withValues(
                                      alpha: 0.92,
                                    ),
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.35,
                                        ),
                                        blurRadius: 12,
                                      ),
                                    ],
                                  ),
                                  child:
                                      val.isBuffering
                                          ? const Padding(
                                            padding: EdgeInsets.all(18),
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5,
                                              color: Colors.white,
                                            ),
                                          )
                                          : Icon(
                                            val.isPlaying
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            color: Colors.white,
                                            size: 36,
                                          ),
                                ),
                              ),
                              const SizedBox(width: 24),
                              _CircleControlBtn(
                                icon: Icons.forward_10_rounded,
                                size: 46,
                                onTap: () => _seekRelative(10),
                              ),
                            ],
                          ),
                        ),
                      ),

                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: safeBottom + 10,
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 24,
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 3.5,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 6,
                                    ),
                                    overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 12,
                                    ),
                                    activeTrackColor: widget.primary,
                                    secondaryActiveTrackColor: Colors.white70,
                                    inactiveTrackColor: Colors.white24,
                                    thumbColor: Colors.white,
                                  ),
                                  child: Slider(
                                    value: sliderPos,
                                    secondaryTrackValue: sliderBuffered,
                                    min: 0.0,
                                    max: sliderMax,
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
                                      unawaited(
                                        c.seekTo(
                                          Duration(milliseconds: v.toInt()),
                                        ),
                                      );
                                      _startAutoHideTimer();
                                    },
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  Text(
                                    '${_formatDuration(Duration(milliseconds: sliderPos.toInt()))} / ${_formatDuration(val.duration)}',
                                    style: GoogleFonts.poppins(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const Spacer(),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      unawaited(
                                        c.setVolume(val.volume > 0 ? 0.0 : 1.0),
                                      );
                                      _startAutoHideTimer();
                                    },
                                    icon: Icon(
                                      val.volume > 0
                                          ? Icons.volume_up_rounded
                                          : Icons.volume_off_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () {
                                      _hideControlsTimer?.cancel();
                                      setState(
                                        () =>
                                            _isSpeedMenuOpen =
                                                !_isSpeedMenuOpen,
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.16,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${val.playbackSpeed == 1.0 ? '1' : val.playbackSpeed}x',
                                        style: GoogleFonts.poppins(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _toggleFullscreen,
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
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildSpeedMenuOverlay(
    SmartVideoController c,
    SmartVideoValue val,
  ) {
    return GestureDetector(
      onTap: () {
        setState(() => _isSpeedMenuOpen = false);
        _startAutoHideTimer();
      },
      child: ColoredBox(
        color: Colors.black54,
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 28),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF151C28),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white12),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children:
                  _speedOptions.map((spd) {
                    final selected = (val.playbackSpeed - spd).abs() < 0.01;
                    return ChoiceChip(
                      label: Text(
                        '${spd == 1.0 ? '1' : spd}x',
                        style: GoogleFonts.poppins(
                          fontWeight: FontWeight.w700,
                          color: selected ? Colors.white : Colors.white70,
                        ),
                      ),
                      selected: selected,
                      selectedColor: widget.primary,
                      backgroundColor: Colors.white10,
                      onSelected: (_) {
                        unawaited(c.setPlaybackSpeed(spd));
                        setState(() => _isSpeedMenuOpen = false);
                        _startAutoHideTimer();
                      },
                    );
                  }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(BuildContext context) {
    final url = widget.item.videoUrl ?? '';
    final isNetwork = url.startsWith('http://') || url.startsWith('https://');
    final vidId = VideoDownloadService.videoIdFromUrl(url);

    return Container(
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
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: _minimizeAndPop,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _isFullscreen
                    ? Icons.arrow_back_ios_new_rounded
                    : Icons.keyboard_arrow_down_rounded,
                color: Colors.white,
                size: _isFullscreen ? 18 : 24,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (isNetwork)
            Consumer<VideoDownloadService>(
              builder: (_, dl, _) {
                final st = dl.getStatus(vidId);
                final pr = dl.getProgress(vidId);
                if (st == VideoDownloadStatus.downloading) {
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: GestureDetector(
                      onTap: () => dl.pauseDownload(vidId),
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CircularProgressIndicator(
                              value: pr > 0 ? pr : null,
                              strokeWidth: 2.2,
                              color: Colors.orange,
                            ),
                            const Icon(
                              Icons.pause_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (st == VideoDownloadStatus.queued) {
                  return IconButton(
                    tooltip: 'في الانتظار',
                    onPressed: () => dl.cancelDownload(vidId),
                    icon: const Icon(
                      Icons.schedule_rounded,
                      color: Colors.amberAccent,
                      size: 22,
                    ),
                  );
                }
                if (st == VideoDownloadStatus.paused) {
                  return IconButton(
                    tooltip: 'استئناف التحميل',
                    onPressed: () => dl.resumeDownload(vidId),
                    icon: const Icon(
                      Icons.play_circle_outline_rounded,
                      color: Colors.amberAccent,
                      size: 22,
                    ),
                  );
                }
                if (st == VideoDownloadStatus.error) {
                  return IconButton(
                    tooltip: 'إعادة المحاولة',
                    onPressed: () => dl.resumeDownload(vidId),
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: Colors.redAccent,
                      size: 22,
                    ),
                  );
                }
                if (st == VideoDownloadStatus.downloaded) {
                  return IconButton(
                    tooltip: 'تم التحميل',
                    onPressed: () => _confirmDeleteVideo(context, dl, vidId),
                    icon: const Icon(
                      Icons.download_done_rounded,
                      color: Colors.greenAccent,
                      size: 22,
                    ),
                  );
                }
                return IconButton(
                  onPressed: () {
                    dl.downloadVideo(
                      videoUrl: url,
                      title: widget.item.title,
                      subtitle: widget.item.subtitle,
                    );
                  },
                  icon: const Icon(
                    Icons.download_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void _confirmDeleteVideo(
    BuildContext context,
    VideoDownloadService dl,
    String videoId,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF151C28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          context.tr.radioDeleteDownload,
          style: GoogleFonts.cairo(
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        content: Text(
          context.tr.radioDeleteVideoConfirm,
          style: GoogleFonts.cairo(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr.cancel,
              style: GoogleFonts.cairo(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              Navigator.pop(ctx);
              dl.deleteDownload(videoId);
            },
            child: Text(
              context.tr.radioDelete,
              style: GoogleFonts.cairo(
                color: Colors.white,
                fontWeight: FontWeight.w700,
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
                builder: (_, dl, _) {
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

  Widget _buildError([String? errorDetail]) {
    final url = widget.item.videoUrl ?? '';
    final isNetwork = url.startsWith('http://') || url.startsWith('https://');
    final vidId = VideoDownloadService.videoIdFromUrl(url);
    final trimmedDetail = errorDetail?.trim() ?? '';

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
            if (trimmedDetail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                trimmedDetail,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  color: Colors.white54,
                  fontSize: 11.5,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      _hasError = false;
                      _lastErrorDetail = null;
                      _initialized = false;
                      _isRetrying = false;
                    });
                    final c = _controller;
                    _controller = null;
                    if (c != null && !c.isDisposed) {
                      unawaited(c.dispose());
                    }
                    unawaited(_initVideo());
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
                    builder: (_, dl, _) {
                      final st = dl.getStatus(vidId);
                      final pr = dl.getProgress(vidId);
                      if (st == VideoDownloadStatus.downloading) {
                        return OutlinedButton.icon(
                          onPressed: () => dl.pauseDownload(vidId),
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
                      if (st == VideoDownloadStatus.paused ||
                          st == VideoDownloadStatus.error) {
                        return OutlinedButton.icon(
                          onPressed: () => dl.resumeDownload(vidId),
                          icon: Icon(
                            st == VideoDownloadStatus.error
                                ? Icons.refresh_rounded
                                : Icons.play_arrow_rounded,
                            size: 18,
                          ),
                          label: Text(
                            st == VideoDownloadStatus.error
                                ? context.tr.radioRetry
                                : 'استئناف',
                            style: GoogleFonts.cairo(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                st == VideoDownloadStatus.error
                                    ? Colors.redAccent
                                    : Colors.amberAccent,
                            side: BorderSide(
                              color:
                                  st == VideoDownloadStatus.error
                                      ? Colors.redAccent
                                      : Colors.amberAccent,
                            ),
                          ),
                        );
                      }
                      if (st == VideoDownloadStatus.queued) {
                        return OutlinedButton.icon(
                          onPressed: () => dl.cancelDownload(vidId),
                          icon: const Icon(Icons.schedule_rounded, size: 16),
                          label: Text(
                            'في الانتظار',
                            style: GoogleFonts.cairo(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white70,
                            side: const BorderSide(color: Colors.white30),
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
                            unawaited(_initVideo());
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

class _CircleControlBtn extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _CircleControlBtn({
    required this.icon,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.48),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white24),
        ),
        child: Icon(icon, color: Colors.white, size: size * 0.56),
      ),
    );
  }
}
