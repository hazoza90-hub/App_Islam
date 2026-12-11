// lib/screens/radio/video/widgets/global_youtube_player_overlay.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../models/recitation_models.dart';
import '../../widgets/cached_image_widget.dart';
import '../services/youtube_player_session.dart';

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
          const Positioned.fill(
            key: ValueKey('yt_overlay_host'),
            child: _YtOverlayHost(),
          ),
      ],
    );
  }
}

/// يوفر Overlay مستقلاً لطبقة اليوتيوب حتى تعمل Slider و ChoiceChip و Tooltip
/// بسلاسة فوق MaterialApp.builder بدون الحاجة لـ Navigator.
class _YtOverlayHost extends StatefulWidget {
  const _YtOverlayHost();

  @override
  State<_YtOverlayHost> createState() => _YtOverlayHostState();
}

class _YtOverlayHostState extends State<_YtOverlayHost> {
  late final OverlayEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = OverlayEntry(
      builder: (_) => const _YouTubeOverlayContent(),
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
  const _YouTubeOverlayContent();

  @override
  State<_YouTubeOverlayContent> createState() =>
      _YouTubeOverlayContentState();
}

class _YouTubeOverlayContentState extends State<_YouTubeOverlayContent> {
  static const List<double> _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
  static const double _expandedTopBarHeight = 44.0;
  static const double _miniPlayerHeight = 70.0;
  static const double _miniPreviewWidth = 114.0;
  static const double _miniPreviewHeight = 64.0;

  bool _showControls = true;
  Timer? _hideControlsTimer;

  bool _isDraggingSlider = false;
  double _dragSliderValue = 0;

  bool _showSeekBadge = false;
  bool _seekBadgeForward = true;
  Timer? _seekBadgeTimer;

  YouTubePlayerViewMode? _lastMode;
  bool _wasPlaying = false;

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _seekBadgeTimer?.cancel();
    super.dispose();
  }

