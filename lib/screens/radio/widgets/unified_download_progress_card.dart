// lib/screens/radio/widgets/unified_download_progress_card.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/download_progress_info.dart';

/// Unified progress card used across all download surfaces (surahs, recitations,
/// videos, player screens, download sheets, and DownloadsHubScreen).
class UnifiedDownloadProgressCard extends StatelessWidget {
  final DownloadProgressInfo info;
  final Color primary;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;
  final bool showTitle;
  final bool compact;
  final bool? forceDark;

  const UnifiedDownloadProgressCard({
    super.key,
    required this.info,
    required this.primary,
    this.onPause,
    this.onResume,
    this.onCancel,
    this.showTitle = true,
    this.compact = false,
    this.forceDark,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = forceDark ?? Theme.of(context).brightness == Brightness.dark;
    final accent = _accentColor(info.status, primary);
    final bgColor = accent.withValues(alpha: isDark ? 0.11 : 0.08);
    final borderColor = accent.withValues(alpha: isDark ? 0.28 : 0.22);
    final primaryText = isDark ? Colors.white : Colors.black87;
    final secondaryText = isDark ? Colors.white60 : Colors.black54;

    final receivedStr = DownloadProgressInfo.formatBytes(info.receivedBytes);
    final totalStr = DownloadProgressInfo.formatBytes(info.totalBytes);
    final remainingStr = DownloadProgressInfo.formatBytes(info.remainingBytes);
    final speedStr =
        info.isDownloading
            ? DownloadProgressInfo.formatSpeed(info.bytesPerSecond)
            : '';
    final etaStr =
        info.isDownloading
            ? DownloadProgressInfo.formatEta(info.estimatedRemainingSeconds)
            : '';

    final progressValue =
        info.hasKnownTotal
            ? info.progress
            : (info.isDownloading ? null : 0.0);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 9 : 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(compact ? 12 : 14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Row 1: Title + Status Badge + Controls
          Row(
            children: [
              Icon(_statusIcon(info.status), size: compact ? 15 : 17, color: accent),
              const SizedBox(width: 6),
              if (showTitle)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        info.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.cairo(
                          fontSize: compact ? 11.5 : 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                          height: 1.25,
                        ),
                      ),
                      if (info.subtitle.isNotEmpty && !compact)
                        Text(
                          info.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            fontSize: 10,
                            color: secondaryText,
                            height: 1.2,
                          ),
                        ),
                    ],
                  ),
                )
              else
                Expanded(
                  child: _StatusBadge(
                    label: DownloadProgressInfo.statusLabel(info.status),
                    color: accent,
                    compact: compact,
                  ),
                ),
              if (showTitle) ...[
                const SizedBox(width: 6),
                _StatusBadge(
                  label: DownloadProgressInfo.statusLabel(info.status),
                  color: accent,
                  compact: true,
                ),
              ],
              const SizedBox(width: 4),
              ..._buildControls(accent, secondaryText),
            ],
          ),

          SizedBox(height: compact ? 6 : 8),

          // Row 2: Progress bar + percent
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progressValue,
                    minHeight: compact ? 4.5 : 6,
                    backgroundColor: accent.withValues(alpha: isDark ? 0.16 : 0.14),
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                info.hasKnownTotal
                    ? '${info.percent}%'
                    : (info.isQueued ? '—' : '...'),
                style: GoogleFonts.cairo(
                  fontSize: compact ? 10.5 : 11.5,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
            ],
          ),

          SizedBox(height: compact ? 4 : 6),

          // Row 3: Byte metrics + speed + ETA
          Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (info.hasKnownTotal)
                Text(
                  '$receivedStr / $totalStr',
                  style: GoogleFonts.cairo(
                    fontSize: compact ? 10 : 10.5,
                    fontWeight: FontWeight.w600,
                    color: primaryText.withValues(alpha: 0.85),
                  ),
                )
              else if (info.receivedBytes > 0)
                Text(
                  'تم تحميل $receivedStr',
                  style: GoogleFonts.cairo(
                    fontSize: compact ? 10 : 10.5,
                    fontWeight: FontWeight.w600,
                    color: primaryText.withValues(alpha: 0.85),
                  ),
                )
              else if (info.isQueued)
                Text(
                  'في قائمة الانتظار...',
                  style: GoogleFonts.cairo(
                    fontSize: compact ? 10 : 10.5,
                    color: secondaryText,
                  ),
                ),
              if (info.hasKnownTotal && info.remainingBytes > 0)
                Text(
                  'متبقي $remainingStr',
                  style: GoogleFonts.cairo(
                    fontSize: compact ? 9.5 : 10,
                    color: secondaryText,
                  ),
                ),
              if (speedStr.isNotEmpty)
                Text(
                  speedStr,
                  style: GoogleFonts.poppins(
                    fontSize: compact ? 9.5 : 10,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              if (etaStr.isNotEmpty)
                Text(
                  etaStr,
                  style: GoogleFonts.cairo(
                    fontSize: compact ? 9.5 : 10,
                    color: secondaryText,
                  ),
                ),
            ],
          ),

          // Row 4: Error message (if any)
          if (info.isError && info.error != null && info.error!.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              info.error!,
              style: GoogleFonts.cairo(
                fontSize: compact ? 10 : 10.5,
                fontWeight: FontWeight.w600,
                color: Colors.redAccent,
                height: 1.3,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildControls(Color accent, Color secondaryText) {
    final controls = <Widget>[];
    final btnSize = compact ? 26.0 : 30.0;
    final iconSize = compact ? 15.0 : 17.0;

    if ((info.isDownloading || info.isQueued) && onPause != null) {
      controls.add(
        _ControlIconBtn(
          size: btnSize,
          iconSize: iconSize,
          icon: Icons.pause_rounded,
          color: Colors.orange,
          tooltip: 'إيقاف مؤقت',
          onTap: onPause!,
        ),
      );
    }

    if ((info.isPaused || info.isError) && onResume != null) {
      controls.add(
        _ControlIconBtn(
          size: btnSize,
          iconSize: iconSize,
          icon: info.isError ? Icons.refresh_rounded : Icons.play_arrow_rounded,
          color: info.isError ? Colors.redAccent : primary,
          tooltip: info.isError ? 'إعادة المحاولة' : 'استئناف',
          onTap: onResume!,
        ),
      );
    }

    if (onCancel != null) {
      if (controls.isNotEmpty) controls.add(const SizedBox(width: 4));
      controls.add(
        _ControlIconBtn(
          size: btnSize,
          iconSize: iconSize,
          icon: Icons.close_rounded,
          color: Colors.redAccent,
          tooltip: 'إلغاء وحذف',
          onTap: onCancel!,
        ),
      );
    }

    return controls;
  }

  static Color _accentColor(UnifiedDownloadStatus status, Color primary) {
    switch (status) {
      case UnifiedDownloadStatus.downloading:
        return primary;
      case UnifiedDownloadStatus.queued:
        return Colors.blueGrey;
      case UnifiedDownloadStatus.paused:
        return Colors.amber;
      case UnifiedDownloadStatus.downloaded:
        return Colors.green;
      case UnifiedDownloadStatus.error:
        return Colors.redAccent;
      case UnifiedDownloadStatus.notDownloaded:
        return primary;
    }
  }

  static IconData _statusIcon(UnifiedDownloadStatus status) {
    switch (status) {
      case UnifiedDownloadStatus.downloading:
        return Icons.downloading_rounded;
      case UnifiedDownloadStatus.queued:
        return Icons.schedule_rounded;
      case UnifiedDownloadStatus.paused:
        return Icons.pause_circle_outline_rounded;
      case UnifiedDownloadStatus.downloaded:
        return Icons.download_done_rounded;
      case UnifiedDownloadStatus.error:
        return Icons.error_outline_rounded;
      case UnifiedDownloadStatus.notDownloaded:
        return Icons.download_rounded;
    }
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final bool compact;

  const _StatusBadge({
    required this.label,
    required this.color,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: GoogleFonts.cairo(
          fontSize: compact ? 9 : 10,
          fontWeight: FontWeight.w700,
          color: color,
          height: 1.2,
        ),
      ),
    );
  }
}

class _ControlIconBtn extends StatelessWidget {
  final double size;
  final double iconSize;
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _ControlIconBtn({
    required this.size,
    required this.iconSize,
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(size / 2),
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: iconSize, color: color),
        ),
      ),
    );
  }
}
