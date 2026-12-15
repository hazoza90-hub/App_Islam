// lib/screens/radio/video/video_feed_screen.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/video/services/playback_position_service.dart';
import 'package:islamic_app/screens/radio/video/services/video_cache_manager.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/video/services/video_watch_history_service.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';
import 'package:islamic_app/screens/radio/video/widgets/video_page_widget.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/recitation_categories_data.dart';
import '../services/audio_coordinator.dart';
import '../widgets/global_radio_mini_bar.dart';

class VideoFeedScreen extends StatefulWidget {
  final List<RecitationSubItem> videos;
  final int initialIndex;
  final Color primary;
  final String categoryTitle;

  const VideoFeedScreen({
    super.key,
    required this.videos,
    this.initialIndex = 0,
    required this.primary,
    required this.categoryTitle,
  });

  @override
  State<VideoFeedScreen> createState() => _VideoFeedScreenState();
}

class _VideoFeedScreenState extends State<VideoFeedScreen>
    with WidgetsBindingObserver {
  late final PageController _pageController;
  final _cacheManager = VideoCacheManager();
  int _currentIndex = 0;
  late VideoDownloadService _videoDownloadService;
  int _pageChangeSeq = 0;

  late final List<RecitationSubItem> _directVideos;
  final Set<int> _failedIndexes = {};
  final Map<int, String> _failedReasons = {};

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    WidgetsBinding.instance.addObserver(this);
    unawaited(WakelockPlus.enable());

    // فلتر صارم لضمان عدم مرور أي رابط يوتيوب إلى VideoPlayerController
    _directVideos =
        widget.videos
            .where((v) => v.hasVideo && !v.isYouTube)
            .toList(growable: false);

    // ✅ هيّئه أولاً
    _videoDownloadService = context.read<VideoDownloadService>();

    _currentIndex =
        _directVideos.isEmpty
            ? 0
            : widget.initialIndex.clamp(0, _directVideos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);

    unawaited(_initPageSequentially(_currentIndex));
    _recordWatch(_currentIndex);
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    WidgetsBinding.instance.removeObserver(this);
    _pauseAllVideosBeforeExit();
    _cacheManager.disposeAll();
    unawaited(WakelockPlus.disable());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pauseAllVideosBeforeExit();
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(WakelockPlus.enable());
    }
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // preload ط­ظˆظ„ ط§ظ„ط¹ظ†طµط± ط§ظ„ط­ط§ظ„ظٹ
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Future<void> _initPageSequentially(int index) async {
    if (_directVideos.isEmpty || index < 0 || index >= _directVideos.length) {
      return;
    }

    await AudioCoordinator().stopAll();
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    if (!mounted) return;

    final seq = _pageChangeSeq;
    _failedIndexes.remove(index);
    _failedReasons.remove(index);
    if (mounted) setState(() {});

    final item = _directVideos[index];
    final videoUrl = item.videoUrl ?? '';
    if (videoUrl.isEmpty) {
      _failedIndexes.add(index);
      _failedReasons[index] = 'Empty video URL';
      if (mounted) setState(() {});
      return;
    }

    final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
    final localPath = _videoDownloadService.getLocalPath(videoId);
    final isLocal = localPath != null && File(localPath).existsSync();
    final playKey = isLocal ? localPath : videoUrl;

    try {
      final savedPos =
          _cacheManager.getSavedPosition(playKey) ??
          await PlaybackPositionService().getPositionAsync(playKey);

      if (!mounted || seq != _pageChangeSeq || _currentIndex != index) return;

      final controller =
          isLocal
              ? await _cacheManager.ensureLocalController(
                localPath,
                restorePosition: savedPos,
              )
              : await _cacheManager.ensureController(videoUrl);

      if (!isLocal && savedPos.inSeconds > 0) {
        await controller.seekTo(savedPos);
      }

      if (!mounted || seq != _pageChangeSeq || _currentIndex != index) return;

      if (!controller.value.isPlaying) {
        await controller.play();
      }
      if (mounted) setState(() {});

      // تهيئة الفيديو التالي فقط إذا كان محمّلاً محلياً (ممنوع تحميل فيديوهات شبكة في الخلفية)
      final nextIndex = index + 1;
      if (nextIndex < _directVideos.length &&
          mounted &&
          seq == _pageChangeSeq &&
          _currentIndex == index) {
        final nextVideoUrl = _directVideos[nextIndex].videoUrl ?? '';
        if (nextVideoUrl.isNotEmpty) {
          final nextId = VideoDownloadService.videoIdFromUrl(nextVideoUrl);
          final nextLocalPath = _videoDownloadService.getLocalPath(nextId);
          final nextIsLocal =
              nextLocalPath != null && File(nextLocalPath).existsSync();
          if (nextIsLocal && !_cacheManager.isInitialized(nextLocalPath)) {
            try {
              await _cacheManager.ensureLocalController(nextLocalPath);
            } catch (e) {
              debugPrint('⚠️ Next local video preload error: $e');
            }
          }
        }
      }
    } catch (e) {
      debugPrint('⚠️ VideoFeed init error [$index]: $e');
      if (mounted && seq == _pageChangeSeq && _currentIndex == index) {
        _failedIndexes.add(index);
        _failedReasons[index] =
            _cacheManager.getController(playKey)?.value.errorDescription ??
            e.toString();
        setState(() {});
      }
    }
  }

  Future<void> _pauseAllVideosBeforeExit() async {
    for (final video in _directVideos) {
      await _saveAndPauseControllersForItem(video);
    }
  }

  String? _getPlayUrl(RecitationSubItem item) {
    final videoUrl = item.videoUrl ?? '';
    if (videoUrl.isEmpty) return null;

    final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
    final localPath = _videoDownloadService.getLocalPath(videoId);

    if (localPath != null && File(localPath).existsSync()) {
      return localPath;
    }

    return videoUrl;
  }

  Future<void> _saveAndPauseControllersForItem(RecitationSubItem item) async {
    final videoUrl = item.videoUrl ?? '';
    if (videoUrl.isEmpty) return;

    final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
    final localPath = _videoDownloadService.getLocalPath(videoId);

    final keys = <String>{
      videoUrl,
      if (localPath != null && localPath.isNotEmpty) localPath,
    };

    for (final key in keys) {
      final controller = _cacheManager.getController(key);
      if (controller != null) {
        final pos = controller.value.position;

        if (pos.inSeconds > 0) {
          _cacheManager.savePosition(key, pos);
          PlaybackPositionService().savePosition(key, pos);
        }

        try {
          await controller.pause();
        } catch (_) {}
      }
    }
  }

  void _onPageChanged(int index) async {
    final seq = ++_pageChangeSeq;
    if (_directVideos.isEmpty) return;
    final oldItem = _directVideos[_currentIndex];

    try {
      await _saveAndPauseControllersForItem(oldItem);
      if (seq != _pageChangeSeq || !mounted) return;

      // تخلص من أي فيديو شبكي سابق فوراً حتى ينخفض استهلاك الشبكة للصفر عند الانتقال
      final oldUrl = oldItem.videoUrl ?? '';
      final newUrl = _directVideos[index].videoUrl ?? '';
      if (oldUrl.isNotEmpty &&
          oldUrl != newUrl &&
          VideoCacheManager.isNetworkUrl(oldUrl)) {
        _cacheManager.disposeUrl(oldUrl);
      }

      _currentIndex = index;
      _recordWatch(index);
      if (mounted) setState(() {});

      await _initPageSequentially(index);
    } catch (e) {
      debugPrint('⚠️ _onPageChanged error: $e');
      if (mounted) setState(() {});
    }
  }

  void _recordWatch(int index) {
    if (index < 0 || index >= _directVideos.length) return;
    final item = _directVideos[index];

    VideoWatchHistoryService().addWatch(
      videoUrl: item.videoUrl ?? '',
      title: item.title,
      category: widget.categoryTitle,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        _pauseAllVideosBeforeExit();
      },
      child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              // âœ… ط§ظ„ظپظٹط¯ ط§ظ„ط¹ظ…ظˆط¯ظٹ
              PageView.builder(
                controller: _pageController,
                scrollDirection: Axis.vertical,
                itemCount: _directVideos.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, index) {
                  final videoItem = _directVideos[index];
                  final url = _getPlayUrl(videoItem);

                  if (_failedIndexes.contains(index)) {
                    final rawVideoUrl = videoItem.videoUrl ?? '';
                    final vidId = VideoDownloadService.videoIdFromUrl(
                      rawVideoUrl,
                    );
                    final errDetail =
                        (_failedReasons[index] ??
                                (url != null
                                    ? _cacheManager
                                        .getController(url)
                                        ?.value
                                        .errorDescription
                                    : null))
                            ?.trim() ??
                        '';
                    return Container(
                      color: Colors.black,
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: Colors.redAccent,
                              size: 46,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              context.tr.radioVideoLoadFailed,
                              textAlign: TextAlign.center,
                              style: GoogleFonts.cairo(
                                color: Colors.white70,
                                fontSize: 14,
                              ),
                            ),
                            if (errDetail.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                errDetail,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.poppins(
                                  color: Colors.white54,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              alignment: WrapAlignment.center,
                              children: [
                                ElevatedButton.icon(
                                  onPressed: () => _initPageSequentially(index),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    context.tr.radioRetry,
                                    style: GoogleFonts.cairo(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: widget.primary,
                                    foregroundColor: Colors.white,
                                  ),
                                ),
                                if (rawVideoUrl.startsWith('http'))
                                  Consumer<VideoDownloadService>(
                                    builder: (_, dl, __) {
                                      final st = dl.getStatus(vidId);
                                      final pr = dl.getProgress(vidId);
                                      if (st ==
                                          VideoDownloadStatus.downloading) {
                                        return OutlinedButton.icon(
                                          onPressed:
                                              () => dl.cancelDownload(vidId),
                                          icon: SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              value: pr > 0 ? pr : null,
                                              strokeWidth: 2,
                                              color: Colors.orange,
                                            ),
                                          ),
                                          label: Text(
                                            '${(pr * 100).toInt()}%',
                                            style: GoogleFonts.cairo(
                                              color: Colors.orange,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            side: const BorderSide(
                                              color: Colors.orange,
                                            ),
                                          ),
                                        );
                                      }
                                      if (st ==
                                          VideoDownloadStatus.downloaded) {
                                        return ElevatedButton.icon(
                                          onPressed:
                                              () =>
                                                  _initPageSequentially(index),
                                          icon: const Icon(
                                            Icons.play_arrow_rounded,
                                            size: 18,
                                          ),
                                          label: Text(
                                            context.tr.radioDownloadedTag,
                                            style: GoogleFonts.cairo(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.green,
                                            foregroundColor: Colors.white,
                                          ),
                                        );
                                      }
                                      return OutlinedButton.icon(
                                        onPressed:
                                            () => dl.downloadVideo(
                                              videoUrl: rawVideoUrl,
                                              title: videoItem.title,
                                            ),
                                        icon: const Icon(
                                          Icons.download_rounded,
                                          size: 18,
                                        ),
                                        label: Text(
                                          context.tr.radioDownloadForSmoothPlayback,
                                          style: GoogleFonts.cairo(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                            color: Colors.white30,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return VideoPageWidget(
                    key: ValueKey(videoItem.videoUrl),
                    item: videoItem,
                    primary: widget.primary,
                    controller:
                        url != null ? _cacheManager.getController(url) : null,
                    isInitialized:
                        url != null && _cacheManager.isInitialized(url),
                    isActive: index == _currentIndex,
                    showSwipeHint: false,
                    showBottomInfo: true,
                  );
                },
              ),

              // âœ… ط§ظ„ظ‡ظٹط¯ط± ط§ظ„ط¹ظ„ظˆظٹ ظ„ظ„ظپظٹط¯
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.of(context).padding.top + 8,
                    16,
                    12,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () async {
                          await _pauseAllVideosBeforeExit();
                          if (context.mounted) Navigator.pop(context);
                        },
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          widget.categoryTitle,
                          style: GoogleFonts.cairo(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_directVideos.isEmpty ? 0 : _currentIndex + 1}/${_directVideos.length}',
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
    );
  }
}
