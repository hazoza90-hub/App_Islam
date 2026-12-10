import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../languages/app_localizations.dart';

class AdhanSetupStatus {
  final bool adhanEnabled;
  final bool hasLocation;
  final bool hasNotification;
  final bool hasExactAlarm;
  final bool ignoresBattery;
  final bool needsOemAutostart;
  final bool oemAutostartConfirmed;
  final bool autoReminderEnabled;
  final bool autoIqamaEnabled;

  const AdhanSetupStatus({
    required this.adhanEnabled,
    required this.hasLocation,
    required this.hasNotification,
    required this.hasExactAlarm,
    required this.ignoresBattery,
    required this.needsOemAutostart,
    required this.oemAutostartConfirmed,
    required this.autoReminderEnabled,
    required this.autoIqamaEnabled,
  });

  static bool manufacturerNeedsAutostart(String manufacturer) {
    final lower = manufacturer.toLowerCase();
    const oems = [
      'xiaomi',
      'redmi',
      'poco',
      'oppo',
      'realme',
      'oneplus',
      'vivo',
      'iqoo',
      'huawei',
      'honor',
      'samsung',
    ];
    return oems.any(lower.contains);
  }

  int get totalStepsCount => needsOemAutostart ? 5 : 4;

  int get missingStepsCount {
    var count = 0;
    if (!hasLocation) count++;
    if (!hasNotification) count++;
    if (!hasExactAlarm) count++;
    if (!ignoresBattery) count++;
    if (needsOemAutostart && !oemAutostartConfirmed) count++;
    return count;
  }

  int get completedStepsCount => totalStepsCount - missingStepsCount;

  bool get isFullyReady => adhanEnabled && missingStepsCount == 0;

  bool get hasMissingRequirements => missingStepsCount > 0;
}

class AdhanSetupBanner extends StatelessWidget {
  final AdhanSetupStatus status;
  final bool isDark;
  final Color gold;
  final VoidCallback onTapSetup;

  const AdhanSetupBanner({
    super.key,
    required this.status,
    required this.isDark,
    required this.gold,
    required this.onTapSetup,
  });

