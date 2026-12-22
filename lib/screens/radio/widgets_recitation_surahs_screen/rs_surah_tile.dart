// lib/screens/radio/widgets_surahs/rs_surah_tile.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/models/surah_model.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/surah_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitation_surahs_screen/theme/rs_colors.dart';
import 'package:islamic_app/screens/radio/widgets_recitation_surahs_screen/theme/rs_shapes.dart';
import 'package:provider/provider.dart';

import '../models/download_progress_info.dart';
import '../services/Radio_Intillegence.dart';
import '../widgets/unified_download_progress_card.dart';

class RsSurahTile extends StatelessWidget {
  final SurahModel surah;
  final IslamicRadioStation station;
  final bool isDownloaded;
  final bool isDark;
  final Color cardColor;
  final Color primary;
  final Future<void> Function(BuildContext, AudioCoordinator, int) onPlayOnline;

  const RsSurahTile({
    super.key,
    required this.surah,
    required this.station,
    required this.isDownloaded,
    required this.isDark,
    required this.cardColor,
    required this.primary,
    required this.onPlayOnline,
  });

  @override
  Widget build(BuildContext context) {
    final surahUrl = station.surahStreamUrl(surah.number);

    String? itemId;
    if (surahUrl != null && surahUrl.isNotEmpty) {
      final tempItem = RecitationItem(
        title: surah.name,
        subtitle: station.name,
        emoji: station.iconEmoji,
        audioUrl: surahUrl,
        imageUrl: station.imageUrl,
      );
      itemId = ItemDownloadService.itemIdFromRecitationItem(tempItem);
    }

    return Consumer<ItemDownloadService>(
      builder: (_, service, __) {
        final info = itemId != null ? service.getProgressInfo(itemId) : null;
        final isItemDownloaded = itemId != null && service.isDownloaded(itemId);
        final localPath = itemId != null ? service.getLocalPath(itemId) : null;
        final trackedInfo =
            (info != null && info.isTrackedActive) ? info : null;
        final actuallyDownloaded = isDownloaded || isItemDownloaded;
        final expectedUrl =
            actuallyDownloaded ? (localPath ?? '') : (surahUrl ?? '');

        return Selector<RadioIntillegence, _RsPlaybackState>(
          selector: (_, radio) {
            final isCurrent =
                expectedUrl.isNotEmpty &&
                radio.currentStation?.url == expectedUrl;

            return _RsPlaybackState(
              isCurrent: isCurrent,
              isPlaying: isCurrent && radio.isPlaying,
              isBuffering: isCurrent && radio.isBuffering,
            );
          },
          builder: (_, playbackState, __) {
            return GestureDetector(
              onTap: () async {
                final coordinator = context.read<AudioCoordinator>();

                unawaited(
                  coordinator.playSurahTrack(
                    station: station,
                    surahNumber: surah.number,
                    isLocal: actuallyDownloaded,
                    localPath: localPath,
                  ),
                );

                if (!context.mounted) return;

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SurahPlayerScreen(
                      station: station,
                      surahNumber: surah.number,
                      primary: primary,
                      isOnline: !actuallyDownloaded,
                    ),
                  ),
                );
              },
              child: Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: RsShapes.surahTile(
                  isCurrentSurah: playbackState.isCurrent,
                  isDownloaded: actuallyDownloaded,
                  isDark: isDark,
                  cardColor: cardColor,
                  primary: primary,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _buildSurahNumber(context, playbackState.isCurrent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildSurahInfo(
                            context,
                            playbackState.isCurrent,
                          ),
                        ),
                        _buildActions(
                          context: context,
                          service: service,
                          itemId: itemId,
                          playbackState: playbackState,
                          isActuallyDownloaded: actuallyDownloaded,
                          localPath: localPath,
                          trackedInfo: trackedInfo,
                        ),
                      ],
                    ),
                    if (trackedInfo != null && itemId != null) ...[
                      const SizedBox(height: 8),
                      Builder(
                        builder: (_) {
                          final activeId = itemId!;
                          return UnifiedDownloadProgressCard(
                            info: trackedInfo,
                            primary: primary,
                            showTitle: false,
                            compact: true,
                            forceDark: isDark,
                            onPause: () => service.pauseDownload(activeId),
                            onResume: () => service.resumeDownload(activeId),
                            onCancel: () => service.cancelDownload(activeId),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSurahNumber(BuildContext context, bool isCurrentSurah) {
    return SizedBox(
      width: 32,
      child: Text(
        '${surah.number}',
        style: GoogleFonts.cairo(
          fontSize: RsSizes.surahNumSize,
          fontWeight: FontWeight.w700,
          color: isCurrentSurah
              ? primary
              : RsColors.textSecondary(context),
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildSurahInfo(BuildContext context, bool isCurrentSurah) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          surah.localizedName(context),
          style: GoogleFonts.cairo(
            fontSize: RsSizes.surahNameSize,
            fontWeight: FontWeight.w700,
            color: isCurrentSurah
                ? primary
                : RsColors.textPrimary(context),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          context.tr.radioSurahMeta(
            surah.versesCount,
            surah.isMakki ? context.tr.radioMakki : context.tr.radioMadani,
            surah.juzNumber,
          ),
          style: GoogleFonts.cairo(
            fontSize: RsSizes.surahDetailSize,
            color: RsColors.textMuted(context),
          ),
        ),
      ],
    );
  }

  Widget _buildActions({
    required BuildContext context,
    required ItemDownloadService service,
    required String? itemId,
    required _RsPlaybackState playbackState,
    required bool isActuallyDownloaded,
    required String? localPath,
    required DownloadProgressInfo? trackedInfo,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isActuallyDownloaded && trackedInfo == null)
          GestureDetector(
            onTap: () => _downloadSurah(context),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              decoration: RsShapes.surahDownloadBtn(primary),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.download_rounded,
                    size: RsSizes.downloadIconSize,
                    color: primary,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    context.tr.radioDownloadBtn,
                    style: GoogleFonts.cairo(
                      fontSize: RsSizes.downloadBtnLabelSize,
                      fontWeight: FontWeight.w600,
                      color: primary,
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (trackedInfo != null && itemId != null)
          GestureDetector(
            onTap: () {
              if (trackedInfo.isDownloading || trackedInfo.isQueued) {
                service.pauseDownload(itemId);
              } else {
                service.resumeDownload(itemId);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color:
                    (trackedInfo.isError ? Colors.redAccent : Colors.orange)
                        .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                trackedInfo.isDownloading && trackedInfo.hasKnownTotal
                    ? '${trackedInfo.percent}%'
                    : DownloadProgressInfo.statusLabel(trackedInfo.status),
                style: GoogleFonts.cairo(
                  fontSize: RsSizes.downloadBtnLabelSize,
                  fontWeight: FontWeight.w700,
                  color: trackedInfo.isError ? Colors.redAccent : Colors.orange,
                ),
              ),
            ),
          ),

        const SizedBox(width: 8),

        GestureDetector(
          onTap: () async {
            final radio = context.read<RadioIntillegence>();
            final coordinator = context.read<AudioCoordinator>();

            if (playbackState.isCurrent && playbackState.isPlaying) {
              await radio.pause();
            } else if (playbackState.isCurrent && !playbackState.isPlaying) {
              await radio.resume();
            } else {
              await coordinator.playSurahTrack(
                station: station,
                surahNumber: surah.number,
                isLocal: isActuallyDownloaded,
                localPath: localPath,
              );
            }
          },
          child: Container(
            width: RsSizes.surahPlayBtnSize,
            height: RsSizes.surahPlayBtnSize,
            decoration: RsShapes.surahPlayBtn(
              isCurrentSurah: playbackState.isCurrent,
              primary: primary,
            ),
            child: playbackState.isBuffering
                ? const Padding(
              padding: EdgeInsets.all(8),
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
                : Icon(
              playbackState.isCurrent && playbackState.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 20,
              color: playbackState.isCurrent
                  ? Colors.white
                  : primary,
            ),
          ),
        ),
      ],
    );
  }

  void _downloadSurah(BuildContext context) {
    final surahUrl = station.surahStreamUrl(surah.number);

    if (surahUrl == null || surahUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr.radioSurahUrlUnavailable,
            style: GoogleFonts.cairo(),
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final stationDirName = station.name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
        .replaceAll(RegExp(r'\s+'), '_')
        .trim();

    final surahFileName = surah.name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
        .replaceAll(RegExp(r'\s+'), '_')
        .trim();

    final tempItem = RecitationItem(
      title: surah.name,
      subtitle: station.name,
      emoji: station.iconEmoji,
      audioUrl: surahUrl,
      imageUrl: station.imageUrl,
    );

    context.read<ItemDownloadService>().downloadItem(
      tempItem,
      customDir: stationDirName,
      customFileName: surahFileName,
    );

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr.radioDownloadingSurah(surah.localizedName(context)),
          style: GoogleFonts.cairo(),
        ),
        backgroundColor: primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

class _RsPlaybackState {
  final bool isCurrent;
  final bool isPlaying;
  final bool isBuffering;

  const _RsPlaybackState({
    required this.isCurrent,
    required this.isPlaying,
    required this.isBuffering,
  });

  @override
  bool operator ==(Object other) {
    return other is _RsPlaybackState &&
        other.isCurrent == isCurrent &&
        other.isPlaying == isPlaying &&
        other.isBuffering == isBuffering;
  }

  @override
  int get hashCode => Object.hash(isCurrent, isPlaying, isBuffering);
}