// lib/screens/radio/radio_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/downloads_hub_screen.dart';
import 'package:islamic_app/screens/radio/recitations_screen.dart';
import 'package:islamic_app/screens/radio/search_screen.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/services/offline_radio_service.dart';
import 'package:islamic_app/screens/radio/services/online_surah_service.dart';
import 'package:islamic_app/screens/radio/services/radio_download_service.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/video_feed_tab.dart';
import 'package:islamic_app/screens/radio/widgets/global_radio_mini_bar.dart';
import 'package:islamic_app/screens/radio/widgets/modern_bottom_player.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/recent_listening_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/back_button_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/category_section_widge.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/favorites_section_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/hero_header_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/radio_tab_bar_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/night_sky_background.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_animations.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_colors.dart';
import 'package:provider/provider.dart';
import 'data/radio_data.dart';
import 'data/recitation_categories_data.dart';
import 'helpers/radio_animation_manager.dart';

class RadioScreen extends StatefulWidget {
  final Color primaryColor;
  const RadioScreen({super.key, required this.primaryColor});

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {

  late final AnimationController _equalizerController;
  late final AnimationController _bgController;
  late final AnimationController _headerController;

  late final Animation<double> _headerFadeAnim;

  late final Widget _radioTabPage;
  Widget? _recitationsTabPage;
  Widget? _videosTabPage;
  final Set<int> _visitedTabs = <int>{0};

  final ScrollController _scrollController = ScrollController();
  late final TabController _tabController;

  late final List<RecitationCategory> _categories;
  late final List<String> _stationCategories;

  bool _isAppActive = true;
  bool _isRouteCurrent = true;
  AudioCoordinator? _coordinatorRef;

  static const _darkStyle = SystemUiOverlayStyle(
    statusBarBrightness: Brightness.dark,
    statusBarIconBrightness: Brightness.light,
  );
  static const _lightStyle = SystemUiOverlayStyle(
    statusBarBrightness: Brightness.light,
    statusBarIconBrightness: Brightness.dark,
  );

  Color get _primary => widget.primaryColor;

  AnimationController get equalizerController => _equalizerController;
  AnimationController get bgController => _bgController;
  Animation<double> get headerFadeAnim => _headerFadeAnim;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RadioOverlayController.enterRadioScreen();

    _categories = RecitationCategoriesData.build();
    _stationCategories = RadioStationsData.categories;

    _equalizerController = RadioAnimationManager.createEqualizer(this);
    _bgController = RadioAnimationManager.createBackground(this);
    _headerController = RadioAnimationManager.createHeaderFade(this);

    _headerFadeAnim = CurvedAnimation(
      parent: _headerController,
      curve: Curves.easeOut,
    );

    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabChanged);

    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final viewMq = MediaQueryData.fromView(view);
    _radioTabPage = _RadioTab(
      primary: _primary,
      isTablet: viewMq.size.width > 600,
      safePadding: viewMq.padding,
      equalizerController: _equalizerController,
      stationCategories: _stationCategories,
      onStationPlayed: () {},
    );

