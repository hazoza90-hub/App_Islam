// lib/screens/radio/video/widgets/global_youtube_player_overlay.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../models/recitation_models.dart';
import '../../widgets/cached_image_widget.dart';
import '../services/youtube_player_session.dart';
import 'youtube_channel_details_section.dart';

/// طبقة مشغل اليوتيوب العامة الموحّدة فوق شجرة التطبيق.
/// تُبقي WebViewWidget في نفس المكان الثابت في الـ Stack داخل AnimatedPositioned
/// في الأوضاع الثلاثة (expanded / fullscreen / minimized) فلا يُعاد بناء PlatformView أبداً.
class GlobalYouTubePlayerOverlay extends StatelessWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  const GlobalYouTubePlayerOverlay({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  @override
  Widget build(BuildContext context) {
    final isHidden = context.select<YouTubePlayerSession, bool>(
      (s) => s.isHidden,
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        KeyedSubtree(
          key: const ValueKey('yt_app_root'),
          child: child,
        ),
        if (!isHidden)
          Positioned.fill(
            key: const ValueKey('yt_overlay_host'),
            child: _YtOverlayHost(navigatorKey: navigatorKey),
          ),
      ],
    );
  }
}

/// يوفر Overlay مستقلاً لطبقة اليوتيوب حتى تعمل Slider و ChoiceChip
/// بسلاسة فوق MaterialApp.builder بدون الحاجة لـ Navigator.
class _YtOverlayHost extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const _YtOverlayHost({required this.navigatorKey});

  @override
  State<_YtOverlayHost> createState() => _YtOverlayHostState();
}

class _YtOverlayHostState extends State<_YtOverlayHost> {
  late final OverlayEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = OverlayEntry(
      builder: (_) => _YouTubeOverlayContent(navigatorKey: widget.navigatorKey),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(
      initialEntries: [_entry],
    );
  }
}

class _YouTubeOverlayContent extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const _YouTubeOverlayContent({required this.navigatorKey});

  @override
  State<_YouTubeOverlayContent> createState() =>
      _YouTubeOverlayContentState();
}

class _YouTubeOverlayContentState extends State<_YouTubeOverlayContent> {
  static const List<double> _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
  static const double _expandedTopBarHeight = 44.0;
  static const double _miniWidth = 196.0;
  static const double _miniHeight = 110.0;
  static const double _miniEdgeMargin = 12.0;

  bool _showControls = true;
  Timer? _hideControlsTimer;

  bool _isDraggingSlider = false;
  double _dragSliderValue = 0;

  bool _showSeekBadge = false;
  bool _seekBadgeForward = true;
  Timer? _seekBadgeTimer;

  Offset? _miniOffset;
  bool _isDraggingMini = false;

