import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../../languages/app_localizations.dart';

class PrayerDiagnosticDialog extends StatelessWidget {
  final bool hasNotification;
  final bool hasExactAlarm;
  final bool ignoresBattery;
  final int scheduledAlarmsCount;
  final int nextScheduledAdhanMillis;
  final String lastNativeEvent;
  final Color gold;
  final VoidCallback onFixNotification;
  final VoidCallback onFixExactAlarm;
  final VoidCallback onFixBattery;
  final VoidCallback onOpenAutostart;
  final VoidCallback onTestAdhan;

  const PrayerDiagnosticDialog({
    super.key,
    required this.hasNotification,
    required this.hasExactAlarm,
    required this.ignoresBattery,
    required this.scheduledAlarmsCount,
    required this.nextScheduledAdhanMillis,
    required this.lastNativeEvent,
    required this.gold,
    required this.onFixNotification,
    required this.onFixExactAlarm,
    required this.onFixBattery,
    required this.onOpenAutostart,
    required this.onTestAdhan,
  });

  String _formatNextAdhan(BuildContext context) {
    if (nextScheduledAdhanMillis <= 0) {
      return context.tr.nextScheduledAdhanLabel(context.tr.noScheduledAdhan);
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(nextScheduledAdhanMillis);
    final formatted = DateFormat('yyyy-MM-dd HH:mm').format(dt);
    return context.tr.nextScheduledAdhanLabel(formatted);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF151B26),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        context.tr.adhanDiagnosticTitle,
        style: GoogleFonts.cairo(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildItem(
              context,
              context.tr.notificationPermission,
              hasNotification,
              onFixNotification,
            ),
            _buildItem(
              context,
              context.tr.exactAlarmPermission,
              hasExactAlarm,
              onFixExactAlarm,
            ),
            _buildItem(
              context,
              context.tr.batteryExclusion,
              ignoresBattery,
              onFixBattery,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: gold.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr.actualScheduleStatusTitle,
                    style: GoogleFonts.cairo(
                      color: gold,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr.scheduledAlarmsCountLabel(scheduledAlarmsCount),
                    style: GoogleFonts.cairo(
                      color: Colors.white,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatNextAdhan(context),
                    style: GoogleFonts.cairo(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                  if (lastNativeEvent.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      context.tr.lastSystemEventLabel,
                      style: GoogleFonts.cairo(
                        color: gold.withValues(alpha: 0.9),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      lastNativeEvent,
                      style: GoogleFonts.cairo(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              context.tr.xiaomiDiagnosticNote,
              style: GoogleFonts.cairo(color: Colors.orange, fontSize: 12),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: gold,
                side: BorderSide(color: gold.withValues(alpha: 0.6)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              onPressed: onOpenAutostart,
              icon: const Icon(Icons.settings_applications_rounded, size: 18),
              label: Text(
                context.tr.openAutostartSettings,
                style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: gold,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              onPressed: onTestAdhan,
              icon: const Icon(Icons.alarm_on_rounded, size: 18),
              label: Text(
                context.tr.testAdhanIn10s,
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            context.tr.closeDialog,
            style: GoogleFonts.cairo(color: gold),
          ),
        ),
      ],
    );
  }

  Widget _buildItem(
    BuildContext context,
    String title,
    bool isOk,
    VoidCallback fixAction,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            isOk ? Icons.check_circle : Icons.error,
            color: isOk ? Colors.green : Colors.red,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.cairo(color: Colors.white, fontSize: 14),
            ),
          ),
          if (!isOk)
            TextButton(
              onPressed: fixAction,
              child: Text(
                context.tr.fixPermission,
                style: GoogleFonts.cairo(color: gold, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
