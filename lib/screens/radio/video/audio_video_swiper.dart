// lib/screens/radio/video/audio_video_swiper.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/video/services/direct_video_player_session.dart';
import 'package:islamic_app/screens/radio/video/services/playback_position_service.dart';
import 'package:islamic_app/screens/radio/video/services/smart_video_controller.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/video_page_widget.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/recitation_categories_data.dart';

/// Seamless Audio <-> Video switcher.
///
/// Key invariants:
/// - Audio -> Video captures position FIRST, pauses audio (NEVER calls
///   AudioCoordinator.stopAll()), checks VideoDownloadService for a local file
///   before streaming, and creates/seeks video once with `_switchSeq` guard.
/// - Video -> Audio captures position, pauses video, and KEEPS the video
///   controller alive & paused (Media3 10s pause buffer cap -> 0 KB/s after).
/// - Exiting from Audio tab immediately disposes any hidden paused video.
/// - Exiting from Video tab hands ownership of the live controller to the
///   floating mini-player without reloading.
class AudioVideoSwiper extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;
  final Widget audioPlayerWidget;
  final Duration Function() getCurrentPosition;
  final Future<void> Function() onPauseAudio;
  final Future<void> Function({Duration? targetPosition}) onResumeAudio;
  final Future<void> Function(Duration) onSeekAudio;
  final SmartVideoController? initialVideoController;
  final int initialPage;
  final bool sharedEngineMode;
  final bool sharedEngineError;
  final bool sharedEngineLoading;
  final VoidCallback? onRetrySharedEngine;
  final ValueChanged<int>? onActivePageChanged;
  final VoidCallback? onMinimizeRequested;
  final String? Function(String videoUrl)? localPathResolver;

  const AudioVideoSwiper({
    super.key,
    required this.item,
    required this.primary,
    required this.audioPlayerWidget,
    required this.getCurrentPosition,
    required this.onPauseAudio,
    required this.onResumeAudio,
    required this.onSeekAudio,
    this.initialVideoController,
    this.initialPage = 0,
    this.sharedEngineMode = false,
    this.sharedEngineError = false,
    this.sharedEngineLoading = false,
    this.onRetrySharedEngine,
    this.onActivePageChanged,
    this.onMinimizeRequested,
    this.localPathResolver,
  });

  static bool canSwipe(RecitationSubItem item) {
    return item.hasVideo &&
        item.videoUrl != null &&
        item.videoUrl!.isNotEmpty &&
        !item.isYouTube;
  }

  /// Returns true when [actual] and [target] differ by more than [threshold],
  /// avoiding redundant seeks when switching between paired audio and video.
  static bool shouldSeekForDelta(
    Duration actual,
    Duration target, {
    Duration threshold = const Duration(milliseconds: 1500),
  }) {
    return (actual - target).abs() > threshold;
  }

  @override
  State<AudioVideoSwiper> createState() => AudioVideoSwiperState();
}