    _coordinatorRef = AudioCoordinator();
    _coordinatorRef?.addListener(_syncRepeatingAnimations);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _syncRepeatingAnimations();
  }

  void _onTabChanged() {
    final idx = _tabController.index;
    if (_visitedTabs.add(idx)) {
      if (idx == 1) {
        _recitationsTabPage ??= RecitationsScreen(
          primary: _primary,
          embedded: true,
        );
      } else if (idx == 2) {
        _videosTabPage ??= VideoFeedTab(primary: _primary);
      }
      if (mounted) setState(() {});
    }
    _syncRepeatingAnimations();
  }

  void _syncRepeatingAnimations() {
    final visible = mounted && _isAppActive && _isRouteCurrent;
    final isPlaying = _coordinatorRef?.isCurrentlyPlaying ?? false;

    if (visible) {
      if (!_bgController.isAnimating) _bgController.repeat();
    } else {
      if (_bgController.isAnimating) _bgController.stop();
    }

    if (visible && isPlaying) {
      if (!_equalizerController.isAnimating) _equalizerController.repeat();
    } else {
      if (_equalizerController.isAnimating) _equalizerController.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppActive = state == AppLifecycleState.resumed;
    _syncRepeatingAnimations();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _coordinatorRef?.removeListener(_syncRepeatingAnimations);
    _tabController.removeListener(_onTabChanged);
    RadioOverlayController.exitRadioScreen();
    VideoCacheManager().disposeAll();
    _equalizerController.dispose();
    _bgController.dispose();
    _headerController.dispose();
    _scrollController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final size = mediaQuery.size;
    final safePadding = mediaQuery.padding;
    final isTablet = size.width > 600;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? _darkStyle : _lightStyle,
      child: Scaffold(
      backgroundColor: RadioColors.background(context),
      body: Stack(
          children: [
            // ══ الخلفية ══
            Positioned.fill(
              child: RepaintBoundary(
                child: NightSkyBackground(
                  controller: _bgController,
                  primary: _primary,
                ),
              ),
            ),

            // ══ المحتوى ══
            Column(
              children: [
                SizedBox(height: safePadding.top + 10),

                // ══ شريط الرجوع والتحميلات ══
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      RadioBackButton(primary: _primary),
                      _DownloadsHubButton(
                        primary: _primary,
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder:
                                  (_) => DownloadsHubScreen(primary: _primary),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // ══ الهيدر ══
                RadioFadeSlideTransition(
                  animation: _headerFadeAnim,
                  child: HeroHeaderWidget(
                    primary: _primary,
                    isTablet: isTablet,
                  ),
                ),

                // ══ التبويبات ══
                RadioTabBarWidget(
                  tabController: _tabController,
                  primary: _primary,
                  isTablet: isTablet,
                ),

                // ══ البحث ══
                _buildSearchBar(),

                // ══ المحتوى ══
                Expanded(
                  child: AnimatedBuilder(
                    animation: _tabController,
                    builder: (_, __) {
                      return IndexedStack(
                        index: _tabController.index,
                        children: [
                          _radioTabPage,
                          _recitationsTabPage ?? const SizedBox.shrink(),
                          _videosTabPage ?? const SizedBox.shrink(),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),

            // ══ المشغل السفلي ══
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
                      primary: _primary,
                      isTablet: isTablet,
                      safePadding: safePadding,
                      equalizerController: _equalizerController,
                    ),
                  );
                },
              ),
            ),
          ],
      ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return GestureDetector(
      onTap: () {
        // اقرأ القائمة الحية عند الضغط، لا snapshot شاشة الراديو القديم.
        final categories = RecitationCategoriesData.current.isNotEmpty
            ? RecitationCategoriesData.current
            : _categories;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => RecSearchScreen(
              primary: _primary,
              categories: categories,
            ),
          ),
        );
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        height: 44,
        decoration: BoxDecoration(
          color: RadioColors.searchBackground(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: RadioColors.searchBorder(context, _primary),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(width: 14),
            Icon(
              Icons.search_rounded,
              size: 18,
              color: _primary.withValues(alpha: 0.5),
            ),
            const SizedBox(width: 8),
            Text(
              context.tr.radioSearchHintHome,
              style: GoogleFonts.cairo(
                fontSize: 12,
                color: RadioColors.searchHint(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabContent extends StatefulWidget {
  final TabController tabController;
  final Color primary;
  final bool isTablet;
  final EdgeInsets safePadding;
  final AnimationController equalizerController;
  final List<String> stationCategories;
  final VoidCallback onStationPlayed;

  const _TabContent({
    required this.tabController,
    required this.primary,
    required this.isTablet,
    required this.safePadding,
    required this.equalizerController,
    required this.stationCategories,
    required this.onStationPlayed,
  });

  @override
  State<_TabContent> createState() => _TabContentState();
}

class _TabContentState extends State<_TabContent> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.tabController.index;
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // âœ… IndexedStack ظٹط¨ظ‚ظٹ ظƒظ„ط§ ط§ظ„طھط¨ظˆظٹط¨ظٹظ† ظپظٹ ط§ظ„ط°ط§ظƒط±ط©
    // âœ… ظ„ط§ ظٹط¹ظٹط¯ ط¨ظ†ط§ط، ط£ظٹ ظ…ظ†ظ‡ظ…ط§ ط¹ظ†ط¯ ط§ظ„طھط¨ط¯ظٹظ„
    return IndexedStack(
      index: _currentIndex,
      children: [
        _RadioTab(
          primary: widget.primary,
          isTablet: widget.isTablet,
          safePadding: widget.safePadding,
          equalizerController: widget.equalizerController,
          stationCategories: widget.stationCategories,
          onStationPlayed: widget.onStationPlayed,
        ),
        RecitationsScreen(
          primary: widget.primary,
          embedded: true,
        ),
        VideoFeedTab(
          primary: widget.primary,
        ),
      ],
    );
  }
}

class _RadioTab extends StatelessWidget {
  final Color primary;
  final bool isTablet;
  final EdgeInsets safePadding;
  final AnimationController equalizerController;
  final List<String> stationCategories;
  final VoidCallback onStationPlayed;

  const _RadioTab({
    required this.primary,
    required this.isTablet,
    required this.safePadding,
    required this.equalizerController,
    required this.stationCategories,
    required this.onStationPlayed,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(bottom: 110 + safePadding.bottom),
      children: [
        RecentListeningWidget(
          primary: primary,
          isTablet: isTablet,
          equalizerController: equalizerController,
          onStationPlayed: onStationPlayed,
        ),

        ...stationCategories.map((cat) {
          final stations = RadioStationsData.byCategory(cat);
          if (stations.isEmpty) return const SizedBox.shrink();
          return CategorySectionWidge(
            category: cat,
            stations: stations,
            primary: primary,
            isTablet: isTablet,
            equalizerController: equalizerController,
            onStationPlayed: onStationPlayed,
          );
        }),

        FavoritesSectionWidget(
          primary: primary,
          isTablet: isTablet,
          equalizerController: equalizerController,
          onStationPlayed: onStationPlayed,
        ),
      ],
    );
  }
}

class _DownloadsHubButton extends StatelessWidget {
  final Color primary;
  final VoidCallback onTap;

  const _DownloadsHubButton({required this.primary, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Consumer3<
      RadioDownloadService,
      ItemDownloadService,
      VideoDownloadService
    >(
      builder: (context, radioDl, itemDl, videoDl, _) {
        final otherCount =
            itemDl.downloadedItems
                .where((i) => !itemDl.isSurahMirroredUrl(i.audioUrl))
                .length;
        final totalCount =
            radioDl.totalDownloadedSurahsCount +
            otherCount +
            videoDl.downloadedVideos.length;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color:
                    isDark
                        ? primary.withValues(alpha: 0.16)
                        : primary.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: primary.withValues(alpha: 0.32)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.download_done_rounded, size: 17, color: primary),
                  const SizedBox(width: 6),
                  Text(
                    context.tr.radioDownloadsHubTitle,
                    style: GoogleFonts.cairo(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: RadioColors.textPrimary(context),
                    ),
                  ),
                  if (totalCount > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: primary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$totalCount',
                        style: GoogleFonts.poppins(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
