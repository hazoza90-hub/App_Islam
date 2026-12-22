// lib/screens/radio/video/widgets/video_page_widget.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import '../../data/recitation_categories_data.dart';
import '../../widgets/unified_download_progress_card.dart';
import '../services/smart_video_controller.dart';
import '../services/video_download_service.dart';
import '../services/video_size_service.dart';

class VideoPageWidget extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;
  final SmartVideoController? controller;
  final bool isInitialized;
  final bool isActive;
  final bool showSwipeHint;
  final bool showBottomInfo;
  final ValueChanged<bool>? onSliderDragChanged;
  final ValueChanged<bool>? onFullscreenChanged;
  final VoidCallback? onMinimize;

  const VideoPageWidget({
    super.key,
    required this.item,
    required this.primary,
    required this.controller,
    required this.isInitialized,
    required this.isActive,
    this.showSwipeHint = false,
    this.showBottomInfo = true,
    this.onSliderDragChanged,
    this.onFullscreenChanged,
    this.onMinimize,
  });

  @override
  State<VideoPageWidget> createState() => VideoPageWidgetState();
}

class VideoPageWidgetState extends State<VideoPageWidget> {
  final ValueNotifier<bool> _showControls = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isCleanMode = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _showCleanBar = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _isFullscreen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isDraggingSlider = ValueNotifier<bool>(false);
  final ValueNotifier<double> _dragSliderRatio = ValueNotifier<double>(0.0);

  Timer? _hideTimer;
  Timer? _cleanBarTimer;

  // Tracks which controller already received initial auto-play for this activation
  // so rebuilds / didUpdateWidget NEVER fight an explicit user pause().
  SmartVideoController? _autoPlayedForController;

  bool get isFullscreen => _isFullscreen.value;

  void exitFullscreen() {
    if (_isFullscreen.value) {
      _toggleFullscreen();
    }
  }

  @override
  void initState() {
    super.initState();

    if (widget.isActive && widget.isInitialized) {
      _showControls.value = true;
      _startHideTimer();
    }

    _ensureAutoPlayIfNeeded();
  }

  @override
  void didUpdateWidget(covariant VideoPageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!identical(oldWidget.controller, widget.controller)) {
      _autoPlayedForController = null;
    }

    if (widget.isActive && !oldWidget.isActive) {
      _autoPlayedForController = null;
      _showControls.value = true;
      _startHideTimer();
    }

    if (!widget.isActive && oldWidget.isActive) {
      _autoPlayedForController = null;
      _hideTimer?.cancel();
    }