class AudioVideoSwiperState extends State<AudioVideoSwiper>
    with WidgetsBindingObserver {
  late final PageController _pageController;
  final GlobalKey<VideoPageWidgetState> _videoPageKey =
      GlobalKey<VideoPageWidgetState>();
  final _cacheManager = VideoCacheManager();
  final _posService = PlaybackPositionService();

  int _currentPage = 0;
  int _switchSeq = 0;

  String? _resolvedVideoKey;
  SmartVideoController? _adoptedController;
  bool _videoReady = false;
  bool _videoError = false;
  bool _videoLoading = false;
  bool _isDraggingVideoSlider = false;
  bool _isVideoFullscreen = false;
  bool _transferredToMiniPlayer = false;
  Timer? _saveTimer;

  int get currentPage => _currentPage;
  bool get isVideoFullscreen => _isVideoFullscreen;
  bool get hasLiveVideoController {
    final c = _activeVideoController;
    return c != null && !c.isDisposed && c.value.isInitialized;
  }

  SmartVideoController? get _activeVideoController {
    if (_adoptedController != null && !_adoptedController!.isDisposed) {
      return _adoptedController;
    }
    final key = _resolvedVideoKey ?? widget.item.videoUrl;
    if (key != null && key.isNotEmpty) {
      return _cacheManager.getController(key);
    }
    return null;
  }

  void exitVideoFullscreen() {
    _videoPageKey.currentState?.exitFullscreen();
  }

  /// Transfers ownership of the live video controller out of this widget
  /// (and out of [VideoCacheManager]) without disposing it.
  SmartVideoController? takeLiveVideoControllerForMiniPlayer() {
    final key = _resolvedVideoKey ?? widget.item.videoUrl;
    SmartVideoController? c;
    if (_adoptedController != null && !_adoptedController!.isDisposed) {
      c = _adoptedController;
      _adoptedController = null;
    }
    if (key != null && key.isNotEmpty) {
      final cached = _cacheManager.takeController(key);
      c ??= cached;
    }
    if (c != null && !c.isDisposed) {
      _transferredToMiniPlayer = true;
      return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentPage = widget.initialPage.clamp(0, 1);
    _pageController = PageController(initialPage: _currentPage);

    final initController = widget.initialVideoController;
    if (initController != null && !initController.isDisposed) {
      _adoptedController = initController;
      _resolvedVideoKey = _resolveVideoSourcePath(widget.item.videoUrl ?? '');
      if (_resolvedVideoKey != null && _resolvedVideoKey!.isNotEmpty) {
        _cacheManager.adoptController(_resolvedVideoKey!, initController);
      }
      _videoReady = initController.value.isInitialized;
      if (_currentPage == 1) {
        unawaited(WakelockPlus.enable().catchError((_) {}));
      }
    }

    if (_currentPage != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onActivePageChanged?.call(_currentPage);
      });
    }

    _startPositionSaver();
  }

  @override
  void didUpdateWidget(covariant AudioVideoSwiper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sharedEngineMode &&
        !identical(
          widget.initialVideoController,
          oldWidget.initialVideoController,
        )) {
      final next = widget.initialVideoController;
      if (next != null && !next.isDisposed) {
        _adoptedController = next;
        _videoReady = next.value.isInitialized;
      } else {
        _adoptedController = null;
        _videoReady = false;
      }
    }
  }

  String _resolveVideoSourcePath(String videoUrl) {
    if (videoUrl.isEmpty) return '';
    final customResolver = widget.localPathResolver;
    if (customResolver != null) {
      final resolved = customResolver(videoUrl);
      if (resolved != null && resolved.isNotEmpty) return resolved;
      return videoUrl;
    }
    final isHttp =
        videoUrl.startsWith('http://') || videoUrl.startsWith('https://');
    if (!isHttp) return videoUrl;
    final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
    final downloadedPath = VideoDownloadService().getLocalPath(videoId);
    if (downloadedPath != null &&
        downloadedPath.isNotEmpty &&
        File(downloadedPath).existsSync()) {
      return downloadedPath;
    }
    return videoUrl;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _activeVideoController;
    if (state == AppLifecycleState.paused) {
      if (c != null && !c.isDisposed) {
        try {
          unawaited(c.pause(userInitiated: false));
        } catch (_) {}
      }
      unawaited(WakelockPlus.disable().catchError((_) {}));
    } else if (state == AppLifecycleState.resumed) {
      if (_currentPage == 1 && c != null && c.value.isPlaying) {
        unawaited(WakelockPlus.enable().catchError((_) {}));
      }
    }
  }

  @override
  void dispose() {
    _switchSeq++;
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveCurrentPosition();
    unawaited(WakelockPlus.disable().catchError((_) {}));

    // Only dispose if ownership was NOT transferred and NOT owned by parent sharedEngineMode.
    if (!_transferredToMiniPlayer && !widget.sharedEngineMode) {
      final key = _resolvedVideoKey ?? widget.item.videoUrl;
      if (key != null && key.isNotEmpty) {
        _cacheManager.disposeUrl(key);
      }
      final rawUrl = widget.item.videoUrl;
      if (rawUrl != null && rawUrl.isNotEmpty && rawUrl != key) {
        _cacheManager.disposeUrl(rawUrl);
      }
      final adopted = _adoptedController;
      _adoptedController = null;
      if (adopted != null && !adopted.isDisposed) {
        unawaited(adopted.dispose());
      }
    }

    _pageController.dispose();
    super.dispose();
  }

  void _startPositionSaver() {
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) _saveCurrentPosition();
    });
  }

  void _saveCurrentPosition() {
    final key = widget.item.audioUrl;
    Duration pos;
    if (_currentPage == 1) {
      pos = _activeVideoController?.value.position ?? Duration.zero;
    } else {
      pos = widget.getCurrentPosition();
    }
    if (pos.inSeconds > 0) {
      _posService.savePosition(key, pos);
    }
  }

  Future<SmartVideoController?> _ensureVideoController(
    String rawUrl, {
    required int seq,
    Duration? initialPosition,
  }) async {
    final resolvedPath = _resolveVideoSourcePath(rawUrl);
    if (resolvedPath.isEmpty) return null;
    _resolvedVideoKey = resolvedPath;

    final existing = _activeVideoController;
    if (existing != null &&
        !existing.isDisposed &&
        existing.value.isInitialized) {
      if (mounted && seq == _switchSeq && _currentPage == 1) {
        setState(() {
          _videoReady = true;
          _videoLoading = false;
          _videoError = false;
        });
      }
      return existing;
    }

    if (mounted) {
      setState(() {
        _videoLoading = true;
        _videoError = false;
      });
    }

    try {
      final isLocalFile = !VideoCacheManager.isNetworkUrl(resolvedPath);
      final controller =
          isLocalFile
              ? await _cacheManager.ensureLocalController(
                resolvedPath,
                restorePosition: initialPosition,
              )
              : await _cacheManager.ensureController(
                resolvedPath,
                initialPosition: initialPosition,
              );

      if (!mounted || seq != _switchSeq || _currentPage != 1) {
        // User switched back to audio while loading — keep paused (10s cap).
        if (!controller.isDisposed) {
          unawaited(controller.pause(userInitiated: false));
        }
        if (mounted) {
          setState(() {
            _videoReady = controller.value.isInitialized;
            _videoLoading = false;
          });
        }
        return null;
      }

      _adoptedController = controller;
      setState(() {
        _videoReady = true;
        _videoLoading = false;
        _videoError = false;
      });
      return controller;
    } catch (e) {
      if (mounted && seq == _switchSeq) {
        setState(() {
          _videoError = _currentPage == 1;
          _videoLoading = false;
        });
      }
      return null;
    }
  }

  void _onPageChanged(int page) {
    final prevPage = _currentPage;
    if (prevPage == page) return;
    setState(() => _currentPage = page);
    widget.onActivePageChanged?.call(page);

    if (page == 1 && prevPage == 0) {
      unawaited(_switchToVideo());
    } else if (page == 0 && prevPage == 1) {
      unawaited(_switchToAudio());
    }
  }

  Future<void> _switchToVideo() async {
    final seq = ++_switchSeq;

    if (widget.sharedEngineMode) {
      unawaited(WakelockPlus.enable().catchError((_) {}));
      final c = _activeVideoController;
      if (c != null && !c.isDisposed) {
        await c.setVideoEnabled(true);
        if (!mounted || seq != _switchSeq || _currentPage != 1) return;
        if (!c.value.isPlaying && c.value.isInitialized) {
          await c.play();
        }
      }
      return;
    }

    // 1. Capture current audio position FIRST before pausing audio.
    final currentPos = widget.getCurrentPosition();

    // 2. Pause paired audio — do NOT call AudioCoordinator().stopAll()!
    await widget.onPauseAudio();
    if (!mounted || seq != _switchSeq || _currentPage != 1) return;

    // 3. Enforce single active player against unrelated overlays.
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    DirectVideoPlayerSession().closeIfActive(
      clearPairedAudio: true,
      resumeProbes: false,
    );

    unawaited(WakelockPlus.enable().catchError((_) {}));

    final rawUrl = widget.item.videoUrl;
    if (rawUrl == null || rawUrl.isEmpty) return;

    final existingBeforeEnsure = _activeVideoController;
    final wasAlreadyInit =
        existingBeforeEnsure != null &&
        !existingBeforeEnsure.isDisposed &&
        existingBeforeEnsure.value.isInitialized;

    // 4. Check VideoDownloadService first & initialize with initialPosition
    //    (zero double seek on initial load).
    final c = await _ensureVideoController(
      rawUrl,
      seq: seq,
      initialPosition: currentPos.inSeconds > 0 ? currentPos : null,
    );
    if (c == null || !mounted || seq != _switchSeq || _currentPage != 1) return;

    // If reusing an already-initialized paused controller, seek only when drift > 1.5s.
    if (wasAlreadyInit &&
        AudioVideoSwiper.shouldSeekForDelta(c.value.position, currentPos)) {
      await c.seekTo(currentPos);
      if (!mounted || seq != _switchSeq || _currentPage != 1) return;
    }

    await c.play();
  }

  Future<void> _switchToAudio() async {
    final seq = ++_switchSeq;
    unawaited(WakelockPlus.disable().catchError((_) {}));

    if (widget.sharedEngineMode) {
      final c = _activeVideoController;
      if (c != null && !c.isDisposed) {
        // Disable hardware video decoder immediately while audio continues uninterrupted.
        await c.setVideoEnabled(false);
      }
      return;
    }

    Duration currentPos = Duration.zero;
    final c = _activeVideoController;
    if (c != null && !c.isDisposed) {
      currentPos = c.value.position;
      if (currentPos.inSeconds > 0) {
        final key = _resolvedVideoKey ?? widget.item.videoUrl ?? '';
        if (key.isNotEmpty) {
          _cacheManager.savePosition(key, currentPos);
        }
        _posService.savePosition(widget.item.audioUrl, currentPos);
      }
      // Pause video and KEEP it alive & paused (Media3 10s pause cap -> 0 KB/s after).
      try {
        await c.pause(userInitiated: true);
      } catch (_) {}
    }

    if (!mounted || seq != _switchSeq || _currentPage != 0) return;

    await widget.onResumeAudio(
      targetPosition: currentPos.inSeconds > 0 ? currentPos : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        // Tab switcher pill (hidden when video is fullscreen)
        if (!_isVideoFullscreen)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color:
                    isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: widget.primary.withValues(alpha: 0.2),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _TabBtn(
                    label: context.tr.radioAudioOnlyTab,
                    isActive: _currentPage == 0,
                    primary: widget.primary,
                    isDark: isDark,
                    onTap:
                        () => _pageController.animateToPage(
                          0,
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeInOut,
                        ),
                  ),
                  const SizedBox(width: 4),
                  _TabBtn(
                    label:
                        (widget.sharedEngineMode
                                ? widget.sharedEngineLoading
                                : _videoLoading)
                            ? context.tr.radioVideoPreparingPill
                            : context.tr.radioAudioVideoTab,
                    isActive: _currentPage == 1,
                    primary: widget.primary,
                    isDark: isDark,
                    showDot:
                        (widget.sharedEngineMode
                            ? (widget.initialVideoController?.value.isInitialized ??
                                false)
                            : _videoReady) &&
                        _currentPage != 1,
                    onTap:
                        () => _pageController.animateToPage(
                          1,
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeInOut,
                        ),
                  ),
                ],
              ),
            ),
          ),

        // Content PageView (horizontal swipe disabled while dragging video seek slider)
        Expanded(
          child: PageView(
            controller: _pageController,
            physics:
                (_isDraggingVideoSlider || _isVideoFullscreen)
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
            onPageChanged: _onPageChanged,
            children: [widget.audioPlayerWidget, _buildVideoPage()],
          ),
        ),
      ],
    );
  }

  Widget _buildVideoPage() {
    final hasError =
        widget.sharedEngineMode ? widget.sharedEngineError : _videoError;
    if (hasError) {
      return Container(
        color: Colors.black,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 40),
              const SizedBox(height: 8),
              Text(
                context.tr.radioVideoLoadFailed,
                style: GoogleFonts.cairo(color: Colors.white54),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () {
                  if (widget.sharedEngineMode) {
                    widget.onRetrySharedEngine?.call();
                  } else {
                    setState(() => _videoError = false);
                    unawaited(_switchToVideo());
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: widget.primary,
                    borderRadius: BorderRadius.circular(10),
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
        ),
      );
    }

    final rawUrl = widget.item.videoUrl;
    if (rawUrl == null || rawUrl.isEmpty) {
      return Container(
        color: Colors.black,
        child: Center(
          child: Text(
            context.tr.radioNoVideoAvailable,
            style: GoogleFonts.cairo(color: Colors.white54),
          ),
        ),
      );
    }

    final c = _activeVideoController;
    final initialized = c != null && !c.isDisposed && c.value.isInitialized;

    return VideoPageWidget(
      key: _videoPageKey,
      item: widget.item,
      primary: widget.primary,
      controller: c,
      isInitialized: initialized,
      isActive: _currentPage == 1,
      showSwipeHint: true,
      showBottomInfo: true,
      onSliderDragChanged: (dragging) {
        if (mounted && _isDraggingVideoSlider != dragging) {
          setState(() => _isDraggingVideoSlider = dragging);
        }
      },
      onFullscreenChanged: (fs) {
        if (mounted && _isVideoFullscreen != fs) {
          setState(() => _isVideoFullscreen = fs);
        }
      },
      onMinimize: widget.onMinimizeRequested,
    );
  }
}

class _TabBtn extends StatelessWidget {
  final String label;
  final bool isActive;
  final Color primary;
  final bool isDark;
  final bool showDot;
  final VoidCallback onTap;

  const _TabBtn({
    required this.label,
    required this.isActive,
    required this.primary,
    required this.isDark,
    required this.onTap,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color:
              isActive
                  ? primary.withValues(alpha: 0.15)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color:
                isActive
                    ? primary.withValues(alpha: 0.3)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.06)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color:
                    isActive
                        ? primary
                        : (isDark ? Colors.white54 : Colors.black45),
              ),
            ),
            if (showDot) ...[
              const SizedBox(width: 4),
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: Colors.green,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