  @override
  Widget build(BuildContext context) {
    if (status.isFullyReady) {
      return const SizedBox.shrink();
    }

    final isDisabled = !status.adhanEnabled;
    if (!isDisabled && !status.hasMissingRequirements) {
      return const SizedBox.shrink();
    }

    final accentColor = isDisabled ? gold : Colors.amber.shade600;
    final bgColor =
        isDisabled
            ? (isDark ? const Color(0xFF1A2232) : const Color(0xFFFDF8EC))
            : (isDark ? const Color(0xFF282012) : const Color(0xFFFFF5DF));
    final titleColor = isDark ? Colors.white : const Color(0xFF1E1B16);
    final subtitleColor =
        isDark ? Colors.white70 : const Color(0xFF5A4E3C);

    final title =
        isDisabled
            ? context.tr.adhanBannerDisabledTitle
            : context.tr.adhanBannerIncompleteTitle;
    final subtitle =
        isDisabled
            ? context.tr.adhanBannerDisabledSubtitle
            : status.missingStepsCount == 1
            ? context.tr.adhanBannerRemainingOneStep
            : context.tr.adhanBannerRemainingSteps(status.missingStepsCount);
    final buttonLabel =
        isDisabled
            ? context.tr.adhanBannerEnableButton
            : context.tr.adhanBannerCompleteButton;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accentColor.withValues(alpha: isDark ? 0.45 : 0.65),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  isDisabled
                      ? Icons.notifications_active_outlined
                      : Icons.warning_amber_rounded,
                  color: accentColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.cairo(
                        color: titleColor,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: GoogleFonts.cairo(
                        color: subtitleColor,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: Colors.black,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onTapSetup,
              icon: Icon(
                isDisabled ? Icons.play_arrow_rounded : Icons.tune_rounded,
                size: 18,
              ),
              label: Text(
                buttonLabel,
                style: GoogleFonts.cairo(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AdhanSetupSheet extends StatefulWidget {
  final AdhanSetupStatus status;
  final Color gold;
  final VoidCallback onFixLocation;
  final VoidCallback onFixNotification;
  final VoidCallback onFixExactAlarm;
  final VoidCallback onFixBattery;
  final VoidCallback onOpenAutostart;
  final Future<void> Function(bool value) onToggleReminder;
  final Future<void> Function(bool value) onToggleIqama;
  final VoidCallback onActivateNow;
  final VoidCallback onLater;

  const AdhanSetupSheet({
    super.key,
    required this.status,
    required this.gold,
    required this.onFixLocation,
    required this.onFixNotification,
    required this.onFixExactAlarm,
    required this.onFixBattery,
    required this.onOpenAutostart,
    required this.onToggleReminder,
    required this.onToggleIqama,
    required this.onActivateNow,
    required this.onLater,
  });

  @override
  State<AdhanSetupSheet> createState() => _AdhanSetupSheetState();
}

class _AdhanSetupSheetState extends State<AdhanSetupSheet> {
  late bool _reminderEnabled;
  late bool _iqamaEnabled;
  bool _togglingReminder = false;
  bool _togglingIqama = false;

  @override
  void initState() {
    super.initState();
    _reminderEnabled = widget.status.autoReminderEnabled;
    _iqamaEnabled = widget.status.autoIqamaEnabled;
  }

  @override
  void didUpdateWidget(covariant AdhanSetupSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status.autoReminderEnabled !=
        widget.status.autoReminderEnabled) {
      _reminderEnabled = widget.status.autoReminderEnabled;
    }
    if (oldWidget.status.autoIqamaEnabled != widget.status.autoIqamaEnabled) {
      _iqamaEnabled = widget.status.autoIqamaEnabled;
    }
  }

  VoidCallback _nextMissingAction() {
    if (!widget.status.hasLocation) return widget.onFixLocation;
    if (!widget.status.hasNotification) return widget.onFixNotification;
    if (!widget.status.hasExactAlarm) return widget.onFixExactAlarm;
    if (!widget.status.ignoresBattery) return widget.onFixBattery;
    return widget.onOpenAutostart;
  }

  Future<void> _handleReminderToggle(bool value) async {
    if (_togglingReminder) return;
    setState(() {
      _togglingReminder = true;
      _reminderEnabled = value;
    });
    try {
      await widget.onToggleReminder(value);
    } finally {
      if (mounted) {
        setState(() => _togglingReminder = false);
      }
    }
  }

  Future<void> _handleIqamaToggle(bool value) async {
    if (_togglingIqama) return;
    setState(() {
      _togglingIqama = true;
      _iqamaEnabled = value;
    });
    try {
      await widget.onToggleIqama(value);
    } finally {
      if (mounted) {
        setState(() => _togglingIqama = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final gold = widget.gold;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF151B26) : Colors.white;
    final cardBg =
        isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF6F2E9);
    final titleColor = isDark ? Colors.white : const Color(0xFF1A1A1A);
    final subColor = isDark ? Colors.white70 : Colors.black54;
    final progressValue =
        status.totalStepsCount == 0
            ? 1.0
            : status.completedStepsCount / status.totalStepsCount;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: gold.withValues(alpha: 0.45), width: 1.2),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: gold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.mosque_rounded, color: gold, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr.adhanSetupTitle,
                          style: GoogleFonts.cairo(
                            color: titleColor,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          context.tr.adhanSetupSubtitle,
                          style: GoogleFonts.cairo(
                            color: subColor,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    context.tr.adhanSetupProgress(
                      status.completedStepsCount,
                      status.totalStepsCount,
                    ),
                    style: GoogleFonts.cairo(
                      color: gold,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '${(progressValue * 100).round()}%',
                    style: GoogleFonts.cairo(
                      color: subColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progressValue,
                  minHeight: 7,
                  backgroundColor: Colors.grey.withValues(alpha: 0.22),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    status.hasMissingRequirements ? gold : Colors.green,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildStepTile(
                context: context,
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                title: context.tr.adhanSetupStepLocation,
                description: context.tr.adhanSetupStepLocationDesc,
                completed: status.hasLocation,
                onFix: widget.onFixLocation,
              ),
              const SizedBox(height: 10),
              _buildStepTile(
                context: context,
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                title: context.tr.adhanSetupStepNotification,
                description: context.tr.adhanSetupStepNotificationDesc,
                completed: status.hasNotification,
                onFix: widget.onFixNotification,
              ),
              const SizedBox(height: 10),
              _buildStepTile(
                context: context,
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                title: context.tr.adhanSetupStepExactAlarm,
                description: context.tr.adhanSetupStepExactAlarmDesc,
                completed: status.hasExactAlarm,
                onFix: widget.onFixExactAlarm,
              ),
              const SizedBox(height: 10),
              _buildStepTile(
                context: context,
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                title: context.tr.adhanSetupStepBattery,
                description: context.tr.adhanSetupStepBatteryDesc,
                completed: status.ignoresBattery,
                onFix: widget.onFixBattery,
              ),
              if (status.needsOemAutostart) ...[
                const SizedBox(height: 10),
                _buildStepTile(
                  context: context,
                  gold: gold,
                  cardBg: cardBg,
                  titleColor: titleColor,
                  subColor: subColor,
                  title: context.tr.adhanSetupStepAutostart,
                  description: context.tr.adhanSetupStepAutostartDesc,
                  completed: status.oemAutostartConfirmed,
                  onFix: widget.onOpenAutostart,
                ),
              ],
              const SizedBox(height: 16),
              Text(
                context.tr.adhanSetupOptionalTitle,
                style: GoogleFonts.cairo(
                  color: gold,
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              _buildOptionalSwitchTile(
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                icon: Icons.notifications_paused_rounded,
                title: context.tr.adhanSetupOptionalReminder,
                description: context.tr.adhanSetupOptionalReminderDesc,
                value: _reminderEnabled,
                onChanged: _handleReminderToggle,
              ),
              const SizedBox(height: 8),
              _buildOptionalSwitchTile(
                gold: gold,
                cardBg: cardBg,
                titleColor: titleColor,
                subColor: subColor,
                icon: Icons.record_voice_over_rounded,
                title: context.tr.adhanSetupOptionalIqama,
                description: context.tr.adhanSetupOptionalIqamaDesc,
                value: _iqamaEnabled,
                onChanged: _handleIqamaToggle,
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: gold,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed:
                    status.hasMissingRequirements
                        ? _nextMissingAction()
                        : widget.onActivateNow,
                child: Text(
                  status.hasMissingRequirements
                      ? context.tr.adhanSetupNextStep
                      : context.tr.adhanSetupActivateNow,
                  style: GoogleFonts.cairo(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: widget.onLater,
                child: Text(
                  context.tr.adhanSetupLater,
                  style: GoogleFonts.cairo(
                    color: subColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepTile({
    required BuildContext context,
    required Color gold,
    required Color cardBg,
    required Color titleColor,
    required Color subColor,
    required String title,
    required String description,
    required bool completed,
    required VoidCallback onFix,
  }) {
    final statusColor = completed ? Colors.green : Colors.orange.shade600;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              completed
                  ? Colors.green.withValues(alpha: 0.4)
                  : gold.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            completed
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            color: statusColor,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.cairo(
                    color: titleColor,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: GoogleFonts.cairo(
                    color: subColor,
                    fontSize: 11.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (completed)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                context.tr.adhanSetupDone,
                style: GoogleFonts.cairo(
                  color: Colors.green,
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          else
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: gold,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
              onPressed: onFix,
              child: Text(
                context.tr.adhanSetupFixNow,
                style: GoogleFonts.cairo(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOptionalSwitchTile({
    required Color gold,
    required Color cardBg,
    required Color titleColor,
    required Color subColor,
    required IconData icon,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              value
                  ? gold.withValues(alpha: 0.45)
                  : Colors.grey.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: gold, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.cairo(
                    color: titleColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  description,
                  style: GoogleFonts.cairo(
                    color: subColor,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: gold.withValues(alpha: 0.55),
            activeThumbColor: gold,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
