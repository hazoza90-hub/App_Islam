import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../../languages/app_localizations.dart';
import '../../more/services/radio_services.dart';

class RadioMiniPlayer extends StatelessWidget {
  final Color gold;
  const RadioMiniPlayer({super.key, required this.gold});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bgColor = isDark ? const Color(0xFF1C293A) : const Color(0xFFE9DEC9);
    final textColor = isDark ? Colors.white : const Color(0xFF211C16);
    final subTextColor = isDark ? Colors.white70 : const Color(0xFF534A3D);
    final borderColor = gold.withValues(alpha: isDark ? 0.3 : 0.6);

    return ValueListenableBuilder<bool>(
      valueListenable: RadioService.isLoading,
      builder: (context, loading, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: RadioService.hasError,
          builder: (context, hasError, _) {
            return StreamBuilder<bool>(
              stream: RadioService.player.playingStream,
              initialData: RadioService.player.playing,
              builder: (context, snapshot) {
                final isPlaying = snapshot.data ?? false;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors:
                          isDark
                              ? [const Color(0xFF26354A), bgColor]
                              : [const Color(0xFFF5EDDD), bgColor],
                    ),
                    borderRadius: BorderRadius.circular(19),
                    border: Border.all(color: borderColor, width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color:
                            isDark
                                ? Colors.black.withValues(alpha: 0.18)
                                : const Color(
                                  0xFF7D6540,
                                ).withValues(alpha: 0.15),
                        blurRadius: 13,
                        offset: const Offset(0, 7),
                      ),
                    ],
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color:
                            isPlaying || loading
                                ? Colors.red.shade700
                                : const Color(0xFF806638),
                        boxShadow: [
                          BoxShadow(
                            color: gold.withValues(alpha: 0.2),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Icon(
                        isPlaying || loading
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 29,
                      ),
                    ),
                    title: Text(
                      context.tr.quranRadioTitle,
                      style: GoogleFonts.cairo(
                        color: textColor,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    subtitle: Text(
                      loading
                          ? context.tr.radioConnecting
                          : hasError
                          ? context.tr.radioConnectionError
                          : (isPlaying
                              ? context.tr.radioLiveBroadcasting
                              : context.tr.radioTapToListen),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        color: subTextColor,
                        fontSize: 13,
                      ),
                    ),
                    trailing:
                        hasError && !loading
                            ? IconButton(
                              tooltip: context.tr.radioRetry,
                              icon: Icon(Icons.refresh_rounded, color: gold),
                              onPressed: RadioService.toggleRadio,
                            )
                            : loading
                            ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: gold,
                              ),
                            )
                            : null,
                    onTap: RadioService.toggleRadio,
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
