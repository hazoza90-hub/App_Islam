// lib/screens/radio/widgets_recitations_screen/rec_sub_items_screen.dart

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/widgets/modern_bottom_player.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_item_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_sub_items_download_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/playlist_service.dart';
import 'package:islamic_app/screens/radio/video/helpers/video_launcher.dart';
import 'package:provider/provider.dart';

import '../models/download_progress_info.dart';
import '../services/offline_radio_service.dart';
import '../services/online_surah_service.dart';
import '../widgets/global_radio_mini_bar.dart';
import '../widgets/unified_download_progress_card.dart';
import '../widgets_radio_screen/theme/radio_colors.dart';
import 'duration_text.dart';
import 'models/downloadable_item.dart';
import 'theme/rec_colors.dart';

class RecSubItemsScreen extends StatefulWidget {
  final RecitationItem parentItem;
  final Color primary;

  const RecSubItemsScreen({
    super.key,
    required this.parentItem,
    required this.primary,
  });

  @override
  State<RecSubItemsScreen> createState() => _RecSubItemsScreenState();
}

class _RecSubItemsScreenState extends State<RecSubItemsScreen>
    with TickerProviderStateMixin {
  late AnimationController _bgController;
  late AnimationController _equalizerController;

  // â•گâ•گ ط£ط¶ظپ ظ‡ط°ط§ â•گâ•گ
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  // â•گâ•گ ط£ط¶ظپ ظ‡ط°ط§ â•گâ•گ
  List<RecitationSubItem> get _filteredSubItems {
    // ظپظ‚ط· ط§ظ„ط¹ظ†ط§طµط± ط§ظ„ظ…ظپط±ط¯ط© (ط¨ط¯ظˆظ† ط£ظ‚ط³ط§ظ…)
    final all = widget.parentItem.subItems ?? [];
    if (_searchQuery.trim().isEmpty) return all;

    final query = _searchQuery.trim().toLowerCase();
    return all.where((sub) {
      return sub.title.toLowerCase().contains(query) ||
          sub.subtitle.toLowerCase().contains(query);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    _bgController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();

    _equalizerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    _debounce?.cancel();
    _bgController.dispose();
    _equalizerController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  // ط£ط¶ظپ getter ظ„ظ„ط£ظ‚ط³ط§ظ… ط§ظ„ظ…ظپظ„طھط±ط©
  List<RecitationSubSection> get _filteredSections {
    final sections = widget.parentItem.subSections ?? [];
    if (_searchQuery.trim().isEmpty) return sections;

    final query = _searchQuery.trim().toLowerCase();
    return sections.where((section) {
      // ط¨ط­ط« ظپظٹ ط¹ظ†ظˆط§ظ† ط§ظ„ظ‚ط³ظ…
      if (section.title.toLowerCase().contains(query)) return true;
      // ط¨ط­ط« ظپظٹ ط¹ظ†ط§طµط± ط§ظ„ظ‚ط³ظ…
      return section.items.any((sub) =>
      sub.title.toLowerCase().contains(query) ||
          sub.subtitle.toLowerCase().contains(query));
    }).toList();
  }

// â•گâ•گ ط¨ظ†ط§ط، ط§ظ„ظ…ط­طھظˆظ‰ (ط£ظ‚ط³ط§ظ… + ط¹ظ†ط§طµط± ظ…ظپط±ط¯ط©) â•گâ•گ
  Widget _buildContent() {
    final safePadding = MediaQuery.of(context).padding;
    final hasSections = _filteredSections.isNotEmpty;
    final hasLooseItems = _filteredSubItems.isNotEmpty;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 190 + safePadding.bottom),
      physics: const BouncingScrollPhysics(),
      children: [
        // â•گâ•گ ط§ظ„ط£ظ‚ط³ط§ظ… â•گâ•گ
        if (hasSections)
          ..._filteredSections.map((section) =>
              _buildSection(section)),

        // â•گâ•گ ط§ظ„ط¹ظ†ط§طµط± ط§ظ„ظ…ظپط±ط¯ط© (subItems ط¨ط¯ظˆظ† ظ‚ط³ظ…) â•گâ•گ
        if (hasLooseItems && hasSections) ...[
          const SizedBox(height: 16),
          _buildSectionHeader(context.tr.radioOtherRecitations, '🎵'),
        ],

        if (hasLooseItems)
          ..._filteredSubItems.asMap().entries.map((entry) {
            final allSubs = widget.parentItem.allSubItems;
            final realIndex = allSubs.indexOf(entry.value);

            final downloadItem = RecitationItem(
              title: entry.value.title,
              subtitle: entry.value.subtitle,
              emoji: entry.value.emoji,
              audioUrl: entry.value.audioUrl,
              imageUrl: entry.value.imageUrl ?? widget.parentItem.imageUrl,
            );

            final itemId =
            ItemDownloadService.itemIdFromRecitationItem(downloadItem);

            return _SubItemTile(
              subItem: entry.value,
              parentItem: widget.parentItem,
              index: realIndex >= 0 ? realIndex : entry.key,
              primary: widget.primary,
              equalizerController: _equalizerController,
              itemId: itemId,
              downloadItem: downloadItem,
            );
          }),
      ],
    );
  }

// â•گâ•گ ط¹ظ†ظˆط§ظ† ط§ظ„ظ‚ط³ظ… â•گâ•گ
  Widget _buildSectionHeader(String title, String emoji) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: widget.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(emoji, style: const TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.cairo(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: RadioColors.textPrimary(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

// â•گâ•گ ظ‚ط³ظ… ظƒط§ظ…ظ„ â•گâ•گ
  Widget _buildSection(RecitationSubSection section) {
    final allSubs = widget.parentItem.allSubItems;

    // ظپظ„طھط±ط© ط§ظ„ط¹ظ†ط§طµط± ط¯ط§ط®ظ„ ط§ظ„ظ‚ط³ظ… ط­ط³ط¨ ط§ظ„ط¨ط­ط«
    List<RecitationSubItem> sectionItems;
    if (_searchQuery.trim().isEmpty) {
      sectionItems = section.items;
    } else {
      final query = _searchQuery.trim().toLowerCase();
      sectionItems = section.items.where((sub) =>
      sub.title.toLowerCase().contains(query) ||
          sub.subtitle.toLowerCase().contains(query)).toList();
    }

    if (sectionItems.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSectionHeader(section.title, section.emoji),
        ...sectionItems.map((sub) {
          final realIndex = allSubs.indexOf(sub);

          final downloadItem = RecitationItem(
            title: sub.title,
            subtitle: sub.subtitle,
            emoji: sub.emoji,
            audioUrl: sub.audioUrl,
            imageUrl: sub.imageUrl ?? widget.parentItem.imageUrl,
          );

          final itemId =
          ItemDownloadService.itemIdFromRecitationItem(downloadItem);

          return _SubItemTile(
            subItem: sub,
            parentItem: widget.parentItem,
            index: realIndex >= 0 ? realIndex : 0,
            primary: widget.primary,
            equalizerController: _equalizerController,
            itemId: itemId,
            downloadItem: downloadItem,
          );
        }),
        const SizedBox(height: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final safePadding = MediaQuery.of(context).padding;
    final isTablet = size.width > 600;
    final hasAnyPlayableAudio = widget.parentItem.allSubItems.any(
      (s) => s.hasPlayableAudio,
    );

    return Scaffold(
      backgroundColor: RecColors.background(context),
      body: Stack(
          children: [
            // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ ط§ظ„ط®ظ„ظپظٹط© â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _bgController,
                builder: (_, __) => CustomPaint(
                  painter: _SubItemsBgPainter(
                    progress: _bgController.value,
                    primary: widget.primary,
                    gold: RecColors.gold,
                    backgroundColors: RecColors.bgGradient(context).colors,
                  ),
                ),
              ),
            ),

            // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ ط§ظ„ظ…ط­طھظˆظ‰ â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
            Column(
              children: [
                SizedBox(height: safePadding.top),

                // AppBar
                _buildAppBar(isTablet),

                // Header
                _buildHeader(isTablet),

                // â•گâ•گ ط´ط±ظٹط· ط§ظ„ط¨ط­ط« - ط£ط¶ظپ ظ‡ط°ط§ â•گâ•گ
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _buildSearchBar(),
                ),

                // ط§ظ„ظ‚ط§ط¦ظ…ط©
                // ط§ط³طھط¨ط¯ظ„ ط§ظ„ظ€ Expanded ط§ظ„ط°ظٹ ظپظٹظ‡ ListView ط¨ظ‡ط°ط§:

                Expanded(
                  child: RepaintBoundary(
                    child: _filteredSubItems.isEmpty && _filteredSections.isEmpty
                        ? _buildEmptySearch(context)
                        : _buildContent(),
                  ),
                ),
              ],
            ),

            // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ ط§ظ„ظ…ط´ط؛ظ„ ط§ظ„ط³ظپظ„ظٹ â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Consumer3<RadioIntillegence, OfflineRadioService, OnlineSurahService>(
                builder: (_, online, offline, onlineSurah, __) {
                  final hasAny = online.currentStation != null ||
                      offline.currentStation != null ||
                      onlineSurah.currentStation != null;

                  if (!hasAny) {
                    return const SizedBox.shrink();
                  }

                  return RepaintBoundary(
                    child: ModernBottomPlayer(
                      primary: widget.primary,
                      isTablet: isTablet,
                      safePadding: safePadding,
                      equalizerController: _equalizerController,
                    ),
                  );
                },
              ),
            ),

            // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ FAB طھط­ظ…ظٹظ„ ط§ظ„طھظ„ط§ظˆط§طھ â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
            if (hasAnyPlayableAudio)
              Consumer<AudioCoordinator>(
              builder: (_, coordinator, __) {
                final hasPlayer = coordinator.hasActivePlayer;
                final playerHeight = hasPlayer ? 80.0 : 0.0;
                final bottomOffset = hasPlayer
                    ? playerHeight + safePadding.bottom + 12
                    : safePadding.bottom + 16;

                return Positioned(
                  bottom: bottomOffset,
                  left: 16,
                  right: 16,
                  child: GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => RecSubItemsDownloadScreen(
                            parentItem: widget.parentItem,
                            primary: widget.primary,
                          ),
                        ),
                      );
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            widget.primary,
                            widget.primary.withValues(alpha: 0.8),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: widget.primary.withValues(alpha: 0.4),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.download_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            context.tr.radioDownloadRecitations,
                            style: GoogleFonts.cairo(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      );
  }

  Widget _buildSearchBar() {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: RecColors.searchBackground(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: RecColors.searchBorder(context, widget.primary),
        ),
      ),
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onChanged: _onSearchChanged,
        style: GoogleFonts.cairo(
          fontSize: 13,
          color: RecColors.searchText(context),
        ),
        decoration: InputDecoration(
          hintText: context.tr.radioSearchRecitationsHint,
          hintStyle: GoogleFonts.cairo(
            color: RecColors.searchHint(context),
            fontSize: 12,
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: RecColors.primary(widget.primary, 0.5),
            size: 18,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? GestureDetector(
            onTap: () {
              _searchController.clear();
              _onSearchChanged('');
            },
            child: Icon(
              Icons.close_rounded,
              color: RecColors.searchHint(context),
              size: 16,
            ),
          )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }

  Timer? _debounce;

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        setState(() => _searchQuery = value);
      }
    });
  }

  Widget _buildEmptySearch([BuildContext? ctx]) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('🔍', style: TextStyle(fontSize: 44)),
          const SizedBox(height: 12),
          Text(
            context.tr.radioNoResultsForQuery(_searchQuery),
            style: GoogleFonts.cairo(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white54
                  : Colors.black45,
            ),
          ),
        ],
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ AppBar â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  Widget _buildAppBar(bool isTablet) {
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
                color: RecColors.iconColor(context),
                size: 17,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.parentItem.title,
                  style: GoogleFonts.cairo(
                    fontSize: isTablet ? 18 : 16,
                    fontWeight: FontWeight.w900,
                    color: RecColors.textPrimary(context),
                    height: 1.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  context.tr.radioRecitationsCount(widget.parentItem.subItemsCount),
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    color: RecColors.textSecondary(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ Header â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  Widget _buildHeader(bool isTablet) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            RecColors.primary(widget.primary, 0.15),
            RecColors.goldOpacity(0.08),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: RecColors.primary(widget.primary, 0.15),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  RecColors.primary(widget.primary, 0.25),
                  RecColors.goldOpacity(0.15),
                ],
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                widget.parentItem.emoji,
                style: const TextStyle(fontSize: 28),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.parentItem.title,
                  style: GoogleFonts.cairo(
                    fontSize: isTablet ? 16 : 14,
                    fontWeight: FontWeight.w800,
                    color: RecColors.textPrimary(context),
                    height: 1.2,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.parentItem.subtitle,
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    color: RecColors.textSecondary(context),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _statBadge(
                      '${widget.parentItem.subItemsCount}',
                      context.tr.radioTypeRecitation,
                      widget.primary,
                    ),
                    const SizedBox(width: 8),
                    _statBadge(
                      '📂',
                      context.tr.radioTypeGroup,
                      RecColors.gold,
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

  Widget _statBadge(String value, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: RecColors.primary(color, 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: RecColors.primary(color, 0.2)),
      ),
      child: Text(
        '$value $label',
        style: GoogleFonts.cairo(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
// ط¨ط·ط§ظ‚ط© ط§ظ„ط¹ظ†طµط± ط§ظ„ظپط±ط¹ظٹ
// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

class _SubItemTile extends StatelessWidget {
  final RecitationSubItem subItem;
  final RecitationItem parentItem;
  final int index;
  final Color primary;
  final AnimationController equalizerController;
  final String itemId;
  final RecitationItem downloadItem;

  const _SubItemTile({
    required this.subItem,
    required this.parentItem,
    required this.index,
    required this.primary,
    required this.equalizerController,
    required this.itemId,
    required this.downloadItem,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<ItemDownloadService>(
      builder: (_, service, __) {
        final info = service.getProgressInfo(itemId);
        final status = service.getStatus(itemId);
        final isDownloaded = service.isDownloaded(itemId);
        final localPath = service.getLocalPath(itemId);
        final trackedInfo =
            (info != null && info.isTrackedActive) ? info : null;
        final downloadState = _SubItemDownloadState(
          isDownloaded: isDownloaded,
          isDownloading: status == ItemDownloadStatus.downloading,
          status: status,
          progress: service.getProgress(itemId),
          localPath: localPath,
          trackedInfo: trackedInfo,
        );
        final stationId = (localPath ?? subItem.audioUrl).hashCode.abs();

        return Selector<RadioIntillegence, _SubItemPlaybackState>(
          selector: (_, radio) {
            final isCurrent = radio.currentStation?.id == stationId;
            return _SubItemPlaybackState(
              isCurrent: isCurrent,
              isPlaying: isCurrent && radio.isPlaying,
              isBuffering: isCurrent && radio.isBuffering,
            );
          },
          builder: (_, playbackState, __) {
            return GestureDetector(
              onTap: () => _handleTap(
                context,
                downloadState.isDownloaded,
                downloadState.localPath,
              ),
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: RecColors.itemBackground(
                    context,
                    isActive: playbackState.isCurrent,
                    primary: primary,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: RecColors.itemBorder(
                      context,
                      isActive: playbackState.isCurrent,
                      primary: primary,
                    ),
                    width: playbackState.isCurrent ? 1.2 : 0.5,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 32,
                          child: playbackState.isCurrent
                              ? _buildMiniEqualizer()
                              : Text(
                            '${index + 1}',
                            style: GoogleFonts.cairo(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: RecColors.textPrimary(context),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                subItem.title,
                                style: GoogleFonts.cairo(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: playbackState.isCurrent
                                      ? primary
                                      : RecColors.textPrimary(context),
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      subItem.subtitle,
                                      style: GoogleFonts.cairo(
                                        fontSize: 10,
                                        color: RecColors.textHint(context),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (subItem.hasPlayableAudio) ...[
                                    Text(
                                      ' • ',
                                      style: TextStyle(
                                        color: RecColors.textSecondary(context),
                                        fontSize: 10,
                                      ),
                                    ),
                                    DurationText(
                                      audioUrl: subItem.audioUrl,
                                      fallbackSeconds: subItem.durationSeconds,
                                      fontSize: 10,
                                      color: RecColors.textHint(context),
                                    ),
                                  ],
                                  if (downloadState.isDownloaded &&
                                      subItem.hasPlayableAudio) ...[
                                    const SizedBox(width: 6),
                                    const Icon(
                                      Icons.download_done_rounded,
                                      size: 11,
                                      color: Colors.green,
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (subItem.hasPlayableAudio) ...[
                              _buildDownloadBtn(
                                context,
                                downloadState,
                              ),
                              const SizedBox(width: 6),
                            ],
                            GestureDetector(
                              onTap: () => _handleTap(
                                context,
                                downloadState.isDownloaded,
                                downloadState.localPath,
                              ),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  gradient: playbackState.isCurrent
                                      ? LinearGradient(
                                    colors: [
                                      primary,
                                      primary.withValues(alpha: 0.8),
                                    ],
                                  )
                                      : null,
                                  color: playbackState.isCurrent
                                      ? null
                                      : (subItem.isYouTube || subItem.isVideoOnly
                                          ? Colors.redAccent
                                              .withValues(alpha: 0.14)
                                          : RecColors.primary(primary, 0.1)),
                                  shape: BoxShape.circle,
                                  boxShadow: playbackState.isCurrent
                                      ? [
                                    BoxShadow(
                                      color:
                                      RecColors.primary(primary, 0.3),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                      : null,
                                ),
                                child: playbackState.isBuffering
                                    ? const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                                    : Icon(
                                  playbackState.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 20,
                                  color: playbackState.isCurrent
                                      ? Colors.white
                                      : (subItem.isYouTube || subItem.isVideoOnly
                                          ? Colors.redAccent
                                          : primary),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (downloadState.trackedInfo != null) ...[
                      const SizedBox(height: 8),
                      UnifiedDownloadProgressCard(
                        info: downloadState.trackedInfo!,
                        primary: primary,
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
      },
    );
  }

  void _handleTap(
      BuildContext context,
      bool isDownloaded,
      String? localPath,
      ) {
    // رابط يوتيوب أو الفيديو فقط لا يُرسل إلى just_audio أبداً.
    if ((subItem.isYouTube || subItem.isVideoOnly) && subItem.hasVideo) {
      final ytPlaylist =
          subItem.isYouTube
              ? parentItem.allSubItems
                  .where((s) => s.isYouTube && s.hasVideo)
                  .toList()
              : null;
      final ytIdx =
          ytPlaylist == null
              ? 0
              : ytPlaylist.indexWhere((s) => s.videoUrl == subItem.videoUrl);
      VideoLauncher.openSingle(
        context: context,
        item: subItem,
        primary: primary,
        playlist: ytPlaylist,
        initialIndex: ytIdx >= 0 ? ytIdx : 0,
      );
      return;
    }
    final downloadService = context.read<ItemDownloadService>();

    final playlist = context.read<PlaylistService>();
    playlist.buildFromSubItems(
      parentItem: parentItem,
      downloadService: downloadService,
      startIndex: index,
    );

    final currentPlaylistItem = playlist.currentItem;
    if (currentPlaylistItem == null) return;

    final coordinator = context.read<AudioCoordinator>();
    final isLocalItem = isDownloaded && localPath != null;
    final useSharedEngine = RecItemPlayerScreen.usesSharedVideoAudioEngine(
      audioUrl: isLocalItem ? localPath : subItem.audioUrl,
      videoUrl: subItem.videoUrl,
      videoSource: subItem.videoSource,
      isLocal: isLocalItem,
    );
    if (useSharedEngine) {
      unawaited(coordinator.stopAll());
    } else {
      coordinator.playPlaylistItem(currentPlaylistItem);
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RecItemPlayerScreen(
          item: RecitationItem(
            title: subItem.title,
            subtitle: subItem.subtitle,
            emoji: subItem.emoji,
            imageUrl: subItem.imageUrl ?? parentItem.imageUrl,
            audioUrl: isDownloaded && localPath != null
                ? localPath
                : subItem.audioUrl,
          ),
          primary: primary,
          station: IslamicRadioStation(
            id: (localPath ?? subItem.audioUrl).hashCode.abs(),
            name: subItem.title,
            nameEn: subItem.title,
            url: localPath ?? subItem.audioUrl,
            category: parentItem.title,
            categoryEn: 'Recitations',
            description: subItem.subtitle,
            descriptionEn: subItem.subtitle,
            iconEmoji: subItem.emoji,
            imageUrl: subItem.imageUrl ?? parentItem.imageUrl,
          ),
          isLocal: isDownloaded && localPath != null,
          videoUrl: subItem.videoUrl,
          videoSource: subItem.videoSource,
          fromPlaylist: true,
        ),
      ),
    );
  }

  Widget _buildDownloadBtn(
    BuildContext context,
    _SubItemDownloadState state,
  ) {
    final isError = state.status == ItemDownloadStatus.error;
    final isPaused = state.status == ItemDownloadStatus.paused;
    final isQueued = state.status == ItemDownloadStatus.queued;

    return GestureDetector(
      onTap: () {
        final service = context.read<ItemDownloadService>();

        if (state.isDownloading || isQueued) {
          service.pauseDownload(itemId);
        } else if (isPaused || isError) {
          service.resumeDownload(itemId);
        } else if (state.isDownloaded) {
          _confirmDelete(context, service);
        } else {
          service.downloadItem(downloadItem);
        }
      },
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color:
              isError
                  ? Colors.red.withValues(alpha: 0.12)
                  : isPaused || isQueued
                  ? Colors.orange.withValues(alpha: 0.12)
                  : RecColors.downloadBadgeBackground(
                    context,
                    state.isDownloaded,
                    primary,
                  ),
          shape: BoxShape.circle,
          border: Border.all(
            color:
                isError
                    ? Colors.red.withValues(alpha: 0.3)
                    : isPaused || isQueued
                    ? Colors.orange.withValues(alpha: 0.3)
                    : RecColors.downloadBadgeBorder(
                      context,
                      state.isDownloaded,
                      primary,
                    ),
          ),
        ),
        child:
            state.isDownloading
                ? Padding(
                  padding: const EdgeInsets.all(7),
                  child: CircularProgressIndicator(
                    value: state.progress > 0 ? state.progress : null,
                    strokeWidth: 1.5,
                    color: Colors.orange,
                  ),
                )
                : Icon(
                  state.isDownloaded
                      ? Icons.download_done_rounded
                      : isError
                      ? Icons.refresh_rounded
                      : isPaused
                      ? Icons.play_arrow_rounded
                      : isQueued
                      ? Icons.schedule_rounded
                      : Icons.download_rounded,
                  size: 14,
                  color:
                      state.isDownloaded
                          ? Colors.green
                          : isError
                          ? Colors.redAccent
                          : (isPaused || isQueued ? Colors.orange : primary),
                ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, ItemDownloadService service) {
    showDialog<void>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: RecColors.cardBackground(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(
              context.tr.radioDeleteDownload,
              style: GoogleFonts.cairo(
                fontWeight: FontWeight.w800,
                color: RecColors.textPrimary(context),
              ),
            ),
            content: Text(
              context.tr.radioDeleteItemConfirm(subItem.title),
              style: GoogleFonts.cairo(
                color: RecColors.textSecondary(context),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  context.tr.cancel,
                  style: GoogleFonts.cairo(color: Colors.grey),
                ),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  service.deleteDownload(itemId);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  context.tr.radioDelete,
                  style: GoogleFonts.cairo(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
    );
  }

  Widget _buildMiniEqualizer() {
    return AnimatedBuilder(
      animation: equalizerController,
      builder: (_, __) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(3, (i) {
            final phase =
                equalizerController.value * 2 * pi + i * 0.9;
            final h = 4.0 + 10.0 * ((sin(phase) + 1) / 2);
            return Container(
              width: 3,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: 0.8),
              decoration: BoxDecoration(
                color: primary,
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      },
    );
  }
}

class _SubItemDownloadState {
  final bool isDownloaded;
  final bool isDownloading;
  final ItemDownloadStatus status;
  final double progress;
  final String? localPath;
  final DownloadProgressInfo? trackedInfo;

  const _SubItemDownloadState({
    required this.isDownloaded,
    required this.isDownloading,
    required this.status,
    required this.progress,
    required this.localPath,
    this.trackedInfo,
  });
}

class _SubItemPlaybackState {
  final bool isCurrent;
  final bool isPlaying;
  final bool isBuffering;

  const _SubItemPlaybackState({
    required this.isCurrent,
    required this.isPlaying,
    required this.isBuffering,
  });

  @override
  bool operator ==(Object other) {
    return other is _SubItemPlaybackState &&
        other.isCurrent == isCurrent &&
        other.isPlaying == isPlaying &&
        other.isBuffering == isBuffering;
  }

  @override
  int get hashCode => Object.hash(isCurrent, isPlaying, isBuffering);
}

// â•گâ•گ ط§ظ„ط®ظ„ظپظٹط© â•گâ•گ
class _SubItemsBgPainter extends CustomPainter {
  final double progress;
  final Color primary, gold;
  final List<Color> backgroundColors;

  _SubItemsBgPainter({
    required this.progress,
    required this.primary,
    required this.gold,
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
    for (int i = 0; i < 2; i++) {
      final phase = (progress + i * 0.5) % 1.0;
      final x = size.width * (0.3 + 0.4 * sin(phase * 2 * pi + i));
      final y = size.height * (0.1 + 0.15 * cos(phase * 2 * pi + i));
      final r = 110.0 + 40.0 * sin(phase * pi);

      glow.shader = RadialGradient(
        colors: [
          (i.isEven ? primary : gold).withValues(alpha: 0.06),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: Offset(x, y), radius: r));

      canvas.drawCircle(Offset(x, y), r, glow);
    }
  }

  @override
  bool shouldRepaint(covariant _SubItemsBgPainter old) =>
      old.progress != progress ||
          old.primary != primary ||
          old.gold != gold ||
          old.backgroundColors != backgroundColors;
}
