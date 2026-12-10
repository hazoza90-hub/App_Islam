import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../languages/app_localizations.dart';
import '../services/native_adhan_bridge.dart';

class ActiveAdhanStopOverlay extends StatefulWidget {
  final Widget child;

  const ActiveAdhanStopOverlay({super.key, required this.child});

  @override
  State<ActiveAdhanStopOverlay> createState() => _ActiveAdhanStopOverlayState();
}

class _ActiveAdhanStopOverlayState extends State<ActiveAdhanStopOverlay>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeAdhanBridge.initPlaybackListener();
    NativeAdhanBridge.refreshPlaybackState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      NativeAdhanBridge.refreshPlaybackState();
    }
  }

  String _localizePrayerName(BuildContext context, String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return '';
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'ar';
    if (lang == 'ar') return trimmed;
    const map = <String, String>{
      'الفجر': 'Fajr',
      'الظهر': 'Dhuhr',
      'العصر': 'Asr',
      'المغرب': 'Maghrib',
      'العشاء': 'Isha',
      'الشروق': 'Sunrise',
      'الصلاة': 'Prayer',
      'اختبار الأذان': 'Adhan Test',
    };
    return map[trimmed] ?? trimmed;
  }

  String _titleForPlayback(
    BuildContext context,
    String playbackType,
    String prayerName,
  ) {
    final tr = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final base = switch (playbackType) {
      'iqama' => tr?.activeIqamaPlayingTitle ?? 'Iqama is Playing',
      'reminder' => tr?.activeReminderPlayingTitle ?? 'Prayer Reminder is Playing',
      _ => tr?.activeAdhanPlayingTitle ?? 'Adhan is Playing',
    };
    final localizedPrayer = _localizePrayerName(context, prayerName);
    if (localizedPrayer.isEmpty) return base;
    return '$base — $localizedPrayer';
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<Map<String, dynamic>>(
            valueListenable: NativeAdhanBridge.playbackState,
            builder: (context, state, _) {
              final isPlaying = state['isPlaying'] == true;
              if (!isPlaying) {
                return const SizedBox.shrink();
              }

              final prayerName = (state['prayerName'] as String?) ?? '';
              final playbackType = (state['playbackType'] as String?) ?? 'adhan';
              final tr = Localizations.of<AppLocalizations>(
                context,
                AppLocalizations,
              );
              final stopLabel = tr?.stopActiveAdhanButton ?? 'Stop';

              return SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Material(
                    elevation: 10,
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFF8B1A1A),
                            Color(0xFF5A1010),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFFE6B325).withValues(alpha: 0.75),
                          width: 1.3,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE6B325).withValues(
                                alpha: 0.2,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.volume_up_rounded,
                              color: Color(0xFFE6B325),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _titleForPlayback(
                                context,
                                playbackType,
                                prayerName,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.cairo(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFE6B325),
                              foregroundColor: Colors.black,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: NativeAdhanBridge.stopNativeAdhan,
                            icon: const Icon(Icons.stop_rounded, size: 18),
                            label: Text(
                              stopLabel,
                              style: GoogleFonts.cairo(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