    _ensureAutoPlayIfNeeded();
  }

  void _ensureAutoPlayIfNeeded() {
    if (!widget.isActive) return;
    final c = widget.controller;
    if (c == null || !widget.isInitialized || c.isDisposed) return;

    // Never override an explicit user pause or re-trigger after already auto-playing.
    if (c.hasUserPaused || identical(_autoPlayedForController, c)) return;

    _autoPlayedForController = c;
    if (!c.value.isPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !widget.isActive ||
            !identical(widget.controller, c) ||
            c.isDisposed ||
            c.hasUserPaused ||
            c.value.isPlaying) {
          return;
        }
        unawaited(c.play());
        _startHideTimer();
      });
    }
  }

  void _togglePlayPause() {
    HapticFeedback.lightImpact();
    final c = widget.controller;
    if (c == null || c.isDisposed) return;

    if (c.value.isPlaying) {
      unawaited(c.pause(userInitiated: true));
      _showControls.value = true;
      _hideTimer?.cancel();
    } else {
      unawaited(c.play());
      _startHideTimer();
    }
  }

  void _toggleControls() {
    if (_isCleanMode.value) {
      _showCleanBar.value = !_showCleanBar.value;
      if (_showCleanBar.value) _startCleanBarTimer();
      return;
    }
    _showControls.value = !_showControls.value;
    if (_showControls.value) _startHideTimer();
  }

  void _startHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      final c = widget.controller;
      if (c != null && c.value.isPlaying && !_isDraggingSlider.value) {
        _showControls.value = false;
      }
    });
  }

  void _startCleanBarTimer() {
    _cleanBarTimer?.cancel();
    _cleanBarTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_isDraggingSlider.value) {
        _showCleanBar.value = false;
      }
    });
  }

  void _toggleFullscreen() {
    final next = !_isFullscreen.value;
    _isFullscreen.value = next;
    widget.onFullscreenChanged?.call(next);
    if (next) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _toggleCleanMode() {
    HapticFeedback.lightImpact();
    _isCleanMode.value = !_isCleanMode.value;
    _showCleanBar.value = true;
    if (_isCleanMode.value) _startCleanBarTimer();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  double _btnSize(BuildContext context) {
    final w = MediaQuery.of(context).size.shortestSide;
    return w < 360
        ? 38
        : w < 600
        ? 44
        : 52;
  }

  double _playBtnSize(BuildContext context) {
    final w = MediaQuery.of(context).size.shortestSide;
    return w < 360
        ? 54
        : w < 600
        ? 64
        : 76;
  }

  double _sideBtnSize(BuildContext context) {
    final w = MediaQuery.of(context).size.shortestSide;
    return w < 360
        ? 38
        : w < 600
        ? 44
        : 50;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _cleanBarTimer?.cancel();
    if (_isDraggingSlider.value) {
      widget.onSliderDragChanged?.call(false);
    }
    _showControls.dispose();
    _isCleanMode.dispose();
    _showCleanBar.dispose();
    _isFullscreen.dispose();
    _isDraggingSlider.dispose();
    _dragSliderRatio.dispose();

    super.dispose();
  }

  void _showDownloadSheet() {
    final url = widget.item.videoUrl ?? '';
    if (url.isEmpty) return;
    final videoId = VideoDownloadService.videoIdFromUrl(url);
    HapticFeedback.mediumImpact();

    final ready = widget.isInitialized && widget.controller != null;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder:
          (_) => _DownloadSheet(
            item: widget.item,
            primary: widget.primary,
            videoId: videoId,
            videoUrl: url,
            isVideoInitialized: ready,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ready = widget.isInitialized && c != null && !c.isDisposed;
    final sb = MediaQuery.of(context).padding.bottom;

    return GestureDetector(
      onTap: _toggleControls,
      onLongPress: _showDownloadSheet,
      child: Container(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Stable video Texture subtree (rebuilt only if controller/size changes)
            if (ready)
              _VideoTextureLayer(controller: c, primary: widget.primary)
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      color: widget.primary,
                      strokeWidth: 2.5,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      context.tr.radioConnectingVideoServer,
                      style: GoogleFonts.cairo(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),

            // Targeted reactive controls & buffering overlay
            if (ready)
              ListenableBuilder(
                listenable: Listenable.merge([
                  c,
                  _showControls,
                  _isCleanMode,
                  _showCleanBar,
                  _isFullscreen,
                  _isDraggingSlider,
                  _dragSliderRatio,
                ]),
                builder: (context, _) {
                  final v = c.value;
                  if (v.hasError) return const SizedBox.shrink();

                  final playing = v.isPlaying;
                  final buffering = v.isBuffering;
                  final pos = v.position;
                  final dur = v.duration;
                  final bufferedEnd = v.bufferedEnd;
                  final showControls = _showControls.value;
                  final isClean = _isCleanMode.value;
                  final showCleanBar = _showCleanBar.value;
                  final isFs = _isFullscreen.value;

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      // Always-visible buffering indicator even when controls are hidden
                      if (buffering && (!showControls || isClean))
                        IgnorePointer(
                          child: Center(
                            child: Container(
                              key: const ValueKey(
                                'video_page_buffering_indicator',
                              ),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: CircularProgressIndicator(
                                color: widget.primary,
                                strokeWidth: 2.6,
                              ),
                            ),
                          ),
                        ),

                      // Clean Mode
                      if (isClean) ...[
                        if (showCleanBar)
                          Positioned(
                            bottom: sb + 10,
                            left: 16,
                            right: 16,
                            child: _Glass(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _slider(c, pos, bufferedEnd, dur),
                                  _timeRow(pos, dur, playing),
                                ],
                              ),
                            ),
                          ),
                        Positioned(
                          bottom: sb + 60,
                          right: 16,
                          child: _GlassBtn(
                            size: 32,
                            icon: Icons.visibility_rounded,
                            onTap: _toggleCleanMode,
                          ),
                        ),
                        if (!showCleanBar) _thinBar(pos, bufferedEnd, dur),
                      ],

                      // Normal Mode
                      if (!isClean) ...[
                        if (!playing && !buffering && !showControls)
                          Center(
                            child: _GlassBtn(
                              size: _playBtnSize(context),
                              icon: Icons.play_arrow_rounded,
                              iconSize: _playBtnSize(context) * 0.55,
                              onTap: _togglePlayPause,
                            ),
                          ),

                        if (showControls) ...[
                          Center(
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _GlassBtn(
                                    size: _btnSize(context),
                                    icon: Icons.replay_10_rounded,
                                    onTap:
                                        () => c.seekTo(
                                          pos - const Duration(seconds: 10),
                                        ),
                                  ),
                                  SizedBox(width: _btnSize(context) * 0.5),
                                  _GlassBtn(
                                    size: _playBtnSize(context),
                                    icon:
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                    iconSize: _playBtnSize(context) * 0.55,
                                    showSpinner: buffering,
                                    spinnerColor: widget.primary,
                                    onTap: _togglePlayPause,
                                  ),
                                  SizedBox(width: _btnSize(context) * 0.5),
                                  _GlassBtn(
                                    size: _btnSize(context),
                                    icon: Icons.forward_10_rounded,
                                    onTap:
                                        () => c.seekTo(
                                          pos + const Duration(seconds: 10),
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            bottom:
                                isFs
                                    ? MediaQuery.of(context).padding.bottom + 80
                                    : sb + 60,
                            left: isFs ? 60 : 16,
                            right: isFs ? 80 : 16,
                            child: _Glass(
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _slider(c, pos, bufferedEnd, dur),
                                    _timeRow(pos, dur, null),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],

                        if (widget.showBottomInfo && !isFs) _info(sb, isFs),
                        _sideActions(c, sb, isFs),
                        if (!showControls) _thinBar(pos, bufferedEnd, dur),

                        if (widget.showSwipeHint && !isFs)
                          Positioned(
                            top: 16,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.4),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  context.tr.radioSwipeBackToAudio,
                                  style: GoogleFonts.cairo(
                                    fontSize: 10,
                                    color: Colors.white54,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _slider(
    SmartVideoController c,
    Duration pos,
    Duration bufferedEnd,
    Duration dur,
  ) {
    final totalMs = dur.inMilliseconds;
    final actualRatio =
        totalMs > 0 ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;
    final displayRatio =
        _isDraggingSlider.value
            ? _dragSliderRatio.value.clamp(0.0, 1.0)
            : actualRatio;
    final bufferedRatio =
        totalMs > 0
            ? (bufferedEnd.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : 0.0;

    return SizedBox(
      height: 22,
      child: SliderTheme(
        data: SliderThemeData(
          trackHeight: 3.2,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
          activeTrackColor: widget.primary,
          secondaryActiveTrackColor: Colors.white70,
          inactiveTrackColor: Colors.white24,
          thumbColor: widget.primary,
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
        ),
        child: Slider(
          value: displayRatio,
          secondaryTrackValue: bufferedRatio,
          onChangeStart: (v) {
            _hideTimer?.cancel();
            _cleanBarTimer?.cancel();
            _isDraggingSlider.value = true;
            _dragSliderRatio.value = v.clamp(0.0, 1.0);
            widget.onSliderDragChanged?.call(true);
          },
          onChanged: (v) {
            _dragSliderRatio.value = v.clamp(0.0, 1.0);
          },
          onChangeEnd: (v) {
            _isDraggingSlider.value = false;
            widget.onSliderDragChanged?.call(false);
            if (totalMs > 0) {
              unawaited(
                c.seekTo(
                  Duration(milliseconds: (v.clamp(0.0, 1.0) * totalMs).round()),
                ),
              );
            }
            if (_isCleanMode.value) {
              _startCleanBarTimer();
            } else {
              _startHideTimer();
            }
          },
        ),
      ),
    );
  }

  Widget _timeRow(Duration pos, Duration dur, bool? playing) {
    final totalMs = dur.inMilliseconds;
    final shownPos =
        (_isDraggingSlider.value && totalMs > 0)
            ? Duration(
              milliseconds: (_dragSliderRatio.value * totalMs).round(),
            )
            : pos;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            _fmt(shownPos),
            style: GoogleFonts.poppins(fontSize: 10, color: Colors.white70),
          ),
          if (playing != null)
            GestureDetector(
              onTap: _togglePlayPause,
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          Text(
            _fmt(dur),
            style: GoogleFonts.poppins(fontSize: 10, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _thinBar(Duration pos, Duration bufferedEnd, Duration dur) {
    final totalMs = dur.inMilliseconds;
    final playedRatio =
        totalMs > 0 ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;
    final bufferedRatio =
        totalMs > 0
            ? (bufferedEnd.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : 0.0;
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SizedBox(
        height: 2.5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.white12),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: bufferedRatio,
              child: const ColoredBox(color: Colors.white54),
            ),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: playedRatio,
              child: ColoredBox(color: widget.primary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _info(double sb, bool isFs) {
    return Positioned(
      bottom: isFs ? MediaQuery.of(context).padding.bottom + 10 : sb + 20,
      left: isFs ? 60 : 16,
      right: isFs ? 100 : 70,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.item.title,
            style: GoogleFonts.cairo(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              shadows: const [Shadow(blurRadius: 10, color: Colors.black87)],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (widget.item.subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.item.subtitle,
              style: GoogleFonts.cairo(
                fontSize: 12,
                color: Colors.white70,
                shadows: const [Shadow(blurRadius: 8, color: Colors.black54)],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sideActions(SmartVideoController c, double sb, bool isFs) {
    final s = _sideBtnSize(context);
    final vid = VideoDownloadService.videoIdFromUrl(widget.item.videoUrl ?? '');

    return Positioned(
      right: isFs ? 20 : 12,
      bottom: isFs ? MediaQuery.of(context).padding.bottom + 30 : sb + 80,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.onMinimize != null && !isFs) ...[
            _SideBtn(
              size: s,
              icon: Icons.picture_in_picture_alt_rounded,
              label: context.tr.radioMinimize,
              onTap: widget.onMinimize!,
            ),
            const SizedBox(height: 14),
          ],
          _SideBtn(
            size: s,
            icon:
                isFs
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
            label:
                isFs ? context.tr.radioMinimize : context.tr.radioFullscreen,
            onTap: _toggleFullscreen,
          ),
          const SizedBox(height: 14),
          _SideBtn(
            size: s,
            icon: Icons.visibility_off_rounded,
            label: context.tr.radioCleanMode,
            onTap: _toggleCleanMode,
          ),
          const SizedBox(height: 14),
          _SideBtn(
            size: s,
            icon:
                c.value.volume > 0
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
            label:
                c.value.volume > 0
                    ? context.tr.radioSoundOn
                    : context.tr.radioMuted,
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(c.setVolume(c.value.volume > 0 ? 0 : 1));
            },
          ),
          const SizedBox(height: 14),
          Consumer<VideoDownloadService>(
            builder: (_, dl, __) {
              final st = dl.getStatus(vid);
              final pr = dl.getProgress(vid);
              if (st == VideoDownloadStatus.downloaded) {
                return _SideBtn(
                  size: s,
                  icon: Icons.download_done_rounded,
                  label: context.tr.radioDownloadedTag,
                  color: Colors.green,
                  onTap: _showDownloadSheet,
                );
              }
              if (st == VideoDownloadStatus.downloading) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: s,
                      height: s,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircularProgressIndicator(
                            value: pr > 0 ? pr : null,
                            strokeWidth: 2.5,
                            color: Colors.orange,
                          ),
                          GestureDetector(
                            onTap: _showDownloadSheet,
                            child: const Icon(
                              Icons.pause_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${(pr * 100).toInt()}%',
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        color: Colors.orange,
                      ),
                    ),
                  ],
                );
              }
              if (st == VideoDownloadStatus.queued) {
                return _SideBtn(
                  size: s,
                  icon: Icons.schedule_rounded,
                  label: 'انتظار',
                  color: Colors.amberAccent,
                  onTap: _showDownloadSheet,
                );
              }
              if (st == VideoDownloadStatus.paused) {
                return _SideBtn(
                  size: s,
                  icon: Icons.play_arrow_rounded,
                  label: 'استئناف',
                  color: Colors.amberAccent,
                  onTap: _showDownloadSheet,
                );
              }
              if (st == VideoDownloadStatus.error) {
                return _SideBtn(
                  size: s,
                  icon: Icons.refresh_rounded,
                  label: 'إعادة',
                  color: Colors.redAccent,
                  onTap: _showDownloadSheet,
                );
              }
              return _SideBtn(
                size: s,
                icon: Icons.download_rounded,
                label: context.tr.radioDownloadBtn,
                onTap: _showDownloadSheet,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Isolated video surface subtree so position/buffered updates never rebuild
/// the Flutter `Texture` widget unnecessarily.
class _VideoTextureLayer extends StatelessWidget {
  final SmartVideoController controller;
  final Color primary;

  const _VideoTextureLayer({required this.controller, required this.primary});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (_, __) {
        final v = controller.value;
        if (v.hasError) {
          return const Center(
            child: Icon(Icons.error_outline, color: Colors.red, size: 40),
          );
        }
        return Center(
          child: AspectRatio(
            aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
            child: controller.buildTextureWidget(),
          ),
        );
      },
    );
  }
}

class _DownloadSheet extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;
  final String videoId;
  final String videoUrl;
  final bool isVideoInitialized;
  const _DownloadSheet({
    required this.item,
    required this.primary,
    required this.videoId,
    required this.videoUrl,
    required this.isVideoInitialized,
  });
  @override
  State<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<_DownloadSheet> {
  int? _size;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = VideoSizeService().getCachedSizeSync(widget.videoUrl);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _size = cached;
          _loading = false;
        });
      }
      return;
    }

    if (!widget.isVideoInitialized) {
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }

    final s = await VideoSizeService().getSize(widget.videoUrl);
    if (mounted) {
      setState(() {
        _size = s;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(
        color: Color(0xFF111827),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Consumer<VideoDownloadService>(
        builder: (_, dl, __) {
          final st = dl.getStatus(widget.videoId);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                widget.item.title,
                style: GoogleFonts.cairo(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.storage_rounded,
                          size: 16,
                          color: Colors.white54,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          context.tr.radioSizeColon('').trimRight(),
                          style: GoogleFonts.cairo(
                            fontSize: 12,
                            color: Colors.white54,
                          ),
                        ),
                        const Spacer(),
                        _loading
                            ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: widget.primary,
                              ),
                            )
                            : Text(
                              _size != null
                                  ? VideoSizeService.formatBytes(_size)
                                  : context.tr.radioUnknown,
                              style: GoogleFonts.cairo(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: widget.primary,
                              ),
                            ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (dl.getProgressInfo(widget.videoId)?.isTrackedActive == true) ...[
                UnifiedDownloadProgressCard(
                  info: dl.getProgressInfo(widget.videoId)!,
                  primary: widget.primary,
                  showTitle: false,
                  forceDark: true,
                  onPause: () => dl.pauseDownload(widget.videoId),
                  onResume: () => dl.resumeDownload(widget.videoId),
                  onCancel: () => dl.cancelDownload(widget.videoId),
                ),
              ] else if (st == VideoDownloadStatus.downloaded) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: Colors.green,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        context.tr.radioDownloadCompleteCheck,
                        style: GoogleFonts.cairo(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.green,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _btn(
                  context.tr.radioDelete,
                  Icons.delete_rounded,
                  Colors.red,
                  () => _confirmDelete(context, dl),
                ),
              ] else
                _btn(
                  context.tr.radioDownloadVideo,
                  Icons.download_rounded,
                  widget.primary,
                  () {
                    dl.downloadVideo(
                      videoUrl: widget.videoUrl,
                      title: widget.item.title,
                      subtitle: widget.item.subtitle,
                    );
                    // لا نُغلق النافذة ليظهر شريط التقدم فوراً
                  },
                  filled: true,
                ),
              SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
            ],
          );
        },
      ),
    );
  }

  void _confirmDelete(BuildContext context, VideoDownloadService dl) {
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
              dl.deleteDownload(widget.videoId);
              if (mounted) Navigator.pop(context);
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

  Widget _btn(
    String l,
    IconData i,
    Color c,
    VoidCallback t, {
    bool filled = false,
  }) {
    return GestureDetector(
      onTap: t,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          gradient:
              filled
                  ? LinearGradient(colors: [c, c.withValues(alpha: 0.8)])
                  : null,
          color: filled ? null : c.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(i, color: filled ? Colors.white : c, size: 20),
            const SizedBox(width: 8),
            Text(
              l,
              style: GoogleFonts.cairo(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: filled ? Colors.white : c,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassBtn extends StatelessWidget {
  final double size;
  final IconData icon;
  final double? iconSize;
  final bool showSpinner;
  final Color? spinnerColor;
  final VoidCallback onTap;
  const _GlassBtn({
    required this.size,
    required this.icon,
    this.iconSize,
    this.showSpinner = false,
    this.spinnerColor,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 8,
            ),
          ],
        ),
        child:
            showSpinner
                ? Padding(
                  padding: EdgeInsets.all(size * 0.28),
                  child: CircularProgressIndicator(
                    strokeWidth: 2.3,
                    color: spinnerColor ?? Colors.white,
                  ),
                )
                : Icon(icon, color: Colors.white, size: iconSize ?? size * 0.5),
      ),
    );
  }
}

class _Glass extends StatelessWidget {
  final Widget child;
  const _Glass({required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 10),
        ],
      ),
      child: child,
    );
  }
}

class _SideBtn extends StatelessWidget {
  final double size;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  const _SideBtn({
    required this.size,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 6,
                ),
              ],
            ),
            child: Icon(icon, color: color ?? Colors.white, size: size * 0.48),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: GoogleFonts.cairo(
              fontSize: 10,
              color: color ?? Colors.white70,
              shadows: const [Shadow(blurRadius: 6, color: Colors.black54)],
            ),
          ),
        ],
      ),
    );
  }
}