  void _syncTimersWithSession(YouTubePlayerSession session) {
    if (_lastMode != session.viewMode) {
      _lastMode = session.viewMode;
      if (session.isExpanded || session.isFullscreen) {
        _showControls = true;
        _resetAutoHideTimer(session);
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
          !session.isSpeedMenuOpen) {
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

  @override
  Widget build(BuildContext context) {
    return Consumer<YouTubePlayerSession>(
      builder: (context, session, _) {
        _syncTimersWithSession(session);

        final mq = MediaQuery.of(context);
        final screenW = mq.size.width;
        final screenH = mq.size.height;
        final safeTop = mq.padding.top;
        final safeBottom = mq.padding.bottom;
        final isRtl = Directionality.of(context) == TextDirection.rtl;

        final expandedVideoH = (screenW * 9 / 16).clamp(180.0, screenH * 0.42);
        final expandedVideoTop = safeTop + _expandedTopBarHeight;

        final miniBottomOffset = safeBottom + 76.0;
        final miniBarTop = (screenH - miniBottomOffset - _miniPlayerHeight)
            .clamp(safeTop + 12.0, screenH - _miniPlayerHeight);
        final miniPreviewLeft =
            isRtl ? (screenW - 12.0 - _miniPreviewWidth - 2.0) : (12.0 + 2.0);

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
            videoTop = miniBarTop + 2.0;
            videoLeft = miniPreviewLeft;
            videoWidth = _miniPreviewWidth;
            videoHeight = _miniPreviewHeight;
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

        return Stack(
          fit: StackFit.expand,
          children: [
            // 1. خلفية وتفاصيل الصفحة الموسعة (تبقى Offstage في fullscreen/minimized)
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

            // 2. شريط النافذة المصغرة العائمة (ثابت المكان بمفتاح ثابت)
            Positioned(
              key: const ValueKey('yt_minimized_chrome'),
              left: 12,
              right: 12,
              bottom: miniBottomOffset,
              height: _miniPlayerHeight,
              child: IgnorePointer(
                ignoring: !session.isMinimized,
                child: Offstage(
                  offstage: !session.isMinimized,
                  child: _buildMinimizedChrome(context, session, isRtl),
                ),
              ),
            ),

            // 3. حاوية WebView الموحدة الثابتة عبر AnimatedPositioned (لا يُدمّر أبداً)
            AnimatedPositioned(
              key: const ValueKey('yt_persistent_video_slot'),
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              top: videoTop,
              left: videoLeft,
              width: videoWidth,
              height: videoHeight,
              child: ClipRRect(
                borderRadius:
                    session.isMinimized
                        ? BorderRadius.circular(10)
                        : BorderRadius.zero,
                child: _buildPersistentVideoViewport(context, session),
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
          ],
        );
      },
    );
  }

  Widget _buildPersistentVideoViewport(
    BuildContext context,
    YouTubePlayerSession session,
  ) {
    final ctrl = session.controller;

    return Material(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // إخفاء أزرار التحكم الكاملة أثناء صغر الإطار (في التصغير أو بداية أنيميشن التكبير)
          // لمنع أي RenderFlex overflow أثناء حركة AnimatedPositioned.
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
                  child: WebViewWidget(key: session.webViewKey, controller: ctrl),
                ),

              if (session.isMinimized)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: session.expand,
                  onVerticalDragEnd: (details) {
                    if ((details.primaryVelocity ?? 0) > 250) {
                      unawaited(session.close());
                    } else if ((details.primaryVelocity ?? 0) < -250) {
                      session.expand();
                    }
                  },
                  child: Container(
                    color: Colors.transparent,
                    alignment: Alignment.center,
                    child:
                        session.hasError
                            ? const Icon(
                              Icons.error_outline_rounded,
                              color: Colors.redAccent,
                              size: 22,
                            )
                            : session.isBuffering
                            ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white70,
                              ),
                            )
                            : null,
                  ),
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

                if (!session.hasError)
                  IgnorePointer(
                    ignoring: !_showControls,
                    child: AnimatedOpacity(
                      opacity: _showControls ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: _buildVideoControlsOverlay(context, session),
                    ),
                  ),

                if (session.hasError) _buildErrorOverlay(context, session),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildMinimizedChrome(
    BuildContext context,
    YouTubePlayerSession session,
    bool isRtl,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF151C28) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    final subColor = isDark ? Colors.white60 : Colors.black54;
    final progress =
        session.durationSeconds > 0
            ? (session.currentSeconds / session.durationSeconds).clamp(0.0, 1.0)
            : 0.0;

    final infoAndControls = Expanded(
      child: Row(
        children: [
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.cairo(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: textColor,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  session.subtitle.isNotEmpty
                      ? session.subtitle
                      : context.tr.radioYoutubeBadge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.cairo(
                    fontSize: 10.5,
                    color: subColor,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          if (session.isBuffering)
            SizedBox(
              width: 36,
              height: 36,
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: session.primaryColor,
                ),
              ),
            )
          else
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: session.togglePlayPause,
              icon: Icon(
                session.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                color: textColor,
                size: 26,
              ),
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(session.close()),
            icon: Icon(
              Icons.close_rounded,
              color: subColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );

    return GestureDetector(
      onTap: session.expand,
      onVerticalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v > 250) {
          unawaited(session.close());
        } else if (v < -250) {
          session.expand();
        }
      },
      child: Material(
        color: Colors.transparent,
        elevation: 12,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: session.primaryColor.withValues(alpha: 0.35),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      // حجز مساحة المعاينة الحية في الطرف البادئ (تُعرض فوقها WebViewWidget)
                      const SizedBox(width: _miniPreviewWidth + 2.0),
                      infoAndControls,
                    ],
                  ),
                ),
                LinearProgressIndicator(
                  value: session.durationSeconds > 0 ? progress : null,
                  minHeight: 2.5,
                  backgroundColor: session.primaryColor.withValues(alpha: 0.14),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    session.primaryColor,
                  ),
                ),
              ],
            ),
          ),
        ),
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
                if (session.playlist.length > 1)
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
                if (session.playlist.length > 1)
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
                else
                  SliverToBoxAdapter(
                    child: SizedBox(height: safeBottom + 24),
                  ),
              ],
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
    final maxVal =
        session.durationSeconds > 0 ? session.durationSeconds : 1.0;
    final sliderVal =
        _isDraggingSlider
            ? _dragSliderValue.clamp(0.0, maxVal)
            : session.currentSeconds.clamp(0.0, maxVal);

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
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                child: Row(
                  children: [
                    IconButton(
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
                        size: session.isFullscreen ? 19 : 24,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        session.title,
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
                      onPressed: session.toggleFullscreen,
                      icon: Icon(
                        session.isFullscreen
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

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (session.playlist.length > 1)
                    IconButton(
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
                        size: 32,
                      ),
                    ),
                  if (session.playlist.length > 1) const SizedBox(width: 18),
                  GestureDetector(
                    onTap: () {
                      session.togglePlayPause();
                      _resetAutoHideTimer(session);
                    },
                    child: Container(
                      width: 56,
                      height: 56,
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
                              ? const Padding(
                                padding: EdgeInsets.all(15),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                              : Icon(
                                session.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                    ),
                  ),
                  if (session.playlist.length > 1) const SizedBox(width: 18),
                  if (session.playlist.length > 1)
                    IconButton(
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
                        size: 32,
                      ),
                    ),
                ],
              ),

              const Spacer(),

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
                          activeTrackColor: session.primaryColor,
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
                            session.seekTo(v);
                            _resetAutoHideTimer(session);
                          },
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '${_formatSeconds(sliderVal)} / ${_formatSeconds(session.durationSeconds)}',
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
                                color: Colors.white.withValues(alpha: 0.16),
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
                  ),
                ),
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
    final vidId = YouTubePlayerSession.extractYouTubeVideoId(
      item.videoUrl ?? '',
    );
    final thumbUrl =
        CachedImageWidget.isValidImageUrl(item.imageUrl)
            ? item.imageUrl
            : (vidId != null
                ? 'https://i.ytimg.com/vi/$vidId/hqdefault.jpg'
                : null);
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