  YouTubePlayerViewMode? _lastMode;
  Orientation? _lastOrientation;
  bool _wasPlaying = false;

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _seekBadgeTimer?.cancel();
    super.dispose();
  }

  void _syncTimersWithSession(YouTubePlayerSession session) {
    if (_lastMode != session.viewMode) {
      if (session.isExpanded || session.isFullscreen) {
        _showControls = true;
        _resetAutoHideTimer(session);
      }
      if (session.isHidden) {
        _miniOffset = null;
      }
    }
    if (session.isPlaying != _wasPlaying) {
      _wasPlaying = session.isPlaying;
      if (session.isPlaying) {
        _resetAutoHideTimer(session);
      } else {
        _hideControlsTimer?.cancel();
      }
    }
  }

  void _resetAutoHideTimer(YouTubePlayerSession session) {
    _hideControlsTimer?.cancel();
    if (!session.isPlaying) return;
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          session.isPlaying &&
          !_isDraggingSlider &&
          !session.isSpeedMenuOpen &&
          !session.isQualityMenuOpen) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls(YouTubePlayerSession session) {
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _resetAutoHideTimer(session);
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _handleRelativeSeek(YouTubePlayerSession session, int deltaSeconds) {
    session.seekRelative(deltaSeconds);
    _seekBadgeTimer?.cancel();
    setState(() {
      _seekBadgeForward = deltaSeconds > 0;
      _showSeekBadge = true;
    });
    _seekBadgeTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showSeekBadge = false);
    });
    _resetAutoHideTimer(session);
  }

  Future<void> _openInYouTubeApp(YouTubePlayerSession session) async {
    final watchUrl =
        session.videoId != null
            ? 'https://www.youtube.com/watch?v=${session.videoId}'
            : session.url;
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

  Future<void> _shareCurrentVideo(YouTubePlayerSession session) async {
    final watchUrl =
        session.videoId != null
            ? 'https://www.youtube.com/watch?v=${session.videoId}'
            : session.url;
    final text =
        session.subtitle.isNotEmpty
            ? '${session.title}\n${session.subtitle}\n$watchUrl'
            : '${session.title}\n$watchUrl';
    await Share.share(text);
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

  String _qualityShortLabel(BuildContext context, String quality) {
    switch (quality) {
      case 'hd1080':
        return '1080p';
      case 'hd720':
        return '720p';
      case 'large':
        return '480p';
      case 'medium':
        return '360p';
      case 'small':
        return '240p';
      case 'auto':
      default:
        return context.tr.radioQualityAuto;
    }
  }

  Offset _clampMiniOffset(
    Offset raw, {
    required double screenW,
    required double screenH,
    required double safeTop,
    required double safeBottom,
  }) {
    final minX = _miniEdgeMargin;
    final maxX = (screenW - _miniWidth - _miniEdgeMargin).clamp(
      minX,
      double.infinity,
    );
    final minY = safeTop + _miniEdgeMargin;
    final maxY = (screenH - safeBottom - 76.0 - _miniHeight).clamp(
      minY,
      double.infinity,
    );
    return Offset(
      raw.dx.clamp(minX, maxX),
      raw.dy.clamp(minY, maxY),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<YouTubePlayerSession>(
      builder: (context, session, _) {
        _syncTimersWithSession(session);

        final mq = MediaQuery.of(context);
        final safeTop = mq.padding.top;
        final safeBottom = mq.padding.bottom;
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        final orientation = mq.orientation;

        final isFullscreenTransition =
            _lastMode != null &&
            ((_lastMode == YouTubePlayerViewMode.fullscreen) !=
                session.isFullscreen);
        final isOrientationChange =
            _lastOrientation != null && _lastOrientation != orientation;

        _lastMode = session.viewMode;
        _lastOrientation = orientation;

        // إيقاف أي أنيميشن عند الدخول/الخروج من ملء الشاشة أو دوران الشاشة
        // لتجنب إعادة تحجيم SurfaceView/WebView عدة فريمات على Skia/HyperOS.
        final animDuration =
            (_isDraggingMini ||
                    isFullscreenTransition ||
                    isOrientationChange ||
                    session.isFullscreen)
                ? Duration.zero
                : const Duration(milliseconds: 220);

        return LayoutBuilder(
          builder: (context, constraints) {
            final screenW =
                constraints.maxWidth.isFinite && constraints.maxWidth > 0
                    ? constraints.maxWidth
                    : mq.size.width;
            final screenH =
                constraints.maxHeight.isFinite && constraints.maxHeight > 0
                    ? constraints.maxHeight
                    : mq.size.height;

            final double maxExpandedH = (screenH * 0.42).clamp(
              120.0,
              double.infinity,
            );
            final double minExpandedH =
                maxExpandedH < 180.0 ? maxExpandedH : 180.0;
            final double expandedVideoH = (screenW * 9 / 16).clamp(
              minExpandedH,
              maxExpandedH,
            );
            final expandedVideoTop = safeTop + _expandedTopBarHeight;

            final defaultMiniOffset = _clampMiniOffset(
              Offset(
                isRtl
                    ? (screenW - _miniWidth - _miniEdgeMargin)
                    : _miniEdgeMargin,
                screenH - safeBottom - 76.0 - _miniHeight,
              ),
              screenW: screenW,
              screenH: screenH,
              safeTop: safeTop,
              safeBottom: safeBottom,
            );
            final activeMiniOffset = _clampMiniOffset(
              _miniOffset ?? defaultMiniOffset,
              screenW: screenW,
              screenH: screenH,
              safeTop: safeTop,
              safeBottom: safeBottom,
            );

            late final double videoTop;
            late final double videoLeft;
            late final double videoWidth;
            late final double videoHeight;

            switch (session.viewMode) {
              case YouTubePlayerViewMode.fullscreen:
                videoTop = 0;
                videoLeft = 0;
                videoWidth = screenW;
                videoHeight = screenH;
                break;
              case YouTubePlayerViewMode.minimized:
                videoTop = activeMiniOffset.dy;
                videoLeft = activeMiniOffset.dx;
                videoWidth = _miniWidth;
                videoHeight = _miniHeight;
                break;
              case YouTubePlayerViewMode.expanded:
              case YouTubePlayerViewMode.hidden:
                videoTop = expandedVideoTop;
                videoLeft = 0;
                videoWidth = screenW;
                videoHeight = expandedVideoH;
                break;
            }

            final showSpeedOverlay =
                session.isSpeedMenuOpen &&
                (session.isExpanded || session.isFullscreen);
            final showQualityOverlay =
                session.isQualityMenuOpen &&
                (session.isExpanded || session.isFullscreen);

            return Stack(
              fit: StackFit.expand,
              children: [
                // 1. خلفية سوداء صلبة تمنع ظهور أي شاشة قديمة أو فراغ أبيض أثناء الدوران/ملء الشاشة
                Positioned.fill(
                  key: const ValueKey('yt_fullscreen_backdrop'),
                  child: IgnorePointer(
                    ignoring: !(session.isFullscreen || session.isExpanded),
                    child: Offstage(
                      offstage: !(session.isFullscreen || session.isExpanded),
                      child: const ColoredBox(color: Colors.black),
                    ),
                  ),
                ),

                // 2. تفاصيل الصفحة الموسعة (تبقى Offstage في fullscreen/minimized)
                Positioned.fill(
                  key: const ValueKey('yt_expanded_body'),
                  child: IgnorePointer(
                    ignoring: !session.isExpanded,
                    child: Offstage(
                      offstage: !session.isExpanded,
                      child: _buildExpandedBody(
                        context,
                        session,
                        safeTop: safeTop,
                        safeBottom: safeBottom,
                        videoHeight: expandedVideoH,
                      ),
                    ),
                  ),
                ),

                // 3. حاوية WebView الموحدة الثابتة عبر AnimatedPositioned (لا يُدمّر أبداً)
                // وفي الوضع المصغر تصبح مستطيل PiP عائماً مضغوطاً 196×110 قابل للسحب.
                AnimatedPositioned(
                  key: const ValueKey('yt_persistent_video_slot'),
                  duration: animDuration,
                  curve: Curves.easeOutCubic,
                  top: videoTop,
                  left: videoLeft,
                  width: videoWidth,
                  height: videoHeight,
                  child: Container(
                    decoration:
                        session.isMinimized
                            ? BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.22),
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            )
                            : null,
                    child: ClipRRect(
                      clipBehavior:
                          session.isMinimized ? Clip.antiAlias : Clip.none,
                      borderRadius:
                          session.isMinimized
                              ? BorderRadius.circular(14)
                              : BorderRadius.zero,
                      child: RepaintBoundary(
                        child: _buildPersistentVideoViewport(
                          context,
                          session,
                          screenW: screenW,
                          screenH: screenH,
                          safeTop: safeTop,
                          safeBottom: safeBottom,
                          defaultMiniOffset: defaultMiniOffset,
                        ),
                      ),
                    ),
                  ),
                ),

                // 4. قائمة اختيار السرعة داخل الـ Overlay
                Positioned.fill(
                  key: const ValueKey('yt_speed_menu_overlay'),
                  child: IgnorePointer(
                    ignoring: !showSpeedOverlay,
                    child: Offstage(
                      offstage: !showSpeedOverlay,
                      child: _buildSpeedMenuOverlay(context, session),
                    ),
                  ),
                ),

                // 5. قائمة اختيار الجودة داخل الـ Overlay
                Positioned.fill(
                  key: const ValueKey('yt_quality_menu_overlay'),
                  child: IgnorePointer(
                    ignoring: !showQualityOverlay,
                    child: Offstage(
                      offstage: !showQualityOverlay,
                      child: _buildQualityMenuOverlay(context, session),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPersistentVideoViewport(
    BuildContext context,
    YouTubePlayerSession session, {
    required double screenW,
    required double screenH,
    required double safeTop,
    required double safeBottom,
    required Offset defaultMiniOffset,
  }) {
    final ctrl = session.controller;

    return Material(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompactViewport =
              session.isMinimized ||
              constraints.maxWidth < 240 ||
              constraints.maxHeight < 140;

          return Stack(
            fit: StackFit.expand,
            children: [
              // الـ WebViewWidget نفسه بمفتاح ثابت دائماً ولا يبتلع نقرات اللمس
              if (ctrl != null && !session.hasError)
                IgnorePointer(
                  ignoring: true,
                  child: _buildPlatformWebView(session, ctrl),
                ),

              if (session.isMinimized)
                _buildFloatingPipOverlay(
                  context,
                  session,
                  screenW: screenW,
                  screenH: screenH,
                  safeTop: safeTop,
                  safeBottom: safeBottom,
                  defaultMiniOffset: defaultMiniOffset,
                )
              else if (!isCompactViewport) ...[
                // مناطق الضغط المزدوج (-10 / +10) والسحب للأسفل للتصغير
                if (!session.hasError)
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragEnd: (details) {
                      final v = details.primaryVelocity ?? 0;
                      if (v > 320) {
                        if (session.isFullscreen) {
                          session.exitFullscreen();
                        } else if (session.isExpanded) {
                          session.minimize();
                        }
                      }
                    },
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: () => _toggleControls(session),
                              onDoubleTap:
                                  () => _handleRelativeSeek(session, -10),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: () => _toggleControls(session),
                              onDoubleTap:
                                  () => _handleRelativeSeek(session, 10),
                            ),
                          ),
                        ],
                      ),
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

                if (!session.hasError && !session.isEndedCountdownActive)
                  IgnorePointer(
                    ignoring: !_showControls,
                    child: AnimatedOpacity(
                      opacity: _showControls ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: _buildVideoControlsOverlay(context, session),
                    ),
                  ),

                if (!session.hasError &&
                    session.isEndedCountdownActive &&
                    session.suggestedNextVideo != null)
                  _buildAutoplayCountdownOverlay(context, session),

                if (session.hasError) _buildErrorOverlay(context, session),
              ],
            ],
          );
        },
      ),
    );
  }

  /// مستطيل PiP عائم مضغوط مثل تطبيق يوتيوب الحديث (196×110)
  Widget _buildFloatingPipOverlay(
    BuildContext context,
    YouTubePlayerSession session, {
    required double screenW,
    required double screenH,
    required double safeTop,
    required double safeBottom,
    required Offset defaultMiniOffset,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: session.expand,
      onPanStart: (_) {
        setState(() {
          _isDraggingMini = true;
          _miniOffset ??= defaultMiniOffset;
        });
      },
      onPanUpdate: (details) {
        final current = _miniOffset ?? defaultMiniOffset;
        setState(() {
          _miniOffset = _clampMiniOffset(
            current + details.delta,
            screenW: screenW,
            screenH: screenH,
            safeTop: safeTop,
            safeBottom: safeBottom,
          );
        });
      },
      onPanEnd: (details) {
        final vy = details.velocity.pixelsPerSecond.dy;
        if (vy > 450) {
          setState(() => _isDraggingMini = false);
          unawaited(session.close());
          return;
        }
        final current = _miniOffset ?? defaultMiniOffset;
        final centerX = current.dx + _miniWidth / 2;
        final snapLeft =
            centerX < screenW / 2
                ? _miniEdgeMargin
                : (screenW - _miniWidth - _miniEdgeMargin);
        setState(() {
          _isDraggingMini = false;
          _miniOffset = _clampMiniOffset(
            Offset(snapLeft, current.dy),
            screenW: screenW,
            screenH: screenH,
            safeTop: safeTop,
            safeBottom: safeBottom,
          );
        });
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // تدرج خفيف لوضوح أزرار PiP فوق الفيديو الحي
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.45),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.42),
                ],
                stops: const [0.0, 0.48, 1.0],
              ),
            ),
          ),

          // زر التكبير في الزاوية العلوية البادئة
          PositionedDirectional(
            top: 2,
            start: 2,
            child: _PipCornerButton(
              icon: Icons.open_in_full_rounded,
              onTap: session.expand,
            ),
          ),

          // زر الإغلاق ✕ في الزاوية العلوية المقابلة
          PositionedDirectional(
            top: 2,
            end: 2,
            child: _PipCornerButton(
              icon: Icons.close_rounded,
              onTap: () => unawaited(session.close()),
            ),
          ),

          // زر التشغيل/الإيقاف أو مؤشر التحميل في المنتصف
          Center(
            child:
                session.hasError
                    ? const Icon(
                      Icons.error_outline_rounded,
                      color: Colors.redAccent,
                      size: 26,
                    )
                    : session.isBuffering
                    ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                    : GestureDetector(
                      onTap: session.togglePlayPause,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          session.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
          ),

          // شريط تقدم رفيع أسفل مستطيل PiP (يعيد بناء الشريط فقط كل 500ms)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<YouTubePlaybackTick>(
              valueListenable: session.tickNotifier,
              builder: (_, tick, _) {
                final pipProgress =
                    tick.durationSeconds > 0
                        ? (tick.currentSeconds / tick.durationSeconds).clamp(
                          0.0,
                          1.0,
                        )
                        : 0.0;
                return LinearProgressIndicator(
                  value: tick.durationSeconds > 0 ? pipProgress : null,
                  minHeight: 2.5,
                  backgroundColor: Colors.white.withValues(alpha: 0.22),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    session.primaryColor,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedBody(
    BuildContext context,
    YouTubePlayerSession session, {
    required double safeTop,
    required double safeBottom,
    required double videoHeight,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F0F0F) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1A1F2E) : const Color(0xFFF6F7F9);
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    final subColor = isDark ? const Color(0xFFAAAAAA) : const Color(0xFF606060);
    final borderColor =
        isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFE5E7EB);

    return Material(
      color: bgColor,
      child: Column(
        children: [
          // شريط علوي أنيق مع زر تصغير للنافذة العائمة ⌄ وزر إغلاق
          Container(
            padding: EdgeInsets.only(top: safeTop, left: 8, right: 8),
            height: safeTop + _expandedTopBarHeight,
            color: Colors.black,
            child: Row(
              children: [
                IconButton(
                  onPressed: session.minimize,
                  icon: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
                Expanded(
                  child: Text(
                    session.subtitle.isNotEmpty
                        ? session.subtitle
                        : session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.cairo(
                      color: Colors.white70,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => unawaited(session.close()),
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white70,
                    size: 21,
                  ),
                ),
              ],
            ),
          ),

          // فراغ محجوز لمنطقة الفيديو (تملأها حاوية AnimatedPositioned)
          SizedBox(height: videoHeight),

          // تفاصيل الفيديو وقائمة "المزيد من الفيديوهات"
          Expanded(
            child: RepaintBoundary(
              child: CustomScrollView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: _buildTitleAndChannelSection(
                    session,
                    textColor: textColor,
                    subColor: subColor,
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildQuickActionsBar(
                    context,
                    session,
                    cardBg: cardBg,
                    textColor: textColor,
                    borderColor: borderColor,
                  ),
                ),
                if (session.isChannelVideo && (session.videoId ?? '').isNotEmpty)
                  SliverToBoxAdapter(
                    child: YouTubeChannelDetailsSection(
                      session: session,
                      videoId: session.videoId!,
                      channelId: session.channelId,
                      channelTitle: session.subtitle,
                      viewCount: session.viewCount,
                      channelAvatarUrl: session.channelAvatarUrl,
                      channelSubscribers: session.channelSubscribers,
                      navigatorKey: widget.navigatorKey,
                      cardBg: cardBg,
                      textColor: textColor,
                      subColor: subColor,
                      borderColor: borderColor,
                      bottomPadding: safeBottom,
                    ),
                  )
                else if (session.playlist.length > 1)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.playlist_play_rounded,
                            color: session.primaryColor,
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
                            '${session.currentIndex + 1} / ${session.playlist.length}',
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
                if (!session.isChannelVideo && session.playlist.length > 1)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      safeBottom + 24,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _buildPlaylistRow(
                          session: session,
                          index: index,
                          item: session.playlist[index],
                          isActive: index == session.currentIndex,
                          cardBg: cardBg,
                          textColor: textColor,
                          subColor: subColor,
                          borderColor: borderColor,
                        ),
                        childCount: session.playlist.length,
                      ),
                    ),
                  )
                else if (!session.isChannelVideo)
                  SliverToBoxAdapter(
                    child: SizedBox(height: safeBottom + 24),
                  ),
              ],
            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoControlsOverlay(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _toggleControls(session),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.72),
              Colors.black.withValues(alpha: 0.14),
              Colors.black.withValues(alpha: 0.24),
              Colors.black.withValues(alpha: 0.80),
            ],
            stops: const [0.0, 0.28, 0.65, 1.0],
          ),
        ),
        child: SafeArea(
          top: session.isFullscreen,
          bottom: session.isFullscreen,
          child: LayoutBuilder(
            builder: (context, ctrlConstraints) {
              final compactControls = ctrlConstraints.maxHeight < 185;
              final double centerBtnSize = compactControls ? 40 : 56;
              final double centerIconSize = compactControls ? 24 : 32;

              return Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      8,
                      compactControls ? 0 : 4,
                      8,
                      compactControls ? 0 : 2,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          visualDensity:
                              compactControls
                                  ? VisualDensity.compact
                                  : VisualDensity.standard,
                          onPressed: () {
                            if (session.isFullscreen) {
                              session.exitFullscreen();
                            } else {
                              session.minimize();
                            }
                          },
                          icon: Icon(
                            session.isFullscreen
                                ? Icons.arrow_back_ios_new_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                            size:
                                session.isFullscreen
                                    ? 19
                                    : (compactControls ? 21 : 24),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            session.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              color: Colors.white,
                              fontSize: compactControls ? 12 : 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity:
                              compactControls
                                  ? VisualDensity.compact
                                  : VisualDensity.standard,
                          onPressed: session.toggleFullscreen,
                          icon: Icon(
                            session.isFullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            color: Colors.white,
                            size: compactControls ? 20 : 22,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (session.playlist.length > 1)
                        IconButton(
                          visualDensity:
                              compactControls
                                  ? VisualDensity.compact
                                  : VisualDensity.standard,
                          onPressed:
                              session.hasPrevious
                                  ? () => session.playAtIndex(
                                    session.currentIndex - 1,
                                  )
                                  : null,
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            color:
                                session.hasPrevious
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.35),
                            size: compactControls ? 26 : 32,
                          ),
                        ),
                      if (session.playlist.length > 1)
                        const SizedBox(width: 18),
                      GestureDetector(
                        onTap: () {
                          session.togglePlayPause();
                          _resetAutoHideTimer(session);
                        },
                        child: Container(
                          width: centerBtnSize,
                          height: centerBtnSize,
                          decoration: BoxDecoration(
                            color: session.primaryColor.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.35),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child:
                              session.isBuffering
                                  ? Padding(
                                    padding: EdgeInsets.all(
                                      compactControls ? 10 : 15,
                                    ),
                                    child: const CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                  : Icon(
                                    session.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: centerIconSize,
                                  ),
                        ),
                      ),
                      if (session.playlist.length > 1)
                        const SizedBox(width: 18),
                      if (session.playlist.length > 1)
                        IconButton(
                          visualDensity:
                              compactControls
                                  ? VisualDensity.compact
                                  : VisualDensity.standard,
                          onPressed:
                              session.hasNext
                                  ? () => session.playAtIndex(
                                    session.currentIndex + 1,
                                  )
                                  : null,
                          icon: Icon(
                            Icons.skip_next_rounded,
                            color:
                                session.hasNext
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.35),
                            size: compactControls ? 26 : 32,
                          ),
                        ),
                    ],
                  ),

                  const Spacer(),

                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        12,
                        0,
                        8,
                        compactControls ? 2 : 4,
                      ),
                      child: ValueListenableBuilder<YouTubePlaybackTick>(
                        valueListenable: session.tickNotifier,
                        builder: (context, tick, _) {
                          final tickMaxVal =
                              tick.durationSeconds > 0
                                  ? tick.durationSeconds
                                  : 1.0;
                          final tickSliderVal =
                              _isDraggingSlider
                                  ? _dragSliderValue.clamp(0.0, tickMaxVal)
                                  : tick.currentSeconds.clamp(0.0, tickMaxVal);
                          return Column(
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
                                  activeTrackColor: session.primaryColor,
                                  secondaryActiveTrackColor: Colors.white60,
                                  inactiveTrackColor: Colors.white30,
                                  thumbColor: Colors.white,
                                ),
                                child: Slider(
                                  value: tickSliderVal,
                                  secondaryTrackValue: tick.bufferedSeconds
                                      .clamp(0.0, tickMaxVal),
                                  min: 0.0,
                                  max: tickMaxVal,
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
                                    session.seekTo(v);
                                    _resetAutoHideTimer(session);
                                  },
                                ),
                              ),
                              Row(
                                children: [
                                  Text(
                                    '${_formatSeconds(tickSliderVal)} / ${_formatSeconds(tick.durationSeconds)}',
                                    style: GoogleFonts.poppins(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const Spacer(),
                                  InkWell(
                                    onTap: () {
                                      session.toggleMute();
                                      _resetAutoHideTimer(session);
                                    },
                                    borderRadius: BorderRadius.circular(16),
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(
                                        session.isMuted
                                            ? Icons.volume_off_rounded
                                            : Icons.volume_up_rounded,
                                        color: Colors.white,
                                        size: 19,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () {
                                      unawaited(session.toggleCaptions());
                                      _resetAutoHideTimer(session);
                                    },
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            session.captionsEnabled
                                                ? Colors.white.withValues(
                                                  alpha: 0.34,
                                                )
                                                : Colors.white.withValues(
                                                  alpha: 0.14,
                                                ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        session.captionsEnabled
                                            ? Icons.closed_caption_rounded
                                            : Icons.closed_caption_off_rounded,
                                        color: Colors.white,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () {
                                      _hideControlsTimer?.cancel();
                                      session.setQualityMenuOpen(true);
                                    },
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.16,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.hd_rounded,
                                            color: Colors.white,
                                            size: 14,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            _qualityShortLabel(
                                              context,
                                              session.selectedQuality,
                                            ),
                                            style: GoogleFonts.cairo(
                                              color: Colors.white,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () {
                                      _hideControlsTimer?.cancel();
                                      session.setSpeedMenuOpen(true);
                                    },
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.16,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${session.playbackRate == 1.0 ? '1' : session.playbackRate}x',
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
                                    onTap: session.toggleFullscreen,
                                    borderRadius: BorderRadius.circular(16),
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(
                                        session.isFullscreen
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
                          );
                        },
                      ),
                    ),
                  ),
            ],
          );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildAutoplayCountdownOverlay(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    final next = session.suggestedNextVideo!;
    final thumbUrl =
        next.thumbnail.isNotEmpty
            ? next.thumbnail
            : 'https://i.ytimg.com/vi/${next.id}/mqdefault.jpg';

    return Container(
      color: Colors.black.withValues(alpha: 0.86),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'سيبدأ الفيديو التالي خلال ${session.endedCountdownSeconds} ثانية',
                style: GoogleFonts.cairo(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 112,
                      height: 63,
                      child: CachedImageWidget(
                        imageUrl: thumbUrl,
                        width: 112,
                        height: 63,
                        fit: BoxFit.cover,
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
                          next.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                          ),
                        ),
                        if (next.channelTitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            next.channelTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value:
                      ((YouTubePlayerSession.autoplayCountdownStart -
                                  session.endedCountdownSeconds) /
                              YouTubePlayerSession.autoplayCountdownStart)
                          .clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: Colors.white24,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    session.primaryColor,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: session.cancelAutoplayCountdown,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: Text(
                      'إلغاء',
                      style: GoogleFonts.cairo(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: session.playSuggestedNextNow,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(
                      'تشغيل الآن',
                      style: GoogleFonts.cairo(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    final isNetworkError =
        session.errorKind == YouTubeErrorKind.networkOrTimeout;
    final errorMessage = switch (session.errorKind) {
      YouTubeErrorKind.embedBlocked => context.tr.radioYoutubeEmbedBlocked,
      YouTubeErrorKind.notFound => 'الفيديو غير متاح أو تم حذفه من يوتيوب',
      YouTubeErrorKind.invalidId => context.tr.radioYoutubeInvalidUrl,
      YouTubeErrorKind.networkOrTimeout =>
        'بطء أو انقطاع في الاتصال — تحقق من الإنترنت وأعد المحاولة',
      YouTubeErrorKind.none => context.tr.radioYoutubeEmbedBlocked,
    };

    return Container(
      color: const Color(0xFF0B0E14),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () {
                  if (session.isFullscreen) {
                    session.exitFullscreen();
                  } else {
                    session.minimize();
                  }
                },
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => unawaited(session.close()),
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
              ),
            ],
          ),
          const Spacer(),
          Icon(
            isNetworkError
                ? Icons.wifi_off_rounded
                : Icons.ondemand_video_rounded,
            color: isNetworkError ? Colors.amberAccent : Colors.redAccent,
            size: 38,
          ),
          const SizedBox(height: 8),
          Text(
            errorMessage,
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
              if (isNetworkError) ...[
                ElevatedButton.icon(
                  onPressed: session.retryCurrent,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: session.primaryColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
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
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => _openInYouTubeApp(session),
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
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(
                    context.tr.radioOpenInYoutube,
                    style: GoogleFonts.cairo(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ] else ...[
                ElevatedButton.icon(
                  onPressed: () => _openInYouTubeApp(session),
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
                  onPressed: session.retryCurrent,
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
            ],
          ),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildSpeedMenuOverlay(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        onTap: session.closeSpeedMenu,
        child: Container(
          color: Colors.black.withValues(alpha: 0.55),
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.of(context).padding.bottom + 20,
              ),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A1F2E) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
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
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children:
                        _speeds.map((s) {
                          final selected =
                              (session.playbackRate - s).abs() < 0.05;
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
                            selectedColor: session.primaryColor,
                            onSelected: (_) {
                              session.setPlaybackRate(s);
                              session.closeSpeedMenu();
                              _resetAutoHideTimer(session);
                            },
                          );
                        }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQualityMenuOverlay(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        onTap: session.closeQualityMenu,
        child: Container(
          color: Colors.black.withValues(alpha: 0.55),
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.of(context).padding.bottom + 20,
              ),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A1F2E) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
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
                    context.tr.radioQualityLabel,
                    style: GoogleFonts.cairo(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children:
                        YouTubePlayerSession.availableQualities.map((q) {
                          final selected = session.selectedQuality == q;
                          return ChoiceChip(
                            label: Text(
                              _qualityShortLabel(context, q),
                              style: GoogleFonts.cairo(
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
                            selectedColor: session.primaryColor,
                            onSelected: (_) {
                              unawaited(session.setQuality(q));
                              _resetAutoHideTimer(session);
                            },
                          );
                        }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitleAndChannelSection(
    YouTubePlayerSession session, {
    required Color textColor,
    required Color subColor,
  }) {
    final dateStr = _formatPublishedDate(session.publishedAt);
    final channelText = session.subtitle;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            session.title,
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
              if (channelText.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: session.primaryColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.podcasts_rounded,
                        size: 14,
                        color: session.primaryColor,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        channelText,
                        style: GoogleFonts.cairo(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: session.primaryColor,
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

  Widget _buildQuickActionsBar(
    BuildContext context,
    YouTubePlayerSession session, {
    required Color cardBg,
    required Color textColor,
    required Color borderColor,
  }) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          _OverlayActionPill(
            icon: Icons.share_rounded,
            label: context.tr.radioShare,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: () => _shareCurrentVideo(session),
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon: Icons.open_in_new_rounded,
            label: context.tr.radioOpenInYoutube,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: () => _openInYouTubeApp(session),
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon:
                session.captionsEnabled
                    ? Icons.closed_caption_rounded
                    : Icons.closed_caption_off_rounded,
            label:
                session.captionsEnabled ? 'الترجمة: تشغيل' : 'الترجمة: إيقاف',
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: () => unawaited(session.toggleCaptions()),
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon: Icons.hd_rounded,
            label:
                '${context.tr.radioQualityLabel}: ${_qualityShortLabel(context, session.selectedQuality)}',
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: () => session.setQualityMenuOpen(true),
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon: Icons.speed_rounded,
            label:
                '${context.tr.radioSpeedLabel} ${session.playbackRate == 1.0 ? '1' : session.playbackRate}x',
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: () => session.setSpeedMenuOpen(true),
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon: Icons.fullscreen_rounded,
            label: context.tr.radioFullscreen,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: session.enterFullscreen,
          ),
          const SizedBox(width: 8),
          _OverlayActionPill(
            icon: Icons.picture_in_picture_alt_rounded,
            label: context.tr.radioMinimize,
            cardBg: cardBg,
            textColor: textColor,
            borderColor: borderColor,
            onTap: session.minimize,
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistRow({
    required YouTubePlayerSession session,
    required int index,
    required RecitationSubItem item,
    required bool isActive,
    required Color cardBg,
    required Color textColor,
    required Color subColor,
    required Color borderColor,
  }) {
    final vidId =
        YouTubePlayerSession.extractYouTubeVideoId(item.videoUrl ?? '') ??
        extractYouTubeIdFromUrl(item.imageUrl);
    final thumbUrl =
        vidId != null
            ? youtubeHdThumbnail(vidId)
            : (CachedImageWidget.isValidImageUrl(item.imageUrl)
                ? item.imageUrl
                : null);
    final fallbackThumbUrl =
        vidId != null ? youtubeFallbackThumbnail(vidId) : null;
    final dateStr = _formatPublishedDate(item.publishedAt);

    return GestureDetector(
      onTap: () => session.playAtIndex(index),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color:
              isActive
                  ? session.primaryColor.withValues(alpha: 0.12)
                  : cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color:
                isActive
                    ? session.primaryColor.withValues(alpha: 0.55)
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
                        fallbackImageUrl: fallbackThumbUrl,
                        width: 112,
                        height: 64,
                        fit: BoxFit.cover,
                      )
                    else
                      Container(
                        color: session.primaryColor.withValues(alpha: 0.15),
                        child: Icon(
                          Icons.play_circle_filled_rounded,
                          color: session.primaryColor,
                        ),
                      ),
                    if (isActive)
                      Container(
                        color: Colors.black.withValues(alpha: 0.45),
                        child: Icon(
                          session.isPlaying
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
                      color: isActive ? session.primaryColor : textColor,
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
                              : session.subtitle,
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

  Widget _buildPlatformWebView(
    YouTubePlayerSession session,
    WebViewController ctrl,
  ) {
    final platformCtrl = ctrl.platform;
    if (platformCtrl is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        key: session.webViewKey,
        params: AndroidWebViewWidgetCreationParams(
          controller: platformCtrl,
          displayWithHybridComposition: true,
        ),
      );
    }
    return WebViewWidget(key: session.webViewKey, controller: ctrl);
  }
}

class _PipCornerButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _PipCornerButton({
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.58),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: 16,
            ),
          ),
        ),
      ),
    );
  }
}

class _OverlayActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color cardBg;
  final Color textColor;
  final Color borderColor;
  final VoidCallback onTap;

  const _OverlayActionPill({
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
