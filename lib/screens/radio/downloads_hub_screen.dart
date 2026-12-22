import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/quran_data.dart';
import 'package:islamic_app/screens/radio/data/radio_data.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/helpers/playback_helper.dart';
import 'package:islamic_app/screens/radio/models/download_progress_info.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/services/radio_download_service.dart';
import 'package:islamic_app/screens/radio/surah_player_screen.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/video_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets/global_radio_mini_bar.dart';
import 'package:islamic_app/screens/radio/widgets/unified_download_progress_card.dart';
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

  Future<String> _computeTotalSize(
    Iterable<int> stationIds,
    RadioDownloadService radioDl,
    List<String> otherPaths,
  ) async {
    int totalBytes = 0;
    final seenPaths = <String>{};
    for (final id in stationIds) {
      try {
        final paths = await radioDl.getDownloadedPaths(id);
        for (final path in paths) {
          if (!seenPaths.add(path)) continue;
          final file = File(path);
          if (await file.exists()) {
            totalBytes += await file.length();
          }
        }
      } catch (_) {}
    }
    for (final path in otherPaths) {
      if (!seenPaths.add(path)) continue;
      try {
        final file = File(path);
        if (await file.exists()) {
          totalBytes += await file.length();
        }
      } catch (_) {}
    }
    return DownloadProgressInfo.formatBytes(totalBytes);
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

        final activeEntries = <_ActiveDownloadEntry>[
          for (final info in itemDl.activeTasks)
            _ActiveDownloadEntry(
              info: info,
              onPause: () => itemDl.pauseDownload(info.id),
              onResume: () => itemDl.resumeDownload(info.id),
              onCancel: () => itemDl.cancelDownload(info.id),
            ),
          for (final info in videoDl.activeTasks)
            _ActiveDownloadEntry(
              info: info,
              onPause: () => videoDl.pauseDownload(info.id),
              onResume: () => videoDl.resumeDownload(info.id),
              onCancel: () => videoDl.cancelDownload(info.id),
            ),
          for (final info in radioDl.activeTasks)
            _ActiveDownloadEntry(
              info: info,
              onCancel: () {
                final stationId = int.tryParse(info.id.replaceFirst('radio_', ''));
                if (stationId != null) radioDl.cancelDownload(stationId);
              },
            ),
        ];

        return Scaffold(
          backgroundColor: RadioColors.background(context),
          body: SafeArea(
            child: Column(
              children: [
                _buildHeader(context, isDark, totalCount, surahsMap.keys, radioDl, allPaths),
                if (activeEntries.isNotEmpty)
                  _ActiveDownloadsSection(
                    entries: activeEntries,
                    primary: widget.primary,
                    isDark: isDark,
                  ),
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
    return FutureBuilder<String>(
      future: _computeTotalSize(stationIds, radioDl, otherPaths),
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
      itemCount: stationEntries.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return _DeleteAllBar(
            label: 'حذف جميع السور المحمّلة',
            isDark: isDark,
            onTap:
                () => _confirmAction(
                  context,
                  title: 'حذف جميع السور',
                  message: 'هل تريد حذف جميع السور المحمّلة من الجهاز؟',
                  onConfirm: () => radioDl.deleteAllStationsDownloads(),
                ),
          );
        }
        final entry = stationEntries[i - 1];
        final stationId = entry.key;
        final surahNums = entry.value.toList()..sort();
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
      itemCount: items.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (i == 0) {
          return _DeleteAllBar(
            label: 'حذف جميع التلاوات المحمّلة',
            isDark: isDark,
            onTap:
                () => _confirmAction(
                  context,
                  title: 'حذف جميع التلاوات',
                  message: 'هل تريد حذف جميع التلاوات المحمّلة من الجهاز؟',
                  onConfirm:
                      () => itemDl.deleteAllDownloads(
                        excludeSurahMirrored: true,
                      ),
                ),
          );
        }
        final item = items[i - 1];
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
      itemCount: videos.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (i == 0) {
          return _DeleteAllBar(
            label: 'حذف جميع الفيديوهات المحمّلة',
            isDark: isDark,
            onTap:
                () => _confirmAction(
                  context,
                  title: 'حذف جميع الفيديوهات',
                  message: 'هل تريد حذف جميع الفيديوهات المحمّلة من الجهاز؟',
                  onConfirm: () => videoDl.deleteAllDownloads(),
                ),
          );
        }
        final v = videos[i - 1];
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

class _ActiveDownloadEntry {
  final DownloadProgressInfo info;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  const _ActiveDownloadEntry({
    required this.info,
    this.onPause,
    this.onResume,
    this.onCancel,
  });
}

class _ActiveDownloadsSection extends StatelessWidget {
  final List<_ActiveDownloadEntry> entries;
  final Color primary;
  final bool isDark;

  const _ActiveDownloadsSection({
    required this.entries,
    required this.primary,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.34;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color:
            isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: primary.withValues(alpha: isDark ? 0.25 : 0.16),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                Icon(Icons.downloading_rounded, size: 17, color: primary),
                const SizedBox(width: 6),
                Text(
                  'جارٍ التحميل الآن (${entries.length})',
                  style: GoogleFonts.cairo(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: RadioColors.textPrimary(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: entries.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (_, i) {
                final entry = entries[i];
                return UnifiedDownloadProgressCard(
                  info: entry.info,
                  primary: primary,
                  compact: true,
                  forceDark: isDark,
                  onPause: entry.onPause,
                  onResume: entry.onResume,
                  onCancel: entry.onCancel,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DeleteAllBar extends StatelessWidget {
  final String label;
  final bool isDark;
  final VoidCallback onTap;

  const _DeleteAllBar({
    required this.label,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: TextButton.icon(
          onPressed: onTap,
          icon: const Icon(
            Icons.delete_sweep_rounded,
            size: 18,
            color: Colors.redAccent,
          ),
          label: Text(
            label,
            style: GoogleFonts.cairo(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.redAccent,
            ),
          ),
        ),
      ),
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
