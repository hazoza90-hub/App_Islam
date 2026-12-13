// lib/screens/radio/video/audio_video_swiper.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/video/services/playback_position_service.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/video_page_widget.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../data/recitation_categories_data.dart';
import '../services/audio_coordinator.dart';

class AudioVideoSwiper extends StatefulWidget {
  final RecitationSubItem item;
  final Color primary;
  final Widget audioPlayerWidget;
  final Duration Function() getCurrentPosition;
  final Future<void> Function() onPauseAudio;
  final Future<void> Function() onResumeAudio;
  final Future<void> Function(Duration) onSeekAudio;

  const AudioVideoSwiper({
    super.key,
    required this.item,
    required this.primary,
    required this.audioPlayerWidget,
    required this.getCurrentPosition,
    required this.onPauseAudio,
    required this.onResumeAudio,
    required this.onSeekAudio,
  });

  static bool canSwipe(RecitationSubItem item) {
    return item.hasVideo &&
        item.videoUrl != null &&
        item.videoUrl!.isNotEmpty &&
        !item.isYouTube;
  }

  @override
  State<AudioVideoSwiper> createState() => _AudioVideoSwiperState();
}

class _AudioVideoSwiperState extends State<AudioVideoSwiper>
    with WidgetsBindingObserver {
  late final PageController _pageController;
  final _cacheManager = VideoCacheManager();
  final _posService = PlaybackPositionService();
  int _currentPage = 0;

  bool _videoReady = false;
  bool _videoError = false;
  bool _videoLoading = false;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController();
    _startPositionSaver();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final url = widget.item.videoUrl;
    if (state == AppLifecycleState.paused) {
      if (url != null && url.isNotEmpty) {
        try {
          _cacheManager.getController(url)?.pause();
        } catch (_) {}
      }
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      if (_currentPage == 1 &&
          url != null &&
          url.isNotEmpty &&
          (_cacheManager.getController(url)?.value.isPlaying ?? false)) {
        unawaited(WakelockPlus.enable());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveCurrentPosition();
    unawaited(WakelockPlus.disable());

    // ✅ أوقف الفيديو عند الخروج واقتل الاتصال الشبكي فوراً
    final url = widget.item.videoUrl;
    if (url != null && url.isNotEmpty) {
      if (VideoCacheManager.isNetworkUrl(url)) {
        _cacheManager.disposeUrl(url);
      } else {
        final controller = _cacheManager.getController(url);
        try {
          controller?.pause();
        } catch (_) {}
      }
    }

    _pageController.dispose();
    super.dispose();
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط­ظپط¸ ط§ظ„ظ…ظˆط¶ط¹
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  void _startPositionSaver() {
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
          (_) { if (mounted) _saveCurrentPosition(); },
    );
  }

  void _saveCurrentPosition() {
    final key = widget.item.audioUrl;
    Duration pos;

    if (_currentPage == 1) {
      final c = _cacheManager.getController(widget.item.videoUrl!);
      pos = c?.value.position ?? Duration.zero;
    } else {
      pos = widget.getCurrentPosition();
    }

    if (pos.inSeconds > 0) {
      _posService.savePosition(key, pos);
    }
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // Preload
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Future<void> _preloadVideo() async {
    final url = widget.item.videoUrl;
    if (url == null || url.isEmpty) return;

    // ✅ لا تعيد التحميل إذا جاهز
    if (_cacheManager.isInitialized(url)) {
      if (!mounted || _currentPage != 1) {
        if (VideoCacheManager.isNetworkUrl(url)) {
          _cacheManager.disposeUrl(url);
        }
        return;
      }
      setState(() {
        _videoReady = true;
        _videoLoading = false;
      });
      return;
    }

    setState(() => _videoLoading = true);

    try {
      await _cacheManager.ensureController(url);
      if (!mounted || _currentPage != 1) {
        if (VideoCacheManager.isNetworkUrl(url)) {
          _cacheManager.disposeUrl(url);
        }
        if (mounted) {
          setState(() {
            _videoReady = false;
            _videoLoading = false;
          });
        }
        return;
      }

      setState(() {
        _videoReady = true;
        _videoLoading = false;
        _videoError = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _videoError = _currentPage == 1;
          _videoLoading = false;
        });
      }
    }
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط§ظ„طھط¨ط¯ظٹظ„
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  void _onPageChanged(int page) async {
    final wasAudio = _currentPage == 0;
    setState(() => _currentPage = page);

    if (page == 1 && wasAudio) {
      await _switchToVideo();
    } else if (page == 0 && !wasAudio) {
      await _switchToAudio();
    }
  }

  Future<void> _switchToVideo() async {
    // ✅ أوقف الصوت أولاً وانتظر اكتمال stopAll فعلاً قبل تشغيل الفيديو
    await widget.onPauseAudio();
    await AudioCoordinator().stopAll();
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    if (!mounted || _currentPage != 1) return;
    unawaited(WakelockPlus.enable());
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted || _currentPage != 1) return;

    final url = widget.item.videoUrl;
    if (url == null) return;

    if (!_cacheManager.isInitialized(url)) {
      await _preloadVideo();
      if (!mounted || _currentPage != 1) {
        if (VideoCacheManager.isNetworkUrl(url)) {
          _cacheManager.disposeUrl(url);
        }
        return;
      }
    }

    final c = _cacheManager.getController(url);
    if (c != null && _cacheManager.isInitialized(url)) {
      final currentPos = widget.getCurrentPosition();
      await c.seekTo(currentPos);
      if (!mounted || _currentPage != 1) {
        if (VideoCacheManager.isNetworkUrl(url)) {
          _cacheManager.disposeUrl(url);
        }
        return;
      }
      await c.play();
    }
  }

  Future<void> _switchToAudio() async {
    unawaited(WakelockPlus.disable());
    final url = widget.item.videoUrl;
    Duration currentPos = Duration.zero;
    if (url != null && url.isNotEmpty) {
      final c = _cacheManager.getController(url);
      if (c != null) {
        // ✅ احفظ الوقت وأوقف الفيديو أولاً
        currentPos = c.value.position;
        if (currentPos.inSeconds > 0) {
          _cacheManager.savePosition(url, currentPos);
          _posService.savePosition(widget.item.audioUrl, currentPos);
        }
        try {
          await c.pause();
        } catch (_) {}
      }
      // لروابط الشبكة: تخلص من المتحكم فوراً لقطع البث نهائياً عند العودة للصوت (0 KB/s)
      if (VideoCacheManager.isNetworkUrl(url)) {
        _cacheManager.disposeUrl(url);
        if (mounted) {
          setState(() {
            _videoReady = false;
            _videoLoading = false;
            _videoError = false;
          });
        }
      }
    }

    // ✅ استأنف الصوت ثم انتقل لنفس الموضع
    await widget.onResumeAudio();
    if (currentPos.inSeconds > 0) {
      await widget.onSeekAudio(currentPos);
    }
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // Build
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        // ✅ مؤشر التبديل السريع بين الصوت فقط والصوت والصورة
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: widget.primary.withValues(alpha: 0.2),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TabBtn(
                  label: context.tr.radioAudioOnlyTab,
                  isActive: _currentPage == 0,
                  primary: widget.primary,
                  isDark: isDark,
                  onTap: () => _pageController.animateToPage(
                    0,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeInOut,
                  ),
                ),
                const SizedBox(width: 4),
                _TabBtn(
                  label: _videoLoading
                      ? context.tr.radioVideoPreparingPill
                      : context.tr.radioAudioVideoTab,
                  isActive: _currentPage == 1,
                  primary: widget.primary,
                  isDark: isDark,
                  showDot: _videoReady && _currentPage != 1,
                  onTap: () => _pageController.animateToPage(
                    1,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeInOut,
                  ),
                ),
              ],
            ),
          ),
        ),

        // âœ… ط§ظ„ظ…ط­طھظˆظ‰
        Expanded(
          child: PageView(
            controller: _pageController,
            onPageChanged: _onPageChanged,
            children: [
              // âœ… طµظپط­ط© ط§ظ„طµظˆطھ
              widget.audioPlayerWidget,

              // âœ… طµظپط­ط© ط§ظ„ظپظٹط¯ظٹظˆ - ظ†ظپط³ VideoPageWidget ظ…ظ† ط§ظ„ظپظٹط¯
              _buildVideoPage(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVideoPage() {
    if (_videoError) {
      return Container(
        color: Colors.black,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 40),
              const SizedBox(height: 8),
              Text(context.tr.radioVideoLoadFailed,
                  style: GoogleFonts.cairo(color: Colors.white54)),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () {
                  setState(() => _videoError = false);
                  _preloadVideo();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 8),
                  decoration: BoxDecoration(
                    color: widget.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(context.tr.radioRetry,
                      style: GoogleFonts.cairo(
                          color: Colors.white,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final url = widget.item.videoUrl;
    if (url == null || url.isEmpty) {
      return Container(
        color: Colors.black,
        child: Center(
          child: Text(context.tr.radioNoVideoAvailable,
              style: GoogleFonts.cairo(color: Colors.white54)),
        ),
      );
    }

    // âœ… ظ†ظپط³ VideoPageWidget ط§ظ„ظ…ط³طھط®ط¯ظ… ظپظٹ ط§ظ„ظپظٹط¯
    return VideoPageWidget(
      item: widget.item,
      primary: widget.primary,
      controller: _cacheManager.getController(url),
      isInitialized: _cacheManager.isInitialized(url),
      isActive: _currentPage == 1,
      showSwipeHint: true,
      showBottomInfo: true,
    );
  }
}

// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
class _TabBtn extends StatelessWidget {
  final String label;
  final bool isActive;
  final Color primary;
  final bool isDark;
  final bool showDot;
  final VoidCallback onTap;

  const _TabBtn({
    required this.label,
    required this.isActive,
    required this.primary,
    required this.isDark,
    required this.onTap,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: isActive
              ? primary.withValues(alpha: 0.15)
              : (isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isActive
                ? primary.withValues(alpha: 0.3)
                : (isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive
                    ? primary
                    : (isDark ? Colors.white54 : Colors.black45),
              ),
            ),
            if (showDot) ...[
              const SizedBox(width: 4),
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: Colors.green,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}