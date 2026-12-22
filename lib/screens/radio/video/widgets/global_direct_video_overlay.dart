// lib/screens/radio/video/widgets/global_direct_video_overlay.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../services/direct_video_player_session.dart';
import '../services/smart_video_controller.dart';
import '../video_feed_screen.dart';
import '../video_player_screen.dart';
import '../../widgets_recitations_screen/rec_item_player_screen.dart';

/// Draggable floating PiP mini-player overlay for non-YouTube (Media3 ExoPlayer)
/// videos. Renders the live Flutter `Texture` without recreating the controller.
class GlobalDirectVideoOverlay extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  const GlobalDirectVideoOverlay({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  @override
  State<GlobalDirectVideoOverlay> createState() =>
      _GlobalDirectVideoOverlayState();
}

class _GlobalDirectVideoOverlayState extends State<GlobalDirectVideoOverlay> {
  static const double _cardWidth = 204.0;
  static const double _cardHeight = 115.0;
  static const double _edgeMargin = 12.0;

  Offset? _offset;
  bool _isDragging = false;

  Offset _clampOffset(
    Offset raw, {
    required Size screenSize,
    required EdgeInsets safePadding,
  }) {
    final minX = safePadding.left + _edgeMargin;
    final maxX = (screenSize.width - safePadding.right - _edgeMargin - _cardWidth)
        .clamp(minX, double.infinity);
    final minY = safePadding.top + _edgeMargin;
    final maxY = (screenSize.height -
            safePadding.bottom -
            _edgeMargin -
            _cardHeight -
            74.0)
        .clamp(minY, double.infinity);
    return Offset(raw.dx.clamp(minX, maxX), raw.dy.clamp(minY, maxY));
  }

  Offset _snapToHorizontalEdge(
    Offset raw, {
    required Size screenSize,
    required EdgeInsets safePadding,
  }) {
    final clamped = _clampOffset(
      raw,
      screenSize: screenSize,
      safePadding: safePadding,
    );
    final centerX = clamped.dx + (_cardWidth / 2);
    final minX = safePadding.left + _edgeMargin;
    final maxX = (screenSize.width - safePadding.right - _edgeMargin - _cardWidth)
        .clamp(minX, double.infinity);
    final targetX = centerX < screenSize.width / 2 ? minX : maxX;
    return Offset(targetX, clamped.dy);
  }

  Offset _defaultOffset({
    required Size screenSize,
    required EdgeInsets safePadding,
    required TextDirection textDirection,
  }) {
    final isRtl = textDirection == TextDirection.rtl;
    final startX =
        isRtl
            ? safePadding.left + _edgeMargin
            : screenSize.width - safePadding.right - _edgeMargin - _cardWidth;
    final startY =
        screenSize.height - safePadding.bottom - _cardHeight - 92.0;
    return _clampOffset(
      Offset(startX, startY),
      screenSize: screenSize,
      safePadding: safePadding,
    );
  }

  void _handleExpand(DirectVideoPlayerSession session) {
    final nav = widget.navigatorKey.currentState;
    if (nav == null) return;

    final payload = session.takePayloadForExpand();
    if (payload == null) return;

    final Route<void> route;
    switch (payload.sourceType) {
      case DirectVideoSourceType.videoFeed:
        route = MaterialPageRoute<void>(
          builder:
              (_) => VideoFeedScreen(
                videos: payload.feedVideos,
                initialIndex: payload.feedIndex,
                primary: payload.primaryColor,
                categoryTitle: payload.feedCategoryTitle,
                initialController: payload.controller,
              ),
        );
        break;
      case DirectVideoSourceType.recItemVideo:
        final recItem = payload.recItem;
        final station = payload.station;
        if (recItem != null && station != null) {
          route = MaterialPageRoute<void>(
            builder:
                (_) => RecItemPlayerScreen(
                  item: recItem,
                  primary: payload.primaryColor,
                  station: station,
                  isLocal: payload.isLocal,
                  videoUrl: payload.videoUrl,
                  videoSource: payload.videoSource,
                  fromPlaylist: payload.fromPlaylist,
                  initialVideoController: payload.controller,
                  initialVideoTab: payload.initialVideoTab,
                ),
          );
        } else {
          route = MaterialPageRoute<void>(
            builder:
                (_) => VideoPlayerScreen(
                  item: payload.item,
                  primary: payload.primaryColor,
                  initialController: payload.controller,
                ),
          );
        }
        break;
      case DirectVideoSourceType.videoPlayer:
      case DirectVideoSourceType.none:
        route = MaterialPageRoute<void>(
          builder:
              (_) => VideoPlayerScreen(
                item: payload.item,
                primary: payload.primaryColor,
                initialController: payload.controller,
              ),
        );
        break;
    }

    _offset = null;
    nav.push(route);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Consumer<DirectVideoPlayerSession>(
          builder: (context, session, _) {
            final c = session.controller;
            if (!session.isVisible || c == null || c.isDisposed) {
              _offset = null;
              return const SizedBox.shrink();
            }

            final mq = MediaQuery.of(context);
            final screenSize = mq.size;
            final safePadding = mq.padding;
            final textDirection = Directionality.of(context);

            final rawPos =
                _offset ??
                _defaultOffset(
                  screenSize: screenSize,
                  safePadding: safePadding,
                  textDirection: textDirection,
                );
            final pos = _clampOffset(
              rawPos,
              screenSize: screenSize,
              safePadding: safePadding,
            );

            return AnimatedPositioned(
              key: const ValueKey('direct_video_mini_slot'),
              duration:
                  _isDragging
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              left: pos.dx,
              top: pos.dy,
              width: _cardWidth,
              height: _cardHeight,
              child: Material(
                color: Colors.transparent,
                elevation: 14,
                borderRadius: BorderRadius.circular(14),
                child: GestureDetector(
                  onTap: () => _handleExpand(session),
                  onPanStart: (_) => setState(() => _isDragging = true),
                  onPanUpdate: (details) {
                    setState(() {
                      _offset = _clampOffset(
                        pos + details.delta,
                        screenSize: screenSize,
                        safePadding: safePadding,
                      );
                    });
                  },
                  onPanEnd: (_) {
                    setState(() {
                      _isDragging = false;
                      _offset = _snapToHorizontalEdge(
                        _offset ?? pos,
                        screenSize: screenSize,
                        safePadding: safePadding,
                      );
                    });
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: session.primaryColor.withValues(alpha: 0.65),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _DirectMiniCardBody(
                      controller: c,
                      session: session,
                      onExpand: () => _handleExpand(session),
                      onClose: () => session.close(clearPairedAudio: true),
                      onTogglePlayPause: session.togglePlayPause,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _DirectMiniCardBody extends StatelessWidget {
  final SmartVideoController controller;
  final DirectVideoPlayerSession session;
  final VoidCallback onExpand;
  final VoidCallback onClose;
  final VoidCallback onTogglePlayPause;

  const _DirectMiniCardBody({
    required this.controller,
    required this.session,
    required this.onExpand,
    required this.onClose,
    required this.onTogglePlayPause,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Live video texture subtree (or compact audio card when video track is disabled)
        ListenableBuilder(
          listenable: controller,
          builder: (_, __) {
            if (!controller.videoEnabled) {
              return Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      session.primaryColor.withValues(alpha: 0.45),
                      const Color(0xFF0F172A),
                    ],
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.headphones_rounded,
                        color: Colors.white.withValues(alpha: 0.9),
                        size: 30,
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final ar =
                controller.value.aspectRatio > 0
                    ? controller.value.aspectRatio
                    : 16 / 9;
            return Center(
              child: AspectRatio(
                aspectRatio: ar,
                child: controller.buildTextureWidget(),
              ),
            );
          },
        ),

        // Top & bottom subtle gradients for icon contrast
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x99000000),
                    Colors.transparent,
                    Color(0xB3000000),
                  ],
                  stops: [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ),
        ),

        // Top corner buttons (LTR-consistent expand/close corners)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                GestureDetector(
                  key: const ValueKey('direct_video_mini_expand'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onExpand,
                  child: const SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: Icon(
                        Icons.open_in_full_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                ),
                GestureDetector(
                  key: const ValueKey('direct_video_mini_close'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: const SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Reactive buffering / play-pause / progress overlay
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final v = controller.value;
            final totalMs = v.duration.inMilliseconds;
            final playedRatio =
                totalMs > 0
                    ? (v.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
                    : 0.0;
            final bufferedRatio =
                totalMs > 0
                    ? (v.bufferedEnd.inMilliseconds / totalMs).clamp(0.0, 1.0)
                    : 0.0;

            return Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child:
                      v.isBuffering
                          ? SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: session.primaryColor,
                            ),
                          )
                          : GestureDetector(
                            key: const ValueKey('direct_video_mini_play_pause'),
                            behavior: HitTestBehavior.opaque,
                            onTap: onTogglePlayPause,
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Icon(
                                v.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ),
                ),

                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 6,
                  child: IgnorePointer(
                    child: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        shadows: const [
                          Shadow(blurRadius: 4, color: Colors.black),
                        ],
                      ),
                    ),
                  ),
                ),

                // Thin 3-layer progress bar (track + buffered + played)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SizedBox(
                    key: const ValueKey('direct_video_mini_progress'),
                    height: 3.0,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: Colors.white24),
                        FractionallySizedBox(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: bufferedRatio,
                          child: const ColoredBox(color: Colors.white60),
                        ),
                        FractionallySizedBox(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: playedRatio,
                          child: ColoredBox(color: session.primaryColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
