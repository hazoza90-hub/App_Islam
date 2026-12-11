// lib/screens/radio/widgets_surah_player/sp_surah_info_dialog.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/models/surah_model.dart';
import 'package:islamic_app/screens/radio/widgets_surah_player_screen/theme/sp_colors.dart';

/// ══════════════════════════════════════════════════════════════
/// حوار معلومات السورة
/// ══════════════════════════════════════════════════════════════
class SpSurahInfoDialog extends StatelessWidget {
  final SurahModel surah;
  final bool isDark;
  final Color primary;
  final bool isOnline;

  const SpSurahInfoDialog({
    super.key,
    required this.surah,
    required this.isDark,
    required this.primary,
    required this.isOnline,
  });

  static Future<void> show({
    required BuildContext context,
    required SurahModel surah,
    required bool isDark,
    required Color primary,
    required bool isOnline,
  }) {
    return showDialog(
      context: context,
      builder: (_) => SpSurahInfoDialog(
        surah: surah,
        isDark: isDark,
        primary: primary,
        isOnline: isOnline,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      backgroundColor: isDark ? SpColors.darkSheet : Colors.white,
      title: Text(
        context.tr.radioSurahTitle(surah.localizedName(context)),
        style: GoogleFonts.cairo(
          fontWeight: FontWeight.w800,
          color: SpColors.textPrimary(isDark),
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _InfoRow(
            label: context.tr.radioSurahNumberLabel,
            value: '${surah.number}',
            isDark: isDark,
            primary: primary,
          ),
          _InfoRow(
            label: context.tr.radioVersesCountLabel,
            value: '${surah.versesCount}',
            isDark: isDark,
            primary: primary,
          ),
          _InfoRow(
            label: context.tr.radioJuzLabel,
            value: '${surah.juzNumber}',
            isDark: isDark,
            primary: primary,
          ),
          _InfoRow(
            label: context.tr.radioTypeLabel,
            value: surah.isMakki
                ? context.tr.radioMakki
                : context.tr.radioMadani,
            isDark: isDark,
            primary: primary,
          ),
          _InfoRow(
            label: context.tr.radioPlaybackModeLabel,
            value: isOnline
                ? context.tr.radioModeOnline
                : context.tr.radioModeOffline,
            isDark: isDark,
            primary: primary,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            context.tr.radioClose,
            style: GoogleFonts.cairo(color: primary),
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label, value;
  final bool isDark;
  final Color primary;

  const _InfoRow({
    required this.label,
    required this.value,
    required this.isDark,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.cairo(
              color: SpColors.textSecondary(isDark),
            ),
          ),
          Text(
            value,
            style: GoogleFonts.cairo(
              fontWeight: FontWeight.w700,
              color: primary,
            ),
          ),
        ],
      ),
    );
  }
}