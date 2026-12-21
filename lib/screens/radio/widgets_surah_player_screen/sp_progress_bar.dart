// lib/screens/radio/widgets_surah_player_screen/sp_progress_bar.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/theme/sp_colors.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/theme/sp_shapes.dart';

/// 3-layer buffered progress bar with local drag preview and single seek on drag end.
class SpProgressBar extends StatefulWidget {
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

  @override
  State<SpProgressBar> createState() => _SpProgressBarState();
}

class _SpProgressBarState extends State<SpProgressBar> {
  bool _isDragging = false;
  double _dragRatio = 0.0;

  String _format(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final durMs = widget.duration.inMilliseconds;
    final actualProgress =
        durMs > 0
            ? (widget.position.inMilliseconds / durMs).clamp(0.0, 1.0)
            : 0.0;
    final displayProgress =
        _isDragging ? _dragRatio.clamp(0.0, 1.0) : actualProgress;
    final bufferedProgress =
        durMs > 0
            ? (widget.bufferedPosition.inMilliseconds / durMs).clamp(0.0, 1.0)
            : 0.0;
    final shownPosition =
        (_isDragging && durMs > 0)
            ? Duration(milliseconds: (displayProgress * durMs).round())
            : widget.position;

    final timeStyle = GoogleFonts.poppins(
      fontSize: SpSizes.timeSize(widget.isTablet),
      color: SpColors.textTertiary(widget.isDark),
      fontWeight: FontWeight.w500,
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: SpSizes.progressPadding(widget.isTablet),
      ),
      child: Column(
        children: [
          SliderTheme(
            data: SliderThemeData(
              trackHeight: SpSizes.trackHeight(widget.isTablet),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: SpSizes.thumbRadius(widget.isTablet),
              ),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: SpSizes.overlayRadius(widget.isTablet),
              ),
              activeTrackColor: widget.primary,
              secondaryActiveTrackColor:
                  widget.isDark
                      ? Colors.white54
                      : widget.primary.withValues(alpha: 0.48),
              inactiveTrackColor:
                  widget.isDark
                      ? Colors.white12
                      : widget.primary.withValues(alpha: 0.14),
              thumbColor: widget.primary,
              overlayColor: widget.primary.withValues(alpha: 0.15),
            ),
            child: Slider(
              value: displayProgress,
              secondaryTrackValue: bufferedProgress,
              onChangeStart: (v) {
                setState(() {
                  _isDragging = true;
                  _dragRatio = v.clamp(0.0, 1.0);
                });
              },
              onChanged: (v) {
                setState(() => _dragRatio = v.clamp(0.0, 1.0));
              },
              onChangeEnd: (v) {
                final clamped = v.clamp(0.0, 1.0);
                setState(() => _isDragging = false);
                if (durMs > 0) {
                  widget.onSeek(
                    Duration(milliseconds: (clamped * durMs).round()),
                  );
                }
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_format(shownPosition), style: timeStyle),
                if (widget.isOnline) _buildOnlineIndicator(context),
                Text(_format(widget.duration), style: timeStyle),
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
