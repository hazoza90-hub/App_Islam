// lib/screens/radio/search_screen.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/recitation_surahs_screen.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/services/global_search_service.dart';
import 'package:islamic_app/screens/radio/services/radio_download_service.dart';
import 'package:islamic_app/screens/radio/surah_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_colors.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/models/downloadable_item.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_item_player_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_category_detail_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_sub_items_screen.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/video/helpers/video_launcher.dart';
import 'package:provider/provider.dart';

import 'data/quran_data.dart';
import 'data/radio_data.dart';

class RecSearchScreen extends StatefulWidget {
  final Color primary;
  final List<RecitationCategory> categories;

  const RecSearchScreen({
    super.key,
    required this.primary,
    required this.categories,
  });

  @override
  State<RecSearchScreen> createState() => _RecSearchScreenState();
}

class _RecSearchScreenState extends State<RecSearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  List<SearchResult> _results = [];
  Timer? _debounce;
  bool _isSearching = false;
  String? _activeFilterKey;
  String _lastQuery = '';

  // âœ… Cache ط§ظ„ظ‚ط±ط§ط، - طھظڈط­ط³ط¨ ظ…ط±ط© ظˆط§ط­ط¯ط©
  late final List<IslamicRadioStation> _reciters;

  // âœ… Cache ط¥ط­طµط§ط¦ظٹط§طھ ط«ط§ط¨طھط©
  late final int _recitersCount;
  late final int _stationsCount;

  static const Color _gold = Color(0xFFC8A44D);

  // âœ… Getter ظ…ط­ط³ظ‘ظ† ظ…ط¹ cache
  List<SearchResult> get _filteredResults {
    if (_activeFilterKey == null || _activeFilterKey == 'all') {
      return _results;
    }

    final typeMap = {
      'reciter': SearchResultType.reciter,
      'surah': SearchResultType.surah,
      'category': SearchResultType.category,
      'subItem': SearchResultType.subItem,
      'subSection': SearchResultType.subSection,
      'radioStation': SearchResultType.radioStation,
    };

    final targetType = typeMap[_activeFilterKey];
    if (targetType == null) return _results;

    return _results.where((r) => r.type == targetType).toList();
  }

  // âœ… ط­ط³ط§ط¨ filterCounts ظ…ط±ط© ظˆط§ط­ط¯ط© ظ…ظ† _results
  Map<String, int> get _filterCounts {
    final counts = <String, int>{'all': _results.length};

    for (final r in _results) {
      switch (r.type) {
        case SearchResultType.reciter:
          counts['reciter'] = (counts['reciter'] ?? 0) + 1;
          break;
        case SearchResultType.surah:
          counts['surah'] = (counts['surah'] ?? 0) + 1;
          break;
        case SearchResultType.category:
          counts['category'] = (counts['category'] ?? 0) + 1;
          break;
        case SearchResultType.subItem:
          counts['subItem'] = (counts['subItem'] ?? 0) + 1;
          break;
        case SearchResultType.subSection:
          counts['subSection'] = (counts['subSection'] ?? 0) + 1;
          break;
        case SearchResultType.radioStation:
          counts['radioStation'] = (counts['radioStation'] ?? 0) + 1;
          break;
      }
    }
    return counts;
  }

  @override
  void initState() {
    super.initState();

    // âœ… ط­ط³ط§ط¨ ظ…ط±ط© ظˆط§ط­ط¯ط©
    _reciters = RadioStationsData.all
        .where((s) => s.supportsDownload)
        .toList();
    _recitersCount = _reciters.length;
    _stationsCount = RadioStationsData.all.length;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await GlobalSearchService.initRecentSearches();
      if (mounted) {
        _focusNode.requestFocus();
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();

    if (query.trim() == _lastQuery.trim()) return;

    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;

      _lastQuery = query.trim();
      final trimmed = query.trim();

      if (trimmed.isEmpty) {
        setState(() {
          _isSearching = false;
          _results = [];
          _activeFilterKey = null; // âœ… reset filter ط¹ظ†ط¯ ظ…ط³ط­ ط§ظ„ط¨ط­ط«
        });
        return;
      }

      final results = GlobalSearchService.search(
        trimmed,
        categories: widget.categories,
      );

      setState(() {
        _isSearching = true;
        _results = results;
        // âœ… reset filter ط¥ط°ط§ ط§ظ„ظ†طھط§ط¦ط¬ ظ‚ظ„ظٹظ„ط©
        if (_activeFilterKey != null && _activeFilterKey != 'all') {
          final counts = _filterCounts;
          if ((counts[_activeFilterKey] ?? 0) == 0) {
            _activeFilterKey = null;
          }
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final safePadding = MediaQuery.of(context).padding;

    return Scaffold(
      backgroundColor: RadioColors.background(context),
      body: Column(
        children: [
          SizedBox(height: safePadding.top),
          _buildSearchBar(isDark),
          Expanded(
            child: _isSearching
                ? _buildSearchContent(isDark)
                : _buildSuggestions(isDark),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchContent(bool isDark) {
    final filtered = _filteredResults;
    final counts = _filterCounts; // âœ… ط­ط³ط§ط¨ ظ…ط±ط© ظˆط§ط­ط¯ط©

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Text(
                context.tr.radioResultsCount(_results.length),
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
              const Spacer(),
              if (_activeFilterKey != null && _activeFilterKey != 'all')
                Text(
                  context.tr.radioAfterFilterCount(filtered.length),
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    color: widget.primary.withValues(alpha: 0.8),
                  ),
                ),
            ],
          ),
        ),

        _buildFilterBar(isDark, counts), // âœ… طھظ…ط±ظٹط± counts ط¬ط§ظ‡ط²ط©
        const SizedBox(height: 10),

        Expanded(
          child: _results.isEmpty
              ? _buildNoResults(isDark)
              : filtered.isEmpty
              ? _buildNoFilterResults(isDark)
              : _buildFilteredResultsList(filtered, isDark),
        ),
      ],
    );
  }

  Widget _buildNoFilterResults(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('🧩', style: TextStyle(fontSize: 42)),
          const SizedBox(height: 12),
          Text(
            context.tr.radioNoResultsForFilter,
            style: GoogleFonts.cairo(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.tr.radioTryAnotherFilter,
            style: GoogleFonts.cairo(
              fontSize: 12,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilteredResultsList(
      List<SearchResult> filtered,
      bool isDark,
      ) {
    return RepaintBoundary(
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        physics: const BouncingScrollPhysics(),
        itemCount: filtered.length,
        addAutomaticKeepAlives: false,
        itemBuilder: (_, i) => _buildResultTile(filtered[i], isDark),
      ),
    );
  }

  Widget _buildSearchBar(bool isDark) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      height: 50,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.primary.withValues(alpha: isDark ? 0.2 : 0.15),
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.pop(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 18,
                color: isDark ? Colors.white70 : Colors.black54,
              ),
            ),
          ),

          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              onChanged: _onSearchChanged,
              // âœ… طھط­ط³ظٹظ† ط§ظ„ظ€ keyboard
              textInputAction: TextInputAction.search,
              keyboardType: TextInputType.text,
              style: GoogleFonts.cairo(
                fontSize: 14,
                color: isDark ? Colors.white : Colors.black87,
              ),
              decoration: InputDecoration(
                hintText: context.tr.radioSearchAllHint,
                hintStyle: GoogleFonts.cairo(
                  fontSize: 13,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),

          // âœ… Summary ط£طµط؛ط± ظ…ط¹ AnimatedSwitcher
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: (_isSearching && _results.isNotEmpty)
                ? Padding(
              key: const ValueKey('summary'),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Text(
                _getResultsSummary(),
                style: GoogleFonts.cairo(
                  fontSize: 10,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
            )
                : const SizedBox.shrink(key: ValueKey('empty')),
          ),

          // âœ… AnimatedSwitcher ظ„ط²ط± ط§ظ„ظ…ط³ط­
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            child: _controller.text.isNotEmpty
                ? GestureDetector(
              key: const ValueKey('clear'),
              onTap: () {
                _controller.clear();
                _onSearchChanged('');
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
            )
                : const SizedBox.shrink(key: ValueKey('no-clear')),
          ),
        ],
      ),
    );
  }

  String _getResultsSummary() {
    final counts = _filterCounts;
    final parts = <String>[];

    if ((counts['reciter'] ?? 0) > 0) {
      parts.add(context.tr.radioReciterCountLabel(counts['reciter']!));
    }
    if ((counts['surah'] ?? 0) > 0) {
      parts.add(context.tr.radioSurahCountLabel(counts['surah']!));
    }
    if ((counts['subItem'] ?? 0) > 0) {
      parts.add(context.tr.radioRecitationCountLabel(counts['subItem']!));
    }
    if ((counts['radioStation'] ?? 0) > 0) {
      parts.add(context.tr.radioStationCountLabel(counts['radioStation']!));
    }

    return parts.join(' • ');
  }

  // âœ… ط¥طµظ„ط§ط­ _buildFilterBar - ظٹظ‚ط¨ظ„ counts ط¬ط§ظ‡ط²ط©
  Widget _buildFilterBar(bool isDark, Map<String, int> filterCounts) {
    final filters = <Map<String, String>>[
      {'label': context.tr.radioFilterAll, 'key': 'all', 'emoji': '🌐'},
      {'label': context.tr.radioFilterReciters, 'key': 'reciter', 'emoji': '📖'},
      {'label': context.tr.radioFilterSurahs, 'key': 'surah', 'emoji': '📘'},
      {'label': context.tr.radioFilterCategories, 'key': 'category', 'emoji': '📂'},
      {'label': context.tr.radioFilterRecitations, 'key': 'subItem', 'emoji': '🎵'},
      {'label': context.tr.radioFilterGroups, 'key': 'subSection', 'emoji': '📁'},
      {'label': context.tr.radioFilterStations, 'key': 'radioStation', 'emoji': '📻'},
    ];

    // âœ… ط¥طµظ„ط§ط­ ط§ظ„ط¨ظ‚: ظپظ„طھط± ط¨ظ†ط§ط،ظ‹ ط¹ظ„ظ‰ key ظˆظ„ظٹط³ type
    final visibleFilters = filters.where((f) {
      final key = f['key']!;
      if (key == 'all') return true;
      return (filterCounts[key] ?? 0) > 0;
    }).toList();

    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: visibleFilters.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final item = visibleFilters[i];
          final key = item['key']!;
          final isActive = _activeFilterKey == key ||
              (_activeFilterKey == null && key == 'all');
          final count = filterCounts[key] ?? 0;

          return GestureDetector(
            onTap: () => setState(() {
              _activeFilterKey = key == 'all' ? null : key;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isActive
                    ? widget.primary.withValues(alpha: 0.18)
                    : (isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.black.withValues(alpha: 0.04)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isActive
                      ? widget.primary.withValues(alpha: 0.35)
                      : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06)),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item['emoji']!,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    item['label']!,
                    style: GoogleFonts.cairo(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isActive
                          ? widget.primary
                          : (isDark ? Colors.white60 : Colors.black54),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: isActive
                            ? widget.primary.withValues(alpha: 0.2)
                            : (isDark
                            ? Colors.white.withValues(alpha: 0.1)
                            : Colors.black.withValues(alpha: 0.06)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$count',
                        style: GoogleFonts.cairo(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: isActive
                              ? widget.primary
                              : (isDark ? Colors.white38 : Colors.black38),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _highlightText(String text, String query, bool isDark) {
    if (query.isEmpty) {
      return Text(
        text,
        style: GoogleFonts.cairo(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white : Colors.black87,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final startIndex = lowerText.indexOf(lowerQuery);

    if (startIndex == -1) {
      return Text(
        text,
        style: GoogleFonts.cairo(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white : Colors.black87,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final before = text.substring(0, startIndex);
    final match = text.substring(startIndex, startIndex + query.length);
    final after = text.substring(startIndex + query.length);

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: GoogleFonts.cairo(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white : Colors.black87,
        ),
        children: [
          TextSpan(text: before),
          TextSpan(
            text: match,
            style: TextStyle(
              color: widget.primary,
              backgroundColor: widget.primary.withValues(alpha: 0.15),
            ),
          ),
          TextSpan(text: after),
        ],
      ),
    );
  }

  Widget _buildSuggestions(bool isDark) {
    final suggestions = GlobalSearchService.getSuggestions();
    final recent = GlobalSearchService.recentSearches;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      physics: const BouncingScrollPhysics(),
      children: [
        _buildQuickStats(isDark),
        const SizedBox(height: 16),

        if (recent.isNotEmpty) ...[
          Row(
            children: [
              Icon(
                Icons.history_rounded,
                size: 16,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
              const SizedBox(width: 6),
              Text(
                context.tr.radioRecentSearches,
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () async {
                  await GlobalSearchService.clearRecentSearches();
                  if (mounted) setState(() {});
                },
                child: Text(
                  context.tr.radioClear,
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    color: Colors.red.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: recent
                .map((r) => _buildChip(r, Icons.history_rounded, isDark))
                .toList(),
          ),
          const SizedBox(height: 20),
        ],

        // âœ… Selector ط¨ط¯ظ„ Consumer ظ„ظ„ظ…ط´ط؛ظ„ ط§ظ„ط­ط§ظ„ظٹ
        Selector<AudioCoordinator, bool>(
          selector: (_, c) => c.hasActivePlayer,
          builder: (_, hasPlayer, __) {
            if (!hasPlayer) return const SizedBox.shrink();

            return Consumer<AudioCoordinator>(
              builder: (_, coordinator, __) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.headphones_rounded,
                          size: 16, color: widget.primary),
                      const SizedBox(width: 6),
                      Text(
                        context.tr.radioPlayingNow,
                        style: GoogleFonts.cairo(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: widget.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: widget.primary
                          .withValues(alpha: isDark ? 0.1 : 0.06),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: widget.primary.withValues(alpha: 0.15),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          coordinator.currentEmoji,
                          style: const TextStyle(fontSize: 22),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                coordinator.currentName,
                                style: GoogleFonts.cairo(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                              ),
                              Text(
                                coordinator.currentSubtitle,
                                style: GoogleFonts.cairo(
                                  fontSize: 10,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            );
          },
        ),

        Row(
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 16, color: _gold),
            const SizedBox(width: 6),
            Text(
              context.tr.radioSuggestions,
              style: GoogleFonts.cairo(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _gold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: suggestions
              .map((s) => _buildChip(s, Icons.search_rounded, isDark))
              .toList(),
        ),

        if (widget.categories.isNotEmpty) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              const Icon(
                Icons.trending_up_rounded,
                size: 16,
                color: Colors.orange,
              ),
              const SizedBox(width: 6),
              Text(
                context.tr.radioAvailableCategories,
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.orange,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...widget.categories.map(
                (cat) => _CategoryTile(
              cat: cat,
              isDark: isDark,
              onTap: () {
                _controller.text = cat.title;
                _onSearchChanged(cat.title);
              },
            ),
          ),
        ],

        // âœ… ط­ط³ط§ط¨ ط§ظ„ط¹ظ†ط§طµط± ط§ظ„ظ…ط­ظ…ظ„ط© ط®ط§ط±ط¬ Consumer
        _DownloadedItemsSection(
          isDark: isDark,
          reciters: _reciters,
          onTap: (title) {
            _controller.text = title;
            _onSearchChanged(title);
          },
        ),
      ],
    );
  }

  Widget _buildQuickStats(bool isDark) {
    return Row(
      children: [
        _statCard('$_recitersCount', context.tr.radioSearchStatReciter, Icons.person_rounded,
            Colors.purple, isDark),
        const SizedBox(width: 8),
        _statCard('114', context.tr.radioSearchStatSurah, Icons.menu_book_rounded, Colors.blue, isDark),
        const SizedBox(width: 8),
        _statCard('${widget.categories.length}', context.tr.radioSearchStatCategory, Icons.folder_rounded,
            Colors.orange, isDark),
        const SizedBox(width: 8),
        _statCard('$_stationsCount', context.tr.radioSearchStatStation, Icons.radio_rounded, Colors.red,
            isDark),
      ],
    );
  }

  Widget _statCard(
      String value,
      String label,
      IconData icon,
      Color color,
      bool isDark,
      ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.08 : 0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(height: 4),
            Text(
              value,
              style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 9,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChip(String text, IconData icon, bool isDark) {
    return GestureDetector(
      onTap: () {
        _controller.text = text;
        _onSearchChanged(text);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
            const SizedBox(width: 5),
            Text(
              text,
              style: GoogleFonts.cairo(
                fontSize: 12,
                color: isDark ? Colors.white70 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultTile(SearchResult result, bool isDark) {
    return GestureDetector(
      onTap: () => _onResultTap(result),
      onLongPress: () => _showResultOptions(result),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: _getTypeColors(result.type),
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: Text(
                  result.emoji,
                  style: const TextStyle(fontSize: 18),
                ),
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // âœ… ط§ط³طھط®ط¯ط§ظ… _highlightText
                  _highlightText(
                    _localizedResultTitle(context, result),
                    _lastQuery,
                    isDark,
                  ),
                  Text(
                    _localizedResultSubtitle(context, result),
                    style: GoogleFonts.cairo(
                      fontSize: 10,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),

            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: _getTypeColor(result.type).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _localizedTypeLabel(context, result.type),
                style: GoogleFonts.cairo(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: _getTypeColor(result.type),
                ),
              ),
            ),

            // âœ… Selector ط¨ط¯ظ„ Consumer ظ„طھظ‚ظ„ظٹظ„ ط¥ط¹ط§ط¯ط© ط§ظ„ط¨ظ†ط§ط،
            _DownloadBadge(result: result),

            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  void _showResultOptions(SearchResult result) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _ResultOptionsSheet(
        result: result,
        isDark: isDark,
        primary: widget.primary,
        onOpen: () {
          Navigator.pop(context);
          _onResultTap(result);
        },
      ),
    );
  }

  String _localizedTypeLabel(BuildContext context, SearchResultType type) {
    switch (type) {
      case SearchResultType.reciter:
        return context.tr.radioTypeReciter;
      case SearchResultType.surah:
        return context.tr.radioTypeSurah;
      case SearchResultType.category:
        return context.tr.radioTypeCategory;
      case SearchResultType.subItem:
        return context.tr.radioTypeRecitation;
      case SearchResultType.subSection:
        return context.tr.radioTypeGroup;
      case SearchResultType.radioStation:
        return context.tr.radioTypeRadio;
    }
  }

  String _localizedResultTitle(BuildContext context, SearchResult result) {
    if (result.type == SearchResultType.surah && result.surah != null) {
      return result.surah!.localizedName(context);
    }
    if ((result.type == SearchResultType.reciter ||
            result.type == SearchResultType.radioStation) &&
        result.station != null) {
      return result.station!.localizedName(context);
    }
    return result.title;
  }

  String _localizedResultSubtitle(BuildContext context, SearchResult result) {
    if (result.type == SearchResultType.surah && result.surah != null) {
      final s = result.surah!;
      return context.tr.radioSurahMeta(
        s.versesCount,
        s.isMakki ? context.tr.radioMakki : context.tr.radioMadani,
        s.juzNumber,
      );
    }
    if (result.type == SearchResultType.radioStation &&
        result.station != null) {
      return result.station!.localizedCategory(context);
    }
    return result.subtitle;
  }

  Color _getTypeColor(SearchResultType type) {
    switch (type) {
      case SearchResultType.reciter:
        return Colors.purple;
      case SearchResultType.surah:
        return Colors.blue;
      case SearchResultType.category:
        return Colors.orange;
      case SearchResultType.subItem:
        return Colors.green;
      case SearchResultType.subSection:
        return Colors.teal;
      case SearchResultType.radioStation:
        return Colors.red;
    }
  }

  List<Color> _getTypeColors(SearchResultType type) {
    final base = _getTypeColor(type);
    return [base.withValues(alpha: 0.3), base.withValues(alpha: 0.1)];
  }

  Widget _buildNoResults(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('🔍', style: TextStyle(fontSize: 48)),
          const SizedBox(height: 14),
          Text(
            context.tr.radioNoResultsForQuery(_controller.text),
            style: GoogleFonts.cairo(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.tr.radioTryDifferentKeyword,
            style: GoogleFonts.cairo(
              fontSize: 12,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
          ),
        ],
      ),
    );
  }

  void _onResultTap(SearchResult result) {
    GlobalSearchService.addRecentSearch(_controller.text);

    switch (result.type) {
      case SearchResultType.reciter:
        if (result.station != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecitationSurahsScreen(
                station: result.station!,
                primary: widget.primary,
              ),
            ),
          );
        }
        break;

      case SearchResultType.surah:
        _showReciterPicker(result);
        break;

      case SearchResultType.category:
        if (result.category != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecCategoryDetailScreen(
                category: result.category!,
                primary: widget.primary,
              ),
            ),
          );
        }
        break;

      case SearchResultType.subSection:
        if (result.recitationItem != null &&
            result.recitationItem!.hasSubItems) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecSubItemsScreen(
                parentItem: result.recitationItem!,
                primary: widget.primary,
              ),
            ),
          );
        }
        break;

      case SearchResultType.subItem:
        if (result.subItem != null && result.parentItem != null) {
          final sub = result.subItem!;
          if (sub.isVideoOnly || (sub.isYouTube && sub.hasVideo)) {
            VideoLauncher.openSingle(
              context: context,
              item: sub,
              primary: widget.primary,
            );
            break;
          }
          final coordinator = context.read<AudioCoordinator>();
          final itemDownload = context.read<ItemDownloadService>();
          final recItem = RecitationItem(
            title: sub.title,
            subtitle: sub.subtitle,
            emoji: sub.emoji,
            audioUrl: sub.audioUrl,
            imageUrl: sub.imageUrl,
            videoUrl: sub.videoUrl,
            videoSource: sub.videoSource,
            mediaType: sub.mediaType,
          );
          final itemId = ItemDownloadService.itemIdFromRecitationItem(recItem);
          final localPath = itemDownload.getLocalPath(itemId);
          final isLocal = localPath != null && File(localPath).existsSync();
          final playUrl = isLocal ? localPath : sub.audioUrl;

          final station = IslamicRadioStation(
            id: sub.audioUrl.hashCode.abs(),
            name: sub.title,
            nameEn: sub.title,
            url: playUrl,
            category: result.parentItem!.title,
            categoryEn: 'Recitations',
            description: sub.subtitle,
            descriptionEn: sub.subtitle,
            iconEmoji: sub.emoji,
            imageUrl: sub.imageUrl,
          );

          final useSharedEngine =
              RecItemPlayerScreen.usesSharedVideoAudioEngine(
                audioUrl: playUrl,
                videoUrl: sub.videoUrl,
                videoSource: sub.videoSource,
                isLocal: isLocal,
              );
          if (useSharedEngine) {
            unawaited(coordinator.stopAll());
          } else if (isLocal) {
            unawaited(coordinator.playLocalItem(station: station));
          } else {
            unawaited(coordinator.playOnlineRadio(station));
          }

          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecItemPlayerScreen(
                item: recItem,
                primary: widget.primary,
                station: station,
                isLocal: isLocal,
                videoUrl: sub.videoUrl,
                videoSource: sub.videoSource,
              ),
            ),
          );
        } else if (result.recitationItem?.station != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecitationSurahsScreen(
                station: result.recitationItem!.station!,
                primary: widget.primary,
              ),
            ),
          );
        }
        break;

      case SearchResultType.radioStation:
        if (result.station != null) {
          context.read<AudioCoordinator>().playOnlineRadio(result.station!);
          Navigator.pop(context);
        }
        break;
    }
  }

  void _showReciterPicker(SearchResult result) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ReciterPickerSheet(
        result: result,
        reciters: _reciters, // âœ… ط§ط³طھط®ط¯ط§ظ… ط§ظ„ظ€ cache
        isDark: isDark,
        primary: widget.primary,
        onReciterSelected: (reciter) {
          Navigator.pop(context);
          _showPlayOptions(result: result, reciter: reciter);
        },
      ),
    );
  }

  void _showPlayOptions({
    required SearchResult result,
    required IslamicRadioStation reciter,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surahNumber = result.surahNumber ?? 1;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _PlayOptionsSheet(
        result: result,
        reciter: reciter,
        surahNumber: surahNumber,
        isDark: isDark,
        primary: widget.primary,
        onPlayOnline: () async {
          Navigator.pop(sheetContext);
          final coordinator = context.read<AudioCoordinator>();
          final localPath = await RadioDownloadService().getSurahPath(
            reciter.id,
            surahNumber,
          );
          if (!mounted) return;
          final hasLocal = localPath != null && File(localPath).existsSync();
          if (hasLocal) {
            unawaited(
              coordinator.playOfflineSurah(
                station: reciter,
                surahNumber: surahNumber,
              ),
            );
          } else {
            unawaited(
              coordinator.playOnlineSurah(
                station: reciter,
                surahNumber: surahNumber,
              ),
            );
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SurahPlayerScreen(
                station: reciter,
                surahNumber: surahNumber,
                primary: widget.primary,
                isOnline: !hasLocal,
              ),
            ),
          );
        },
        onOpenReciter: () {
          Navigator.pop(sheetContext);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecitationSurahsScreen(
                station: reciter,
                primary: widget.primary,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _optionTile({
    required IconData icon,
    required String label,
    required String subtitle,
    required Color color,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.08 : 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.cairo(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.cairo(
                      fontSize: 10,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: isDark ? Colors.white24 : Colors.black26,
            ),
          ],
        ),
      ),
    );
  }
}

// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
// âœ… Widgets ظ…ط³طھظ‚ظ„ط© ظ„طھظ‚ظ„ظٹظ„ ط¥ط¹ط§ط¯ط© ط§ظ„ط¨ظ†ط§ط،
// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

/// ط´ط§ط±ط© ط§ظ„طھط­ظ…ظٹظ„ ظپظٹ ظ†طھظٹط¬ط© ط§ظ„ط¨ط­ط«
class _DownloadBadge extends StatelessWidget {
  final SearchResult result;

  const _DownloadBadge({required this.result});

  String? _getAudioUrl() {
    if (result.type == SearchResultType.surah &&
        result.station != null &&
        result.surahNumber != null) {
      return result.station!.surahStreamUrl(result.surahNumber!);
    } else if (result.subItem != null) {
      return result.subItem!.audioUrl;
    } else if (result.recitationItem?.audioUrl != null) {
      return result.recitationItem!.audioUrl;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final audioUrl = _getAudioUrl();
    if (audioUrl == null || audioUrl.isEmpty) return const SizedBox.shrink();

    final tempItem = RecitationItem(
      title: result.title,
      subtitle: result.subtitle,
      emoji: result.emoji,
      audioUrl: audioUrl,
    );
    final itemId = ItemDownloadService.itemIdFromRecitationItem(tempItem);

    return Selector<ItemDownloadService, bool>(
      selector: (_, s) => s.isDownloaded(itemId),
      builder: (_, isDownloaded, __) {
        if (!isDownloaded) return const SizedBox.shrink();
        return const Padding(
          padding: EdgeInsetsDirectional.only(end: 6),
          child: Icon(
            Icons.download_done_rounded,
            size: 13,
            color: Colors.green,
          ),
        );
      },
    );
  }
}

/// ظ‚ط³ظ… ط§ظ„ط¹ظ†ط§طµط± ط§ظ„ظ…ط­ظ…ظ„ط© ظپظٹ ط§ظ„ظ€ Suggestions
class _DownloadedItemsSection extends StatelessWidget {
  final bool isDark;
  final List<IslamicRadioStation> reciters;
  final void Function(String title) onTap;

  const _DownloadedItemsSection({
    required this.isDark,
    required this.reciters,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<ItemDownloadService, List<Map<String, String>>>(
      selector: (_, service) {
        final items = <Map<String, String>>[];
        for (final station in reciters) {
          for (final surah in QuranData.surahs) {
            final url = station.surahStreamUrl(surah.number);
            if (url == null) continue;
            final tempItem = RecitationItem(
              title: surah.name,
              subtitle: station.name,
              emoji: station.iconEmoji,
              audioUrl: url,
            );
            final itemId =
            ItemDownloadService.itemIdFromRecitationItem(tempItem);
            if (service.isDownloaded(itemId)) {
              items.add({
                'displayTitle': surah.localizedName(context),
                'queryTitle': surah.name,
                'subtitle': station.localizedName(context),
                'emoji': station.iconEmoji,
              });
              if (items.length >= 10) break; // âœ… ط­ط¯ ط£ظ‚طµظ‰
            }
          }
          if (items.length >= 10) break;
        }
        return items;
      },
      shouldRebuild: (prev, next) => prev.length != next.length,
      builder: (_, downloadedItems, __) {
        if (downloadedItems.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(
                  Icons.download_done_rounded,
                  size: 16,
                  color: Colors.green,
                ),
                const SizedBox(width: 6),
                Text(
                  context.tr.radioDownloadedOnDeviceCount(downloadedItems.length),
                  style: GoogleFonts.cairo(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: downloadedItems.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final item = downloadedItems[i];
                  return GestureDetector(
                    onTap: () => onTap(item['queryTitle']!),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.green
                            .withValues(alpha: isDark ? 0.08 : 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.green.withValues(alpha: 0.15),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item['emoji']!,
                            style: const TextStyle(fontSize: 14),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            item['displayTitle']!,
                            style: GoogleFonts.cairo(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Tile ظ„ط¹ط±ط¶ ط§ظ„ظ‚ط³ظ… ظپظٹ ط§ظ„ظ€ Suggestions
class _CategoryTile extends StatelessWidget {
  final RecitationCategory cat;
  final bool isDark;
  final VoidCallback onTap;

  const _CategoryTile({
    required this.cat,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.04)
              : Colors.black.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        child: Row(
          children: [
            Text(cat.emoji, style: const TextStyle(fontSize: 18)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cat.title,
                    style: GoogleFonts.cairo(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  Text(
                    context.tr.radioItemCountMeta(
                      cat.items.length,
                      cat.description,
                    ),
                    style: GoogleFonts.cairo(
                      fontSize: 10,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: isDark ? Colors.white24 : Colors.black26,
            ),
          ],
        ),
      ),
    );
  }
}

/// Sheet ط®ظٹط§ط±ط§طھ ط§ظ„ظ†طھظٹط¬ط©
class _ResultOptionsSheet extends StatelessWidget {
  final SearchResult result;
  final bool isDark;
  final Color primary;
  final VoidCallback onOpen;

  const _ResultOptionsSheet({
    required this.result,
    required this.isDark,
    required this.primary,
    required this.onOpen,
  });

  String _localizedType(BuildContext context) {
    switch (result.type) {
      case SearchResultType.reciter:
        return context.tr.radioTypeReciter;
      case SearchResultType.surah:
        return context.tr.radioTypeSurah;
      case SearchResultType.category:
        return context.tr.radioTypeCategory;
      case SearchResultType.subItem:
        return context.tr.radioTypeRecitation;
      case SearchResultType.subSection:
        return context.tr.radioTypeGroup;
      case SearchResultType.radioStation:
        return context.tr.radioTypeRadio;
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayTitle = result.type == SearchResultType.surah && result.surah != null
        ? result.surah!.localizedName(context)
        : (result.station != null ? result.station!.localizedName(context) : result.title);
    final displaySubtitle = result.type == SearchResultType.surah && result.surah != null
        ? context.tr.radioVersesCount(result.surah!.versesCount)
        : result.subtitle;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111827) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            displayTitle,
            style: GoogleFonts.cairo(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          Text(
            displaySubtitle,
            style: GoogleFonts.cairo(
              fontSize: 12,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
          const SizedBox(height: 16),
          _OptionTileWidget(
            icon: Icons.open_in_new_rounded,
            label: context.tr.radioOpen,
            subtitle: context.tr.radioGoToType(_localizedType(context)),
            color: primary,
            isDark: isDark,
            onTap: onOpen,
          ),
          const SizedBox(height: 8),
          _OptionTileWidget(
            icon: Icons.copy_rounded,
            label: context.tr.radioCopyName,
            subtitle: displayTitle,
            color: Colors.blue,
            isDark: isDark,
            onTap: () {
              Navigator.pop(context);
              Clipboard.setData(ClipboardData(text: displayTitle));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    context.tr.radioCopiedQuoted(displayTitle),
                    style: GoogleFonts.cairo(),
                  ),
                  backgroundColor: primary,
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Sheet ط§ط®طھظٹط§ط± ط§ظ„ظ‚ط§ط±ط¦
class _ReciterPickerSheet extends StatelessWidget {
  final SearchResult result;
  final List<IslamicRadioStation> reciters;
  final bool isDark;
  final Color primary;
  final void Function(IslamicRadioStation) onReciterSelected;

  const _ReciterPickerSheet({
    required this.result,
    required this.reciters,
    required this.isDark,
    required this.primary,
    required this.onReciterSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.65,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111827) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            result.surah?.localizedName(context) ?? result.title,
            style: GoogleFonts.cairo(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            result.surah != null
                ? context.tr.radioSurahMeta(
                    result.surah!.versesCount,
                    result.surah!.isMakki
                        ? context.tr.radioMakki
                        : context.tr.radioMadani,
                    result.surah!.juzNumber,
                  )
                : result.subtitle,
            style: GoogleFonts.cairo(
              fontSize: 12,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.tr.radioChooseReciter,
            style: GoogleFonts.cairo(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: primary,
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.builder(
              physics: const BouncingScrollPhysics(),
              itemCount: reciters.length,
              itemBuilder: (context, i) {
                final reciter = reciters[i];
                return GestureDetector(
                  onTap: () => onReciterSelected(reciter),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : Colors.black.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.05),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                primary.withValues(alpha: 0.2),
                                primary.withValues(alpha: 0.08),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(
                              reciter.iconEmoji,
                              style: const TextStyle(fontSize: 20),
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
                                reciter.localizedName(context),
                                style: GoogleFonts.cairo(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                reciter.localizedDescription(context),
                                style: GoogleFonts.cairo(
                                  fontSize: 10,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 14,
                          color: isDark ? Colors.white24 : Colors.black26,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Sheet ط®ظٹط§ط±ط§طھ ط§ظ„طھط´ط؛ظٹظ„
class _PlayOptionsSheet extends StatelessWidget {
  final SearchResult result;
  final IslamicRadioStation reciter;
  final int surahNumber;
  final bool isDark;
  final Color primary;
  final VoidCallback onPlayOnline;
  final VoidCallback onOpenReciter;

  const _PlayOptionsSheet({
    required this.result,
    required this.reciter,
    required this.surahNumber,
    required this.isDark,
    required this.primary,
    required this.onPlayOnline,
    required this.onOpenReciter,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111827) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),

          Row(
            children: [
              Text(result.emoji, style: const TextStyle(fontSize: 28)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      result.surah?.localizedName(context) ?? result.title,
                      style: GoogleFonts.cairo(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      context.tr.radioByReciterVoice(reciter.localizedName(context)),
                      style: GoogleFonts.cairo(
                        fontSize: 12,
                        color: primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          _OptionTileWidget(
            icon: Icons.play_circle_rounded,
            label: context.tr.radioLiveListen,
            subtitle: context.tr.radioRequiresInternet,
            color: primary,
            isDark: isDark,
            onTap: onPlayOnline,
          ),
          const SizedBox(height: 10),

          _OptionTileWidget(
            icon: Icons.library_music_rounded,
            label: context.tr.radioOpenReciterPage(reciter.localizedName(context)),
            subtitle: context.tr.radioViewAllSurahs,
            color: Colors.teal,
            isDark: isDark,
            onTap: onOpenReciter,
          ),
          const SizedBox(height: 10),

          // âœ… Download section
          _DownloadSection(
            reciter: reciter,
            surahNumber: surahNumber,
            surahName: result.surah?.name ?? '',
            surahDisplayName: result.surah?.localizedName(context) ?? '',
            isDark: isDark,
            primary: primary,
          ),

          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// ظ‚ط³ظ… ط§ظ„طھط­ظ…ظٹظ„
class _DownloadSection extends StatelessWidget {
  final IslamicRadioStation reciter;
  final int surahNumber;
  final String surahName;
  final String surahDisplayName;
  final bool isDark;
  final Color primary;

  const _DownloadSection({
    required this.reciter,
    required this.surahNumber,
    required this.surahName,
    required this.surahDisplayName,
    required this.isDark,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    final surahUrl = reciter.surahStreamUrl(surahNumber);
    if (surahUrl == null || surahUrl.isEmpty) return const SizedBox.shrink();

    final tempItem = RecitationItem(
      title: surahName,
      subtitle: reciter.name,
      emoji: reciter.iconEmoji,
      audioUrl: surahUrl,
      imageUrl: reciter.imageUrl,
    );
    final itemId = ItemDownloadService.itemIdFromRecitationItem(tempItem);

    return Selector<ItemDownloadService,
        ({bool isDownloaded, bool isDownloading, double progress})>(
      selector: (_, service) => (
      isDownloaded: service.isDownloaded(itemId),
      isDownloading:
      service.getStatus(itemId) == ItemDownloadStatus.downloading,
      progress: service.getProgress(itemId),
      ),
      builder: (_, state, __) {
        if (state.isDownloaded) {
          return _DownloadedState(
            isDark: isDark,
            onDelete: () =>
                context.read<ItemDownloadService>().deleteDownload(itemId),
          );
        }

        if (state.isDownloading) {
          return _DownloadingState(
            isDark: isDark,
            surahName: surahDisplayName,
            reciterName: reciter.localizedName(context),
            progress: state.progress,
            onCancel: () =>
                context.read<ItemDownloadService>().cancelDownload(itemId),
          );
        }

        return _OptionTileWidget(
          icon: Icons.download_rounded,
          label: context.tr.radioDownloadSurah,
          subtitle: context.tr.radioForOfflineListening,
          color: Colors.green,
          isDark: isDark,
          onTap: () {
            final stationDir = reciter.name
                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
                .replaceAll(RegExp(r'\s+'), '_');
            final surahFile = surahName
                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
                .replaceAll(RegExp(r'\s+'), '_');

            context.read<ItemDownloadService>().downloadItem(
              tempItem,
              customDir: stationDir,
              customFileName: surahFile,
            );
          },
        );
      },
    );
  }
}

class _DownloadedState extends StatelessWidget {
  final bool isDark;
  final VoidCallback onDelete;

  const _DownloadedState({required this.isDark, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: isDark ? 0.08 : 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.green.withValues(alpha: 0.15)),
      ),
      child: Row(
        children: [
          const Icon(Icons.download_done_rounded,
              color: Colors.green, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr.radioDownloadCompleteCheck,
                  style: GoogleFonts.cairo(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.green,
                  ),
                ),
                Text(
                  context.tr.radioSurahSavedOnDevice,
                  style: GoogleFonts.cairo(
                    fontSize: 10,
                    color: Colors.green.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: onDelete,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                context.tr.radioDelete,
                style: GoogleFonts.cairo(
                  fontSize: 10,
                  color: Colors.red,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DownloadingState extends StatelessWidget {
  final bool isDark;
  final String surahName;
  final String reciterName;
  final double progress;
  final VoidCallback onCancel;

  const _DownloadingState({
    required this.isDark,
    required this.surahName,
    required this.reciterName,
    required this.progress,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: isDark ? 0.08 : 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.15)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.downloading_rounded,
                  color: Colors.orange, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.tr.radioDownloadingEllipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.orange,
                      ),
                    ),
                    Text(
                      context.tr.radioRecordingByTitle(surahName, reciterName),
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        color: Colors.orange.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '${(progress * 100).toInt()}%',
                style: GoogleFonts.cairo(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.orange,
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onCancel,
                child: const Icon(Icons.close_rounded,
                    color: Colors.orange, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress > 0 ? progress : null,
              backgroundColor: Colors.orange.withValues(alpha: 0.15),
              valueColor: const AlwaysStoppedAnimation(Colors.orange),
              minHeight: 5,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tile ط®ظٹط§ط± ط¥ط¬ط±ط§ط،
class _OptionTileWidget extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  const _OptionTileWidget({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.08 : 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.cairo(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.cairo(
                      fontSize: 10,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: isDark ? Colors.white24 : Colors.black26,
            ),
          ],
        ),
      ),
    );
  }
}
