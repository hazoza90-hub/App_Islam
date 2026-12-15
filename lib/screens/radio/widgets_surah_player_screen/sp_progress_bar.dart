// lib/screens/radio/widgets_surah_player/sp_progress_bar.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/theme/sp_colors.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/theme/sp_shapes.dart';

/// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
/// ط´ط±ظٹط· ط§ظ„طھظ‚ط¯ظ… ظ…ط¹ ط§ظ„ظˆظ‚طھ
/// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
class SpProgressBar extends StatelessWidget {
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final bool isDark;
  final bool isTablet;
  final bool isOnline;
  final Color primary;
  final ValueChanged<Duration> onSeek;

  const SpProgressBar({
    super.key,
    required this.position,
    required this.duration,
    this.bufferedPosition = Duration.zero,
    required this.isDark,
    required this.isTablet,
    required this.isOnline,
    required this.primary,
    required this.onSeek,
  });

  String _format(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final progress = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final bufferedProgress = duration.inMilliseconds > 0
        ? (bufferedPosition.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;

    final timeStyle = GoogleFonts.poppins(
      fontSize: SpSizes.timeSize(isTablet),
      color: SpColors.textTertiary(isDark),
      fontWeight: FontWeight.w500,
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: SpSizes.progressPadding(isTablet),
      ),
      child: Column(
        children: [
          // â•گâ•گ Slider â•گâ•گ
          SliderTheme(
            data: SliderThemeData(
              trackHeight: SpSizes.trackHeight(isTablet),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: SpSizes.thumbRadius(isTablet),
              ),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: SpSizes.overlayRadius(isTablet),
              ),
              activeTrackColor: primary,
              secondaryActiveTrackColor:
                  isDark
                      ? Colors.white54
                      : primary.withValues(alpha: 0.48),
              inactiveTrackColor:
                  isDark ? Colors.white12 : primary.withValues(alpha: 0.14),
              thumbColor: primary,
              overlayColor: primary.withValues(alpha: 0.15),
            ),
            child: Slider(
              value: progress,
              secondaryTrackValue: bufferedProgress,
              onChanged: (v) {
                final newPos = Duration(
                  milliseconds: (v * duration.inMilliseconds).toInt(),
                );
                onSeek(newPos);
              },
            ),
          ),

          // â•گâ•گ ط§ظ„ظˆظ‚طھ â•گâ•گ
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_format(position), style: timeStyle),
                if (isOnline) _buildOnlineIndicator(context),
                Text(_format(duration), style: timeStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOnlineIndicator(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.wifi_rounded,
          size: 12,
          color: Colors.blue.withValues(alpha: 0.5),
        ),
        const SizedBox(width: 3),
        Text(
          context.tr.radioLiveText,
          style: GoogleFonts.cairo(
            fontSize: 10,
            color: Colors.blue.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }
}