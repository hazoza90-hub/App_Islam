import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/models/player_snapshot.dart';
import 'package:islamic_app/screens/radio/radio_screen.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/widgets/cached_image_widget.dart';
import 'package:provider/provider.dart';

/// متتبّع عددي لوجود المستخدم داخل شاشات الراديو/التلاوات/الفيديو.
class RadioOverlayController {
  RadioOverlayController._();

  static final ValueNotifier<int> activeRadioScreensCount =
      ValueNotifier<int>(0);

  static void enterRadioScreen() {
    activeRadioScreensCount.value = activeRadioScreensCount.value + 1;
  }

  static void exitRadioScreen() {
    final next = activeRadioScreensCount.value - 1;
    activeRadioScreensCount.value = next < 0 ? 0 : next;
  }

  static bool get isInsideRadioArea => activeRadioScreensCount.value > 0;
}

/// شريط راديو مصغّر عام يظهر في كافة شاشات التطبيق عند التشغيل من خارج قسم الراديو.
class GlobalRadioMiniBarOverlay extends StatelessWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  final Color primaryColor;

  const GlobalRadioMiniBarOverlay({
    super.key,
    required this.child,
    required this.navigatorKey,
    required this.primaryColor,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ValueListenableBuilder<int>(
            valueListenable: RadioOverlayController.activeRadioScreensCount,
            builder: (context, activeScreens, _) {
              if (activeScreens > 0) {
                return const SizedBox.shrink();
              }

              return Selector<AudioCoordinator, _GlobalMiniState>(
                selector: (_, coordinator) => _GlobalMiniState(
                  snapshot: coordinator.snapshot,
                  position: coordinator.position,
                  duration: coordinator.duration,
                ),
                builder: (context, state, _) {
                  final snapshot = state.snapshot;
                  if (!snapshot.hasActivePlayer) {
                    return const SizedBox.shrink();
                  }

                  final coordinator = context.read<AudioCoordinator>();
                  final isDark =
                      Theme.of(context).brightness == Brightness.dark;
                  final activeStation = coordinator.activeStation;
                  final displayTitle =
                      activeStation?.localizedName(context) ?? snapshot.name;
                  final progress =
                      (!snapshot.isLiveStream &&
                              state.duration.inMilliseconds > 0)
                          ? (state.position.inMilliseconds /
                                  state.duration.inMilliseconds)
                              .clamp(0.0, 1.0)
                          : null;

                  return SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 76),
                      child: Material(
                        color: Colors.transparent,
                        elevation: 10,
                        borderRadius: BorderRadius.circular(18),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () {
                            if (RadioOverlayController.isInsideRadioArea) {
                              return;
                            }
                            navigatorKey.currentState?.push(
                              MaterialPageRoute(
                                builder:
                                    (_) => RadioScreen(
                                      primaryColor: primaryColor,
                                    ),
                              ),
                            );
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color:
                                  isDark
                                      ? const Color(0xFF151C28)
                                      : Colors.white,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: primaryColor.withValues(alpha: 0.35),
                                width: 1.1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.24),
                                  blurRadius: 14,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: SizedBox(
                                            width: 40,
                                            height: 40,
                                            child: _buildThumbnail(
                                              snapshot,
                                              isDark,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                displayTitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w800,
                                                  color:
                                                      isDark
                                                          ? Colors.white
                                                          : Colors.black87,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Row(
                                                children: [
                                                  if (snapshot.isLiveStream)
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 1,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.redAccent
                                                            .withValues(
                                                              alpha: 0.16,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              6,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        context.tr.radioLiveBadge,
                                                        style: GoogleFonts.cairo(
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              Colors.redAccent,
                                                        ),
                                                      ),
                                                    )
                                                  else
                                                    Text(
                                                      snapshot.isOnline
                                                          ? context
                                                              .tr
                                                              .radioModeOnline
                                                          : context
                                                              .tr
                                                              .radioModeOffline,
                                                      style: GoogleFonts.cairo(
                                                        fontSize: 9.5,
                                                        color:
                                                            isDark
                                                                ? Colors.white60
                                                                : Colors
                                                                    .black54,
                                                      ),
                                                    ),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      snapshot.subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: GoogleFonts.cairo(
                                                        fontSize: 10,
                                                        color:
                                                            isDark
                                                                ? Colors.white54
                                                                : Colors
                                                                    .black54,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (snapshot.isBuffering)
                                          SizedBox(
                                            width: 34,
                                            height: 34,
                                            child: Padding(
                                              padding: const EdgeInsets.all(8),
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: primaryColor,
                                              ),
                                            ),
                                          )
                                        else
                                          IconButton(
                                            visualDensity: VisualDensity.compact,
                                            onPressed: coordinator.togglePlayPause,
                                            icon: Icon(
                                              snapshot.isPlaying
                                                  ? Icons.pause_circle_filled
                                                  : Icons.play_circle_filled,
                                              color: primaryColor,
                                              size: 32,
                                            ),
                                          ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () {
                                            unawaited(coordinator.stopAll());
                                          },
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 20,
                                            color:
                                                isDark
                                                    ? Colors.white54
                                                    : Colors.black54,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (progress != null)
                                    LinearProgressIndicator(
                                      value: progress,
                                      minHeight: 2.5,
                                      backgroundColor:
                                          primaryColor.withValues(alpha: 0.12),
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        primaryColor,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildThumbnail(PlayerSnapshot snapshot, bool isDark) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.2),
      ),
      child: Center(
        child: Text(snapshot.emoji, style: const TextStyle(fontSize: 18)),
      ),
    );
    if ((snapshot.imageUrl != null && snapshot.imageUrl!.isNotEmpty) ||
        (snapshot.imageAsset != null && snapshot.imageAsset!.isNotEmpty)) {
      return CachedImageWidget(
        imageUrl: snapshot.imageUrl,
        imageAsset: snapshot.imageAsset,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.55),
        placeholder: fallback,
        errorWidget: fallback,
      );
    }
    return fallback;
  }
}

class _GlobalMiniState {
  final PlayerSnapshot snapshot;
  final Duration position;
  final Duration duration;

  const _GlobalMiniState({
    required this.snapshot,
    required this.position,
    required this.duration,
  });

  @override
  bool operator ==(Object other) =>
      other is _GlobalMiniState &&
      other.snapshot == snapshot &&
      other.position.inSeconds == position.inSeconds &&
      other.duration.inSeconds == duration.inSeconds;

  @override
  int get hashCode =>
      Object.hash(snapshot, position.inSeconds, duration.inSeconds);
}
