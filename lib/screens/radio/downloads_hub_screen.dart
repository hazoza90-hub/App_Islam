import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/quran_data.dart';
import 'package:islamic_app/screens/radio/data/radio_data.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/helpers/playback_helper.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/services/radio_download_service.dart';
import 'package:islamic_app/screens/radio/surah_player_screen.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/video_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets/global_radio_mini_bar.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_colors.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:provider/provider.dart';

class DownloadsHubScreen extends StatefulWidget {
  final Color primary;

  const DownloadsHubScreen({super.key, required this.primary});

  @override
  State<DownloadsHubScreen> createState() => _DownloadsHubScreenState();
}

class _DownloadsHubScreenState extends State<DownloadsHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    _tabController.dispose();
    super.dispose();
  }

  Future<String> _computeTotalSize(List<String> paths) async {
    int totalBytes = 0;
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.exists()) {
          totalBytes += await file.length();
        }
      } catch (_) {}
    }
    if (totalBytes < 1024 * 1024) {
      return '${(totalBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Consumer3<
      RadioDownloadService,
      ItemDownloadService,
      VideoDownloadService
    >(
      builder: (context, radioDl, itemDl, videoDl, _) {
        final surahsMap = radioDl.allDownloadedSurahsByStation;
        final recitations =
            itemDl.downloadedItems
                .where((i) => !itemDl.isSurahMirroredUrl(i.audioUrl))
                .toList();
        final videos = videoDl.downloadedVideos;

        final surahsCount = radioDl.totalDownloadedSurahsCount;
        final totalCount = surahsCount + recitations.length + videos.length;

        final allPaths = <String>[
          ...recitations.map((e) => e.localPath),
          ...videos.map((e) => e.localPath),
        ];

        return Scaffold(
          backgroundColor: RadioColors.background(context),
          body: SafeArea(
            child: Column(
              children: [
                _buildHeader(context, isDark, totalCount, surahsMap.keys, radioDl, allPaths),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Container(
                    decoration: BoxDecoration(
                      color:
                          isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.black.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      indicator: BoxDecoration(
                        color: widget.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      labelColor: Colors.white,
                      unselectedLabelColor:
                          isDark ? Colors.white60 : Colors.black54,
                      labelStyle: GoogleFonts.cairo(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                      tabs: [
                        Tab(
                          text:
                              '${context.tr.radioDownloadsSurahsTab} ($surahsCount)',
                        ),
                        Tab(
                          text:
                              '${context.tr.radioDownloadsRecitationsTab} (${recitations.length})',
                        ),
                        Tab(
                          text:
                              '${context.tr.radioDownloadsVideosTab} (${videos.length})',
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _SurahsTab(
                        surahsMap: surahsMap,
                        primary: widget.primary,
                        isDark: isDark,
                        radioDl: radioDl,
                      ),
                      _RecitationsTab(
                        items: recitations,
                        primary: widget.primary,
                        isDark: isDark,
                        itemDl: itemDl,
                      ),
                      _VideosTab(
                        videos: videos,
                        primary: widget.primary,
                        isDark: isDark,
                        videoDl: videoDl,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    bool isDark,
    int totalCount,
    Iterable<int> stationIds,
    RadioDownloadService radioDl,
    List<String> otherPaths,
  ) {
    return FutureBuilder<List<String>>(
      future: Future.wait([
        for (final id in stationIds) ...[
          radioDl.getDownloadedPaths(id).then((list) => list.join('\n')),
        ],
      ]),
      builder: (_, snap) {
        final surahPaths =
            (snap.data ?? const <String>[])
                .expand((joined) => joined.split('\n'))
                .where((p) => p.trim().isNotEmpty)
                .toList();
        final allPaths = <String>[...surahPaths, ...otherPaths];

        return FutureBuilder<String>(
          future: _computeTotalSize(allPaths),
          builder: (_, sizeSnap) {
            final sizeStr = sizeSnap.data ?? '...';
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color:
                            isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.05),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 17,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr.radioDownloadsHubTitle,
                          style: GoogleFonts.cairo(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: RadioColors.textPrimary(context),
                          ),
                        ),
                        Text(
                          context.tr.radioDownloadsTotalSummary(
                            totalCount,
                            sizeStr,
                          ),
                          style: GoogleFonts.cairo(
                            fontSize: 11.5,
                            color: RadioColors.textSecondary(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _SurahsTab extends StatelessWidget {
  final Map<int, Set<int>> surahsMap;
  final Color primary;
  final bool isDark;
  final RadioDownloadService radioDl;

  const _SurahsTab({
    required this.surahsMap,
    required this.primary,
    required this.isDark,
    required this.radioDl,
  });

  @override
  Widget build(BuildContext context) {
    if (surahsMap.isEmpty) {
      return _EmptyDownloadsView(
        icon: Icons.menu_book_rounded,
        message: context.tr.radioNoDownloadedSurahs,
        isDark: isDark,
      );
    }

    final stationEntries = surahsMap.entries.toList();
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      itemCount: stationEntries.length,
      itemBuilder: (context, i) {
        final stationId = stationEntries[i].key;
        final surahNums = stationEntries[i].value.toList()..sort();
        final station =
            RadioStationsData.byId(stationId) ??
            IslamicRadioStation(
              id: stationId,
              name: context.tr.radioUnknown,
              nameEn: context.tr.radioUnknown,
              url: '',
              category: 'تلاوات',
              categoryEn: 'Recitations',
              description: '',
              descriptionEn: '',
              iconEmoji: '🎙️',
            );

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color:
                isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: primary.withValues(alpha: isDark ? 0.22 : 0.14),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    station.iconEmoji,
                    style: const TextStyle(fontSize: 20),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      station.localizedName(context),
                      style: GoogleFonts.cairo(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: RadioColors.textPrimary(context),
                      ),
                    ),
                  ),
                  Text(
                    context.tr.radioSurahsCount(surahNums.length),
                    style: GoogleFonts.cairo(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...surahNums.map((num) {
                final surah = QuranData.surahByNumber(num);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () async {
                            final path = await radioDl.getSurahPath(
                              stationId,
                              num,
                            );
                            if (path == null || !context.mounted) return;
                            final coordinator = context.read<AudioCoordinator>();
                            await coordinator.playSurahTrack(
                              station: station,
                              surahNumber: num,
                              isLocal: true,
                              localPath: path,
                            );
                            if (!context.mounted) return;
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder:
                                    (_) => SurahPlayerScreen(
                                      station: station,
                                      surahNumber: num,
                                      primary: primary,
                                      isOnline: false,
                                    ),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.play_circle_filled_rounded,
                                  color: primary,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    surah.localizedName(context),
                                    style: GoogleFonts.cairo(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: RadioColors.textPrimary(context),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: Colors.redAccent,
                          size: 20,
                        ),
                        onPressed:
                            () => _confirmAction(
                              context,
                              title: context.tr.radioDeleteDownload,
                              message: context.tr.radioDeleteSurahConfirm(
                                surah.localizedName(context),
                              ),
                              onConfirm: () => radioDl.deleteSurah(stationId, num),
                            ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      },
    );
  }
}

class _RecitationsTab extends StatelessWidget {
  final List<
    ({
      String itemId,
      String localPath,
      String title,
      String subtitle,
      String? audioUrl,
    })
  >
  items;
  final Color primary;
  final bool isDark;
  final ItemDownloadService itemDl;

  const _RecitationsTab({
    required this.items,
    required this.primary,
    required this.isDark,
    required this.itemDl,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return _EmptyDownloadsView(
        icon: Icons.headphones_rounded,
        message: context.tr.radioNoDownloadedRecitations,
        isDark: isDark,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final item = items[i];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color:
                isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: primary.withValues(alpha: isDark ? 0.2 : 0.12),
            ),
          ),
          child: Row(
            children: [
              InkWell(
                onTap:
                    () => PlaybackHelper.playLocalFile(
                      context: context,
                      item: RecitationItem(
                        title: item.title,
                        subtitle: item.subtitle,
                        emoji: '🎙️',
                        audioUrl: item.audioUrl ?? item.localPath,
                      ),
                      localPath: item.localPath,
                      primary: primary,
                    ),
                child: Icon(
                  Icons.play_circle_filled_rounded,
                  color: primary,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: RadioColors.textPrimary(context),
                      ),
                    ),
                    FutureBuilder<String>(
                      future: itemDl.getFileSize(item.itemId),
                      builder:
                          (_, snap) => Text(
                            item.subtitle.isNotEmpty
                                ? '${item.subtitle} • ${snap.data ?? '...'}'
                                : (snap.data ?? '...'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: 11,
                              color: RadioColors.textSecondary(context),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                  size: 20,
                ),
                onPressed:
                    () => _confirmAction(
                      context,
                      title: context.tr.radioDeleteDownload,
                      message: context.tr.radioDeleteItemConfirm(item.title),
                      onConfirm: () => itemDl.deleteDownload(item.itemId),
                    ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VideosTab extends StatelessWidget {
  final List<({String videoId, String localPath, String title})> videos;
  final Color primary;
  final bool isDark;
  final VideoDownloadService videoDl;

  const _VideosTab({
    required this.videos,
    required this.primary,
    required this.isDark,
    required this.videoDl,
  });

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) {
      return _EmptyDownloadsView(
        icon: Icons.videocam_off_rounded,
        message: context.tr.radioNoDownloadedVideos,
        isDark: isDark,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      itemCount: videos.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final v = videos[i];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color:
                isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: primary.withValues(alpha: isDark ? 0.2 : 0.12),
            ),
          ),
          child: Row(
            children: [
              InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (_) => VideoPlayerScreen(
                            item: RecitationSubItem(
                              title: v.title,
                              subtitle: context.tr.radioSavedOnDevice,
                              emoji: '🎬',
                              audioUrl: '',
                              videoUrl: v.localPath,
                              videoSource: VideoSource.direct,
                              mediaType: MediaType.video,
                            ),
                            primary: primary,
                          ),
                    ),
                  );
                },
                child: Icon(
                  Icons.play_circle_filled_rounded,
                  color: primary,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: RadioColors.textPrimary(context),
                      ),
                    ),
                    FutureBuilder<String>(
                      future: videoDl.getFileSize(v.videoId),
                      builder:
                          (_, snap) => Text(
                            snap.data ?? '...',
                            style: GoogleFonts.cairo(
                              fontSize: 11,
                              color: RadioColors.textSecondary(context),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                  size: 20,
                ),
                onPressed:
                    () => _confirmAction(
                      context,
                      title: context.tr.radioDeleteDownload,
                      message: context.tr.radioDeleteVideoConfirm,
                      onConfirm: () => videoDl.deleteDownload(v.videoId),
                    ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyDownloadsView extends StatelessWidget {
  final IconData icon;
  final String message;
  final bool isDark;

  const _EmptyDownloadsView({
    required this.icon,
    required this.message,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 48,
              color: isDark ? Colors.white24 : Colors.black26,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: RadioColors.textSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required Future<void> Function() onConfirm,
}) {
  showDialog(
    context: context,
    builder:
        (ctx) => AlertDialog(
          title: Text(
            title,
            style: GoogleFonts.cairo(fontWeight: FontWeight.w800),
          ),
          content: Text(message, style: GoogleFonts.cairo()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr.cancel, style: GoogleFonts.cairo()),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () async {
                Navigator.pop(ctx);
                await onConfirm();
              },
              child: Text(
                context.tr.radioDelete,
                style: GoogleFonts.cairo(color: Colors.white),
              ),
            ),
          ],
        ),
  );
}
