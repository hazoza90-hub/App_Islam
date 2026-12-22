// lib/screens/radio/widgets_recitations_screen/rec_sub_items_download_screen.dart

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/download_progress_info.dart';
import 'package:islamic_app/screens/radio/widgets/unified_download_progress_card.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:provider/provider.dart';

import 'theme/rec_colors.dart';

class RecSubItemsDownloadScreen extends StatefulWidget {
  final RecitationItem parentItem;
  final Color primary;

  const RecSubItemsDownloadScreen({
    super.key,
    required this.parentItem,
    required this.primary,
  });

  @override
  State<RecSubItemsDownloadScreen> createState() =>
      _RecSubItemsDownloadScreenState();
}

class _RecSubItemsDownloadScreenState
    extends State<RecSubItemsDownloadScreen> {
  final Set<int> _selectedIndices = {};

  late final List<RecitationSubItem> _subItems;
  late final Map<int, RecitationItem> _tempItemsByIndex;
  late final Map<int, String> _itemIdsByIndex;

  @override
  void initState() {
    super.initState();

    _subItems = widget.parentItem.allSubItems;
    _tempItemsByIndex = {};
    _itemIdsByIndex = {};

    for (int i = 0; i < _subItems.length; i++) {
      final sub = _subItems[i];
      final tempItem = RecitationItem(
        title: sub.title,
        subtitle: sub.subtitle,
        emoji: sub.emoji,
        audioUrl: sub.audioUrl,
        imageUrl: sub.imageUrl ?? widget.parentItem.imageUrl,
      );
      _tempItemsByIndex[i] = tempItem;
      _itemIdsByIndex[i] = ItemDownloadService.itemIdFromRecitationItem(tempItem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final safePadding = MediaQuery.of(context).padding;
    final bgColors = RecColors.bgGradient(context).colors;

    return Scaffold(
      backgroundColor: RecColors.background(context),
      body: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _DlBgPainter(
                    primary: widget.primary,
                    backgroundColors: bgColors,
                  ),
                ),
              ),
            ),

            Consumer<ItemDownloadService>(
              builder: (_, service, __) {
                final downloadedIndices = <int>{};
                final trackedByIndex = <int, DownloadProgressInfo>{};

                for (final entry in _itemIdsByIndex.entries) {
                  final index = entry.key;
                  final itemId = entry.value;

                  if (service.isDownloaded(itemId)) {
                    downloadedIndices.add(index);
                  }
                  final info = service.getProgressInfo(itemId);
                  if (info != null && info.isTrackedActive) {
                    trackedByIndex[index] = info;
                  }
                }

                final snapshot = _SubDownloadsSnapshot(
                  downloadedIndices: downloadedIndices,
                  trackedByIndex: trackedByIndex,
                );

                return Column(
                  children: [
                    SizedBox(height: safePadding.top),
                    _buildAppBar(),
                    _buildParentInfo(snapshot),
                    _buildQuickSelect(snapshot),
                    Expanded(child: _buildItemsList(snapshot, service)),
                    _buildDownloadButton(snapshot, service),
                  ],
                );
              },
            ),
          ],
        ),
      );
  }

  Widget _buildAppBar() {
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
                color: RecColors.iconBackground(context),
                shape: BoxShape.circle,
                border: Border.all(
                  color: RecColors.iconBorder(context),
                ),
              ),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 17,
                color: RecColors.iconColor(context),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              context.tr.radioDownloadRecitations,
              style: GoogleFonts.cairo(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: RecColors.textPrimary(context),
              ),
            ),
          ),
          if (_selectedIndices.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: RecColors.primary(widget.primary, 0.2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: RecColors.primary(widget.primary, 0.4),
                ),
              ),
              child: Text(
                context.tr.radioRecitationsCount(_selectedIndices.length),
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: widget.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildParentInfo(_SubDownloadsSnapshot snapshot) {
    final downloadedCount = snapshot.downloadedIndices.length;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RecColors.cardBackground(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: RecColors.primary(widget.primary, 0.1),
        ),
        boxShadow: [
          BoxShadow(
            color: RecColors.black(0.15),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  RecColors.primary(widget.primary, 0.2),
                  RecColors.goldOpacity(0.15),
                ],
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                widget.parentItem.emoji,
                style: const TextStyle(fontSize: 26),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.parentItem.title,
                  style: GoogleFonts.cairo(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: RecColors.textPrimary(context),
                    height: 1.3,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (downloadedCount > 0) ...[
                      const Icon(
                        Icons.download_done_rounded,
                        size: 13,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        context.tr.radioDownloadedOutOfTotal(
                            downloadedCount, _subItems.length),
                        style: GoogleFonts.cairo(
                          fontSize: 11,
                          color: Colors.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ] else
                      Text(
                        context.tr.radioAvailableRecitationsCount(_subItems.length),
                        style: GoogleFonts.cairo(
                          fontSize: 11,
                          color: RecColors.textSecondary(context),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickSelect(_SubDownloadsSnapshot snapshot) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          _quickBtn(
            label: context.tr.radioSelectAll,
            icon: Icons.select_all_rounded,
            onTap: () {
              setState(() {
                for (int i = 0; i < _subItems.length; i++) {
                  if (!snapshot.downloadedIndices.contains(i) &&
                      !snapshot.trackedByIndex.containsKey(i)) {
                    _selectedIndices.add(i);
                  }
                }
              });
            },
          ),
          const SizedBox(width: 8),
          _quickBtn(
            label: context.tr.radioDeselectAll,
            icon: Icons.deselect_rounded,
            onTap: () => setState(() => _selectedIndices.clear()),
          ),
        ],
      ),
    );
  }

  Widget _quickBtn({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: RecColors.primary(widget.primary, 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: RecColors.primary(widget.primary, 0.12),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: widget.primary),
              const SizedBox(height: 2),
              Text(
                label,
                style: GoogleFonts.cairo(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: widget.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItemsList(
    _SubDownloadsSnapshot snapshot,
    ItemDownloadService service,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: _subItems.length,
      addAutomaticKeepAlives: false,
      addRepaintBoundaries: true,
      itemBuilder: (_, i) {
        final sub = _subItems[i];
        final itemId = _itemIdsByIndex[i]!;
        final isDownloaded = snapshot.downloadedIndices.contains(i);
        final trackedInfo = snapshot.trackedByIndex[i];
        final isSelected = _selectedIndices.contains(i);

        return GestureDetector(
          onTap: () {
            if (isDownloaded || trackedInfo != null) return;
            setState(() {
              if (isSelected) {
                _selectedIndices.remove(i);
              } else {
                _selectedIndices.add(i);
              }
            });
          },
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: isSelected
                  ? RecColors.primary(widget.primary, 0.1)
                  : isDownloaded
                  ? Colors.green.withValues(alpha: 0.06)
                  : RecColors.cardBackground(context),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected
                    ? RecColors.primary(widget.primary, 0.35)
                    : isDownloaded
                    ? Colors.green.withValues(alpha: 0.2)
                    : RecColors.primary(widget.primary, 0.06),
                width: isSelected ? 1.2 : 0.6,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? RecColors.primary(widget.primary, 0.15)
                            : isDownloaded
                            ? Colors.green.withValues(alpha: 0.12)
                            : RecColors.iconBackground(context),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: isDownloaded
                            ? const Icon(
                          Icons.download_done_rounded,
                          size: 16,
                          color: Colors.green,
                        )
                            : isSelected
                            ? Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: widget.primary,
                        )
                            : Text(
                          '${i + 1}',
                          style: GoogleFonts.cairo(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: RecColors.textSecondary(context),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            sub.title,
                            style: GoogleFonts.cairo(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isSelected
                                  ? widget.primary
                                  : isDownloaded
                                  ? Colors.green
                                  : RecColors.textPrimary(context),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${sub.subtitle}${sub.durationStr.isNotEmpty ? ' • ${sub.durationStr}' : ''}',
                            style: GoogleFonts.cairo(
                              fontSize: 10,
                              color: RecColors.textHint(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      isDownloaded ? '✓' : '',
                      style: GoogleFonts.cairo(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDownloaded
                            ? Colors.green
                            : RecColors.textHint(context),
                      ),
                    ),
                  ],
                ),
                if (trackedInfo != null) ...[
                  const SizedBox(height: 8),
                  UnifiedDownloadProgressCard(
                    info: trackedInfo,
                    primary: widget.primary,
                    showTitle: false,
                    compact: true,
                    onPause: () => service.pauseDownload(itemId),
                    onResume: () => service.resumeDownload(itemId),
                    onCancel: () => service.cancelDownload(itemId),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDownloadButton(
    _SubDownloadsSnapshot snapshot,
    ItemDownloadService service,
  ) {
    final actualSelected = _selectedIndices
        .where((i) =>
            !snapshot.downloadedIndices.contains(i) &&
            !snapshot.trackedByIndex.containsKey(i))
        .length;

    final trackedList = snapshot.trackedByIndex.values.toList();
    final trackedIds = snapshot.trackedByIndex.keys
        .map((i) => _itemIdsByIndex[i]!)
        .toSet();
    final hasBatch = trackedList.isNotEmpty;
    final hasRunning = trackedList.any((t) => t.isDownloading || t.isQueued);
    final activeTask = trackedList.cast<DownloadProgressInfo?>().firstWhere(
      (t) => t!.isDownloading,
      orElse: () => trackedList.isNotEmpty ? trackedList.first : null,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: RecColors.cardBackground(context),
        border: Border(
          top: BorderSide(
            color: RecColors.primary(widget.primary, 0.08),
            width: 0.5,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasBatch) ...[
            if (activeTask != null) ...[
              UnifiedDownloadProgressCard(
                info: activeTask,
                primary: widget.primary,
                compact: true,
                onPause:
                    hasRunning
                        ? () => service.pauseAll(onlyIds: trackedIds)
                        : null,
                onResume:
                    !hasRunning
                        ? () => service.resumeAll(onlyIds: trackedIds)
                        : null,
                onCancel: () => service.cancelAll(onlyIds: trackedIds),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: _actionBtn(
                    label:
                        hasRunning
                            ? 'إيقاف الكل (${trackedList.length})'
                            : 'استئناف الكل (${trackedList.length})',
                    icon:
                        hasRunning
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                    color: hasRunning ? Colors.orange : widget.primary,
                    onTap: () {
                      if (hasRunning) {
                        service.pauseAll(onlyIds: trackedIds);
                      } else {
                        service.resumeAll(onlyIds: trackedIds);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _actionBtn(
                    label: 'إلغاء الكل',
                    icon: Icons.close_rounded,
                    color: Colors.red,
                    onTap: () => service.cancelAll(onlyIds: trackedIds),
                  ),
                ),
              ],
            ),
            if (actualSelected > 0) const SizedBox(height: 8),
          ],
          if (actualSelected > 0) ...[
            if (!hasBatch) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: RecColors.primary(widget.primary, 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _summaryItem(
                      context.tr.radioWillDownload,
                      context.tr.radioRecitationsCount(actualSelected),
                      widget.primary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            _actionBtn(
              label: context.tr.radioDownloadNRecitations(actualSelected),
              icon: Icons.download_rounded,
              color: widget.primary,
              onTap: _startDownload,
            ),
          ] else if (!hasBatch)
            Container(
              height: 52,
              decoration: BoxDecoration(
                color: RecColors.iconBackground(context),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Center(
                child: Text(
                  context.tr.radioSelectRecitationsToDownload,
                  style: GoogleFonts.cairo(
                    fontSize: 14,
                    color: RecColors.textHint(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _summaryItem(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: GoogleFonts.cairo(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(
          label,
          style: GoogleFonts.cairo(
            fontSize: 10,
            color: RecColors.textPrimary(context),
          ),
        ),
      ],
    );
  }

  Widget _actionBtn({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [color, color.withValues(alpha: 0.8)],
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: RecColors.primary(color, 0.3),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _startDownload() {
    final service = context.read<ItemDownloadService>();

    for (final i in _selectedIndices) {
      final tempItem = _tempItemsByIndex[i];
      if (tempItem != null) {
        service.downloadItem(tempItem);
      }
    }

    setState(() => _selectedIndices.clear());
  }
}

class _SubDownloadsSnapshot {
  final Set<int> downloadedIndices;
  final Map<int, DownloadProgressInfo> trackedByIndex;

  const _SubDownloadsSnapshot({
    required this.downloadedIndices,
    required this.trackedByIndex,
  });
}

class _DlBgPainter extends CustomPainter {
  final Color primary;
  final List<Color> backgroundColors;

  _DlBgPainter({
    required this.primary,
    required this.backgroundColors,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = LinearGradient(
        colors: backgroundColors,
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      bg,
    );

    final glow = Paint()..style = PaintingStyle.fill;
    glow.shader = RadialGradient(
      colors: [
        primary.withValues(alpha: 0.06),
        Colors.transparent,
      ],
    ).createShader(
      Rect.fromCircle(
        center: Offset(size.width * 0.5, 0),
        radius: size.width * 0.8,
      ),
    );

    canvas.drawCircle(
      Offset(size.width * 0.5, 0),
      size.width * 0.8,
      glow,
    );
  }

  @override
  bool shouldRepaint(covariant _DlBgPainter old) =>
      old.primary != primary ||
          old.backgroundColors != backgroundColors;
}