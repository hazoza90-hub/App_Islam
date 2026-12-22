// lib/screens/radio/widgets_recitations_screen/rec_item_player_screen.dart

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/playlist_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/radio_station.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/rec_item_download_button.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/theme/rec_colors.dart';
import 'package:provider/provider.dart';

import '../../channels/services/channels_prefetch_service.dart';
import '../data/radio_data.dart';
import '../models/download_progress_info.dart';
import '../video/audio_video_swiper.dart';
import '../video/services/direct_video_player_session.dart';
import '../video/services/playback_position_service.dart';
import '../video/services/smart_video_controller.dart';
import '../video/services/video_cache_manager.dart';
import '../video/services/video_download_service.dart';
import '../video/services/video_size_service.dart';
import '../video/services/youtube_player_session.dart';
import '../widgets/cached_image_widget.dart';
import '../widgets/global_radio_mini_bar.dart';
import '../widgets/unified_download_progress_card.dart';
import 'models/playlist_model.dart';
import 'services/duration_cache_service.dart';

class RecItemPlayerScreen extends StatefulWidget {
  final RecitationItem item;
  final Color primary;
  final IslamicRadioStation station;
  final bool isLocal;
  final String? videoUrl;
  final VideoSource? videoSource;
  final bool fromPlaylist;
  final SmartVideoController? initialVideoController;
  final bool initialVideoTab;

  const RecItemPlayerScreen({
    super.key,
    required this.item,
    required this.primary,
    required this.station,
    this.isLocal = false,
    this.videoUrl,
    this.videoSource,
    this.fromPlaylist = false,
    this.initialVideoController,
    this.initialVideoTab = false,
  });

  /// Returns true when both audioUrl and videoUrl resolve to the exact same
  /// non-YouTube network media URL (e.g. an .mp4 recitation), so a single
  /// Media3 ExoPlayer can power both tabs with TRACK_TYPE_VIDEO toggled instead
  /// of double-downloading the MP4 moov header via just_audio + NativeExoVideo.
  static bool usesSharedVideoAudioEngine({
    required String? audioUrl,
    required String? videoUrl,
    required VideoSource? videoSource,
    required bool isLocal,
  }) {
    if (isLocal) return false;
    if (videoSource == VideoSource.youtube) return false;
    if (audioUrl == null || videoUrl == null) return false;
    final a = audioUrl.trim();
    final v = videoUrl.trim();
    if (a.isEmpty || v.isEmpty) return false;
    if (!VideoCacheManager.isNetworkUrl(v)) return false;
    if (a == v) return true;
    final ua = Uri.tryParse(a);
    final uv = Uri.tryParse(v);
    return ua != null && uv != null && ua.toString() == uv.toString();
  }

  @override
  State<RecItemPlayerScreen> createState() => _RecItemPlayerScreenState();
}

class _RecItemPlayerScreenState extends State<RecItemPlayerScreen>
    with TickerProviderStateMixin {
  late AnimationController _bgController;
  late AnimationController _equalizerController;
  late AnimationController _albumArtController;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _bufferedSub;

  static const Color _gold = RecColors.gold;

  RadioIntillegence? _radioRef;
  VoidCallback? _radioPlayerSwapListener;
  AudioPlayer? _activePlayer;
  final ValueNotifier<Duration> _positionNotifier =
  ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _durationNotifier =
  ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _bufferedNotifier =
  ValueNotifier(Duration.zero);

  bool _isLive = false;
  bool _isOnVideoTab = false;
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0.0;
  final GlobalKey<AudioVideoSwiperState> _swiperKey =
      GlobalKey<AudioVideoSwiperState>();

  bool _usesSharedEngine = false;
  SmartVideoController? _sharedController;
  VoidCallback? _sharedControllerListener;
  String? _sharedVideoKey;
  bool _sharedLoading = false;
  bool _sharedError = false;
  bool _sharedTransferredToMiniPlayer = false;
  int _sharedInitSeq = 0;
  final ValueNotifier<_RecPlayerUiState> _sharedUiNotifier = ValueNotifier(
    const _RecPlayerUiState(isPlaying: false, isBuffering: true, error: null),
  );

  double _currentSpeed = 1.0;

  bool get _isLiveStation =>
      !widget.isLocal &&
      !_usesSharedEngine &&
      (RadioStationsData.byId(widget.station.id) != null ||
          widget.station.id == RadioIntillegence.quranRadioStationId);

  @override
  void initState() {
    super.initState();
    RadioOverlayController.enterRadioScreen();
    _isOnVideoTab = widget.initialVideoTab;
    final effectiveVideoUrl = widget.videoUrl ?? widget.item.videoUrl;
    final effectiveVideoSource = widget.videoSource ?? widget.item.videoSource;
    _usesSharedEngine = RecItemPlayerScreen.usesSharedVideoAudioEngine(
      audioUrl: widget.item.audioUrl ?? widget.station.url,
      videoUrl: effectiveVideoUrl,
      videoSource: effectiveVideoSource,
      isLocal: widget.isLocal,
    );
    _isLive = _isLiveStation;

    _bgController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    );
    _equalizerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _albumArtController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );

    if (!_isOnVideoTab) {
      _resumeAnimations();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_usesSharedEngine) {
        unawaited(_initSharedController());
      } else {
        _attachPlayerBindings();
      }
    });
  }

  void _pauseAnimations() {
    _bgController.stop();
    _equalizerController.stop();
    _albumArtController.stop();
  }

  void _resumeAnimations() {
    if (!_bgController.isAnimating) _bgController.repeat();
    if (!_equalizerController.isAnimating) _equalizerController.repeat();
    if (!_albumArtController.isAnimating) _albumArtController.repeat();
  }

  void _onActivePageChanged(int page) {
    final onVideo = page == 1;
    if (_isOnVideoTab == onVideo) return;
    _isOnVideoTab = onVideo;
    if (onVideo) {
      _pauseAnimations();
    } else {
      _resumeAnimations();
    }
    if (mounted) setState(() {});
  }

  String _resolveSharedMediaSource(String videoUrl) {
    final isHttp = VideoCacheManager.isNetworkUrl(videoUrl);
    if (!isHttp) return videoUrl;
    final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
    final downloadedPath = VideoDownloadService().getLocalPath(videoId);
    if (downloadedPath != null &&
        downloadedPath.isNotEmpty &&
        File(downloadedPath).existsSync()) {
      return downloadedPath;
    }
    return videoUrl;
  }

  void _detachSharedControllerListener() {
    final listener = _sharedControllerListener;
    if (listener != null) {
      _sharedController?.removeListener(listener);
      _sharedControllerListener = null;
    }
  }

  void _bindSharedController(SmartVideoController controller) {
    _detachSharedControllerListener();
    _sharedController = controller;

    void sync() {
      if (!mounted || controller.isDisposed) return;
      final v = controller.value;
      _positionNotifier.value = v.position;
      if (v.duration > Duration.zero) {
        _durationNotifier.value = v.duration;
      }
      _bufferedNotifier.value = v.bufferedEnd;
      final nextUi = _RecPlayerUiState(
        isPlaying: v.isPlaying,
        isBuffering: v.isBuffering || (!v.isInitialized && !v.hasError),
        error: v.hasError ? (v.errorDescription ?? 'Playback error') : null,
      );
      if (_sharedUiNotifier.value != nextUi) {
        _sharedUiNotifier.value = nextUi;
      }
      if (v.hasError && !_sharedError) {
        setState(() {
          _sharedError = true;
          _sharedLoading = false;
        });
      }
    }

    _sharedControllerListener = sync;
    controller.addListener(sync);
    sync();
  }

  Future<void> _initSharedController() async {
    final seq = ++_sharedInitSeq;
    final rawUrl = widget.videoUrl ?? widget.item.videoUrl;
    if (rawUrl == null || rawUrl.isEmpty) return;

    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    DirectVideoPlayerSession().closeIfActive(
      clearPairedAudio: false,
      resumeProbes: false,
    );

    final resolvedPath = _resolveSharedMediaSource(rawUrl);
    _sharedVideoKey = resolvedPath;

    final existing =
        (_sharedController != null && !_sharedController!.isDisposed)
            ? _sharedController
            : (widget.initialVideoController != null &&
                    !widget.initialVideoController!.isDisposed
                ? widget.initialVideoController
                : null);

    if (existing != null && existing.value.isInitialized) {
      VideoCacheManager().adoptController(resolvedPath, existing);
      _bindSharedController(existing);
      await existing.setVideoEnabled(_isOnVideoTab);
      if (mounted && seq == _sharedInitSeq) {
        setState(() {
          _sharedLoading = false;
          _sharedError = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _sharedLoading = true;
        _sharedError = false;
      });
    }
    _sharedUiNotifier.value = const _RecPlayerUiState(
      isPlaying: false,
      isBuffering: true,
      error: null,
    );

    final saveKey = widget.item.audioUrl ?? widget.station.url;
    final savedPos =
        VideoCacheManager().getSavedPosition(saveKey) ??
        await PlaybackPositionService().getPositionAsync(saveKey);
    if (!mounted || seq != _sharedInitSeq) return;

    try {
      final isLocalFile = !VideoCacheManager.isNetworkUrl(resolvedPath);
      final controller =
          isLocalFile
              ? await VideoCacheManager().ensureLocalController(
                resolvedPath,
                restorePosition: savedPos.inSeconds > 3 ? savedPos : null,
                videoEnabled: _isOnVideoTab,
              )
              : await VideoCacheManager().ensureController(
                resolvedPath,
                initialPosition: savedPos.inSeconds > 3 ? savedPos : null,
                videoEnabled: _isOnVideoTab,
              );

      if (!mounted || seq != _sharedInitSeq) {
        if (!controller.isDisposed) {
          unawaited(controller.dispose());
        }
        return;
      }

      _bindSharedController(controller);
      setState(() {
        _sharedLoading = false;
        _sharedError = false;
      });
      await controller.play();
    } catch (_) {
      if (!mounted || seq != _sharedInitSeq) return;
      _sharedUiNotifier.value = const _RecPlayerUiState(
        isPlaying: false,
        isBuffering: false,
        error: 'تعذر تحميل الفيديو',
      );
      setState(() {
        _sharedLoading = false;
        _sharedError = true;
      });
    }
  }

  Future<void> _seekActiveMedia(Duration target) async {
    if (_usesSharedEngine) {
      final c = _sharedController;
      if (c != null && !c.isDisposed) {
        await c.seekTo(target);
      }
      return;
    }
    await _activePlayer?.seek(target);
  }

  bool _minimizeCurrentVideoIfEligible() {
    final swiper = _swiperKey.currentState;
    if (_usesSharedEngine) {
      if (_isOnVideoTab && swiper != null && swiper.isVideoFullscreen) {
        swiper.exitVideoFullscreen();
        return true;
      }
      final c = _sharedController;
      if (c == null || c.isDisposed || !c.value.isInitialized) {
        return false;
      }
      if (!_isOnVideoTab && !c.value.isPlaying) {
        return false;
      }
      final key = _sharedVideoKey ?? widget.videoUrl ?? widget.item.videoUrl;
      if (key != null && key.isNotEmpty) {
        VideoCacheManager().takeController(key);
      }
      _detachSharedControllerListener();
      _sharedTransferredToMiniPlayer = true;
      _sharedController = null;

      final videoUrl = widget.videoUrl ?? widget.item.videoUrl;
      final videoSource = widget.videoSource ?? widget.item.videoSource;
      final subItem = RecitationSubItem(
        title: widget.item.title,
        subtitle: widget.item.subtitle,
        emoji: widget.item.emoji,
        audioUrl: widget.item.audioUrl ?? widget.station.url,
        imageUrl: widget.item.imageUrl,
        videoUrl: videoUrl,
        videoSource: videoSource,
        mediaType: MediaType.both,
        publishedAt: widget.item.publishedAt,
      );

      DirectVideoPlayerSession().minimizeFromRecItem(
        controller: c,
        item: subItem,
        recItem: widget.item,
        station: widget.station,
        primary: widget.primary,
        isLocal: widget.isLocal,
        fromPlaylist: widget.fromPlaylist,
        videoUrl: videoUrl,
        videoSource: videoSource,
        initialVideoTab: _isOnVideoTab,
        onCloseCleanup: null,
      );
      return false;
    }

    if (!_isOnVideoTab) return false;
    if (swiper == null) return false;
    if (swiper.isVideoFullscreen) {
      swiper.exitVideoFullscreen();
      return true;
    }
    final liveController = swiper.takeLiveVideoControllerForMiniPlayer();
    if (liveController == null) return false;

    final videoUrl = widget.videoUrl ?? widget.item.videoUrl;
    final videoSource = widget.videoSource ?? widget.item.videoSource;
    final subItem = RecitationSubItem(
      title: widget.item.title,
      subtitle: widget.item.subtitle,
      emoji: widget.item.emoji,
      audioUrl: widget.item.audioUrl ?? widget.station.url,
      imageUrl: widget.item.imageUrl,
      videoUrl: videoUrl,
      videoSource: videoSource,
      mediaType: MediaType.both,
      publishedAt: widget.item.publishedAt,
    );

    DirectVideoPlayerSession().minimizeFromRecItem(
      controller: liveController,
      item: subItem,
      recItem: widget.item,
      station: widget.station,
      primary: widget.primary,
      isLocal: widget.isLocal,
      fromPlaylist: widget.fromPlaylist,
      videoUrl: videoUrl,
      videoSource: videoSource,
      initialVideoTab: true,
      // Tapping X on the floating mini-player stops paired audio only if it
      // still belongs to this recitation session.
      onCloseCleanup: () {
        final coordinator = AudioCoordinator();
        final active = coordinator.activeStation;
        if (active != null && active.url == widget.station.url) {
          unawaited(coordinator.stopAll());
        }
      },
    );
    return false;
  }

  void _cancelListeners() {
    _positionSub?.cancel();
    _positionSub = null;
    _durationSub?.cancel();
    _durationSub = null;
    _bufferedSub?.cancel();
    _bufferedSub = null;
    final swapListener = _radioPlayerSwapListener;
    if (swapListener != null) {
      _radioRef?.removeListener(swapListener);
      _radioPlayerSwapListener = null;
    }
  }

  @override
  void dispose() {
    RadioOverlayController.exitRadioScreen();
    final key = widget.item.audioUrl ?? widget.station.url;
    final pos = _positionNotifier.value;
    if (pos.inSeconds > 0) {
      // حفظ في الكاش السريع
      VideoCacheManager().savePosition(key, pos);
      // وفي SharedPreferences
      PlaybackPositionService().savePosition(key, pos);
    }

    _sharedInitSeq++;
    _detachSharedControllerListener();
    if (_usesSharedEngine && !_sharedTransferredToMiniPlayer) {
      final sharedKey = _sharedVideoKey ?? widget.videoUrl ?? widget.item.videoUrl;
      if (sharedKey != null && sharedKey.isNotEmpty) {
        VideoCacheManager().disposeUrl(sharedKey);
      }
      final rawUrl = widget.videoUrl ?? widget.item.videoUrl;
      if (rawUrl != null && rawUrl.isNotEmpty && rawUrl != sharedKey) {
        VideoCacheManager().disposeUrl(rawUrl);
      }
      final c = _sharedController;
      _sharedController = null;
      if (c != null && !c.isDisposed) {
        unawaited(c.dispose());
      }
      if (!AudioCoordinator().hasActivePlayer &&
          !DirectVideoPlayerSession().isActive &&
          YouTubePlayerSession().isHidden) {
        DurationCacheService().resumeBackgroundProbes();
        RecitationCategoriesData.resumeBackgroundSync();
        ChannelsPrefetchService.resumeAfterMedia();
        VideoSizeService().resumeAfterMedia();
      }
    }

    _cancelListeners();
    _sharedUiNotifier.dispose();
    _bgController.dispose();
    _equalizerController.dispose();
    _albumArtController.dispose();
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    _bufferedNotifier.dispose();
    super.dispose();
  }

  void _bindStreamsToPlayer(AudioPlayer player) {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _bufferedSub?.cancel();
    _bufferedNotifier.value = Duration.zero;
    _activePlayer = player;

    _positionSub = player.positionStream.listen((pos) {
      _positionNotifier.value = pos;
    });

    _durationSub = player.durationStream.listen((dur) {
      if (dur != null) {
        _durationNotifier.value = dur;
        if (dur.inSeconds > 0 && _isLive) {
          if (mounted) setState(() => _isLive = false);
        }
      }
    });

    _bufferedSub = player.bufferedPositionStream.listen((buf) {
      _bufferedNotifier.value = buf;
    });
  }

  void _attachPlayerBindings() {
    final radio = context.read<RadioIntillegence>();
    _radioRef = radio;
    _isLive = _isLiveStation;

    _cancelListeners();
    _bindStreamsToPlayer(radio.player);

    String? lastTrackUrl = radio.currentStation?.url;
    void onRadioChanged() {
      if (!mounted) return;
      if (!identical(_activePlayer, radio.player)) {
        _bindStreamsToPlayer(radio.player);
        lastTrackUrl = radio.currentStation?.url;
      } else if (radio.currentStation?.url != lastTrackUrl) {
        lastTrackUrl = radio.currentStation?.url;
        _bufferedNotifier.value = Duration.zero;
      }
    }

    _radioPlayerSwapListener = onRadioChanged;
    radio.addListener(onRadioChanged);

    _restoreSavedPosition();
  }

  Future<void> _restoreSavedPosition() async {
    if (_isLive) return;
    final key = widget.item.audioUrl ?? widget.station.url;
    final radio = context.read<RadioIntillegence>();

    // Prefer initialPosition already passed into AudioCoordinator / RadioIntillegence.
    if (radio.hasRestoredInitialPositionFor(key) ||
        radio.hasRestoredInitialPositionFor(widget.station.url) ||
        (_activePlayer != null && _activePlayer!.position.inSeconds > 3)) {
      final currentPos = _activePlayer?.position ?? radio.position;
      if (currentPos.inSeconds > 0) {
        _positionNotifier.value = currentPos;
      }
      return;
    }

    final cacheManager = VideoCacheManager();
    final savedPos =
        cacheManager.getSavedPosition(key) ??
        await PlaybackPositionService().getPositionAsync(key);
    if (!mounted || savedPos.inSeconds <= 3 || _activePlayer == null) return;

    // Minimal single fallback only if player is already ready at position <= 3s.
    final dur = _activePlayer!.duration;
    if (dur != null &&
        dur.inSeconds > 0 &&
        _activePlayer!.position.inSeconds <= 3 &&
        !radio.hasRestoredInitialPositionFor(key)) {
      await _activePlayer!.seek(savedPos);
      if (mounted) _positionNotifier.value = savedPos;
    }
  }

  void _resetProgress({bool? isLive}) {
    _positionNotifier.value = Duration.zero;
    _durationNotifier.value = Duration.zero;
    if (isLive != null && mounted) {
      setState(() => _isLive = isLive);
    }
  }

  Future<void> _playPlaylistItemAndRefresh(PlaylistItem item) async {
    if (_usesSharedEngine) {
      _sharedInitSeq++;
      _detachSharedControllerListener();
      final sharedKey = _sharedVideoKey ?? widget.videoUrl ?? widget.item.videoUrl;
      if (sharedKey != null && sharedKey.isNotEmpty) {
        VideoCacheManager().disposeUrl(sharedKey);
      }
      final c = _sharedController;
      _sharedController = null;
      if (c != null && !c.isDisposed) {
        unawaited(c.dispose());
      }
      if (mounted) {
        setState(() => _usesSharedEngine = false);
      } else {
        _usesSharedEngine = false;
      }
      _attachPlayerBindings();
    }
    final coordinator = context.read<AudioCoordinator>();
    await coordinator.playPlaylistItem(item);
    _resetProgress(isLive: !item.isLocal);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final safePadding = MediaQuery.of(context).padding;
    final isTablet = size.width > 600;

    final bgColors = RecColors.bgGradient(context).colors;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final handledFullscreen = _minimizeCurrentVideoIfEligible();
        if (!handledFullscreen && mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: RecColors.background(context),
        body: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _bgController,
                  builder: (_, __) => CustomPaint(
                    painter: _PlayerBgPainter(
                      progress: _bgController.value,
                      primary: widget.primary,
                      gold: _gold,
                      backgroundColors: bgColors,
                    ),
                  ),
                ),
              ),
            ),

            SafeArea(
              child: _buildPlayerContent(isTablet),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayerContent(bool isTablet) {
    final videoUrl = widget.videoUrl ?? widget.item.videoUrl;
    final videoSource = widget.videoSource ?? widget.item.videoSource;

    final hasRealVideo = videoUrl != null &&
        videoUrl.isNotEmpty &&
        videoSource != VideoSource.youtube;

    if (!hasRealVideo) {
      return SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.of(context).size.height -
                MediaQuery.of(context).padding.top -
                MediaQuery.of(context).padding.bottom,
          ),
          child: _buildAudioOnlyContent(isTablet),
        ),
      );
    }

    return AudioVideoSwiper(
      key: _swiperKey,
      item: RecitationSubItem(
        title: widget.item.title,
        subtitle: widget.item.subtitle,
        emoji: widget.item.emoji,
        audioUrl: widget.item.audioUrl ?? widget.station.url,
        imageUrl: widget.item.imageUrl,
        videoUrl: videoUrl,
        videoSource: videoSource,
        mediaType: MediaType.both,
        publishedAt: widget.item.publishedAt,
      ),
      primary: widget.primary,
      initialVideoController:
          _usesSharedEngine ? _sharedController : widget.initialVideoController,
      initialPage: widget.initialVideoTab ? 1 : 0,
      sharedEngineMode: _usesSharedEngine,
      sharedEngineLoading: _sharedLoading,
      sharedEngineError: _sharedError,
      onRetrySharedEngine:
          _usesSharedEngine ? () => unawaited(_initSharedController()) : null,
      onActivePageChanged: _onActivePageChanged,
      onMinimizeRequested: () {
        final handledFullscreen = _minimizeCurrentVideoIfEligible();
        if (!handledFullscreen && mounted) {
          Navigator.of(context).pop();
        }
      },
      audioPlayerWidget: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.of(context).size.height -
                MediaQuery.of(context).padding.top -
                MediaQuery.of(context).padding.bottom - 50,
          ),
          child: _buildAudioOnlyContent(isTablet),
        ),
      ),
      getCurrentPosition: () => _positionNotifier.value,
      onPauseAudio: () async {
        await context.read<RadioIntillegence>().pause();
      },
      onResumeAudio: ({Duration? targetPosition}) async {
        final coordinator = context.read<AudioCoordinator>();
        final radio = context.read<RadioIntillegence>();
        if (radio.currentStation == null) {
          if (widget.isLocal) {
            await coordinator.playLocalItem(
              station: widget.station,
              initialPosition: targetPosition,
            );
          } else {
            await coordinator.playOnlineRadio(
              widget.station,
              initialPosition: targetPosition,
            );
          }
          if (mounted) _attachPlayerBindings();
        } else {
          await radio.resume();
          if (targetPosition != null &&
              AudioVideoSwiper.shouldSeekForDelta(
                radio.position,
                targetPosition,
              )) {
            await _activePlayer?.seek(targetPosition);
          }
        }
      },
      onSeekAudio: (pos) async {
        await _activePlayer?.seek(pos);
      },
    );
  }

  Widget _buildAudioOnlyContent(bool isTablet) {
    final size = MediaQuery.of(context).size;
    final safePadding = MediaQuery.of(context).padding;

    return Column(
      children: [
        _buildAppBar(isTablet),

        SizedBox(height: isTablet ? 24 : 16),

        _buildReactiveAlbumArt(size, isTablet),

        SizedBox(height: isTablet ? 28 : 22),

        _buildInfo(isTablet),

        SizedBox(height: isTablet ? 8 : 6),

        _buildStatusBadge(),

        SizedBox(height: isTablet ? 16 : 12),

        _buildReactiveProgressBar(isTablet),

        SizedBox(height: isTablet ? 16 : 12),

        _buildReactiveControls(isTablet),

        SizedBox(height: isTablet ? 16 : 12),

        _buildDownloadSection(isTablet),

        SizedBox(height: safePadding.bottom + 20),
      ],
    );
  }

  Widget _buildReactiveAlbumArt(Size size, bool isTablet) {
    return Consumer<PlaylistService>(
      builder: (_, playlist, __) {
        final currentItem = widget.fromPlaylist ? playlist.currentItem : null;

        final displayTitle = currentItem?.title ?? widget.item.title;
        final displayEmoji = currentItem?.emoji ?? widget.item.emoji;
        final displayImage = currentItem?.imageUrl ?? widget.item.imageUrl;

        if (_usesSharedEngine) {
          return ValueListenableBuilder<_RecPlayerUiState>(
            valueListenable: _sharedUiNotifier,
            builder: (_, state, __) {
              return _buildAlbumArt(
                state.isPlaying,
                state.isBuffering,
                size,
                isTablet,
                displayTitle,
                displayEmoji,
                displayImage,
              );
            },
          );
        }

        return Selector<RadioIntillegence, _RecPlayerUiState>(
          selector: (_, radio) => _RecPlayerUiState(
            isPlaying: radio.isPlaying,
            isBuffering: radio.isBuffering,
            error: radio.error,
          ),
          builder: (_, state, __) {
            return _buildAlbumArt(
              state.isPlaying,
              state.isBuffering,
              size,
              isTablet,
              displayTitle,
              displayEmoji,
              displayImage,
            );
          },
        );
      },
    );
  }

  Widget _buildReactiveProgressBar(bool isTablet) {
    return ValueListenableBuilder<Duration>(
      valueListenable: _durationNotifier,
      builder: (_, duration, __) {
        return ValueListenableBuilder<Duration>(
          valueListenable: _positionNotifier,
          builder: (_, position, __) {
            return ValueListenableBuilder<Duration>(
              valueListenable: _bufferedNotifier,
              builder: (_, buffered, __) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildProgressBar(isTablet, position, duration, buffered),
                    if (!_isLive && duration.inSeconds > 0)
                      _buildRemainingTime(position, duration),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildReactiveControls(bool isTablet) {
    if (_usesSharedEngine) {
      return ValueListenableBuilder<_RecPlayerUiState>(
        valueListenable: _sharedUiNotifier,
        builder: (_, state, __) {
          return ValueListenableBuilder<Duration>(
            valueListenable: _durationNotifier,
            builder: (_, duration, __) {
              return ValueListenableBuilder<Duration>(
                valueListenable: _positionNotifier,
                builder: (_, position, __) {
                  final radio = context.read<RadioIntillegence>();
                  return _buildControls(
                    radio,
                    state.isPlaying,
                    state.isBuffering,
                    state.error,
                    isTablet,
                    position,
                    duration,
                  );
                },
              );
            },
          );
        },
      );
    }

    return Selector<RadioIntillegence, _RecPlayerUiState>(
      selector: (_, radio) => _RecPlayerUiState(
        isPlaying: radio.isPlaying,
        isBuffering: radio.isBuffering,
        error: radio.error,
      ),
      builder: (_, state, __) {
        return ValueListenableBuilder<Duration>(
          valueListenable: _durationNotifier,
          builder: (_, duration, __) {
            return ValueListenableBuilder<Duration>(
              valueListenable: _positionNotifier,
              builder: (_, position, __) {
                final radio = context.read<RadioIntillegence>();
                return _buildControls(
                  radio,
                  state.isPlaying,
                  state.isBuffering,
                  state.error,
                  isTablet,
                  position,
                  duration,
                );
              },
            );
          },
        );
      },
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // AppBar
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildAppBar(bool isTablet) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, isTablet ? 16 : 10, 20, 0),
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
                Icons.keyboard_arrow_down_rounded,
                color: RecColors.iconColor(context),
                size: 24,
              ),
            ),
          ),
          const Spacer(),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr.radioPlayingNow,
                style: GoogleFonts.cairo(
                  fontSize: 11,
                  color: RecColors.textSecondary(context),
                ),
              ),
              Text(
                widget.item.subtitle,
                style: GoogleFonts.cairo(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: RecColors.textPrimary(context),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          const Spacer(),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط´ط§ط±ط© ط§ظ„ط­ط§ظ„ط© (ط£ظˆظ†ظ„ط§ظٹظ† / ط£ظˆظپظ„ط§ظٹظ†)
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildStatusBadge() {
    if (widget.isLocal) {
      // â•گâ•گ ط£ظˆظپظ„ط§ظٹظ† â•گâ•گ
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.green.withValues(alpha: 0.3),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              size: 14,
              color: Colors.green,
            ),
            const SizedBox(width: 6),
            Text(
              context.tr.radioWorksOffline,
              style: GoogleFonts.cairo(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.green,
              ),
            ),
          ],
        ),
      );
    }

    // â•گâ•گ ط£ظˆظ†ظ„ط§ظٹظ† â•گâ•گ
    return AnimatedBuilder(
      animation: _equalizerController,
      builder: (_, __) {
        final opacity =
            0.5 + 0.5 * sin(_equalizerController.value * 2 * pi);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.blue.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.blue.withValues(alpha: opacity * 0.4),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.wifi_rounded,
                size: 14,
                color: Colors.blue.withValues(alpha: opacity),
              ),
              const SizedBox(width: 6),
              Text(
                context.tr.radioWorksOnline,
                style: GoogleFonts.cairo(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.blue,
                ),
              ),
              const SizedBox(width: 8),
              // ظ†ظ‚ط·ط© ط¨ط«
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: opacity),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط؛ظ„ط§ظپ ط§ظ„ط£ظ„ط¨ظˆظ…
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildAlbumArt(
      bool isPlaying,
      bool isBuffering,
      Size size,
      bool isTablet,
      String displayTitle,
      String displayEmoji,
      String? displayImage,
      ) {
    final artSize = size.width * (isTablet ? 0.50 : 0.62);

    return AnimatedBuilder(
      animation: _albumArtController,
      builder: (_, __) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          width: isPlaying ? artSize : artSize * 0.88,
          height: isPlaying ? artSize : artSize * 0.88,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                RecColors.primary(widget.primary, 0.3),
                RecColors.primary(widget.primary, 0.1),
                RecColors.goldOpacity(0.05),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: RecColors.primary(
                  widget.primary,
                  isPlaying ? 0.35 : 0.1,
                ),
                blurRadius: isPlaying ? 60 : 20,
                spreadRadius: isPlaying ? 15 : 0,
              ),
            ],
            border: Border.all(
              color: RecColors.primary(
                widget.primary,
                isPlaying ? 0.3 : 0.15,
              ),
              width: 2,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipOval(
                child: _buildArtImage(artSize, displayImage, displayEmoji, displayTitle),
              ),
              if (isPlaying && !isBuffering)
                Positioned(
                  bottom: artSize * 0.1,
                  child: _buildEqualizer(),
                ),
              if (isBuffering)
                Container(
                  decoration: BoxDecoration(
                    color: RecColors.black(0.45),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: SizedBox(
                      width: artSize * 0.2,
                      height: artSize * 0.2,
                      child: CircularProgressIndicator(
                        color: widget.primary,
                        strokeWidth: 3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildArtImage(
      double size,
      String? displayImage,
      String displayEmoji,
      String displayTitle,
      ) {
    if (displayImage != null &&
        displayImage.isNotEmpty &&
        Uri.tryParse(displayImage)?.hasScheme == true) {
      return CachedImageWidget(
        imageUrl: displayImage,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorWidget: _buildEmojiArt(size, displayEmoji, displayTitle),
      );
    }
    return _buildEmojiArt(size, displayEmoji, displayTitle);
  }

  Widget _buildEmojiArt(
      double size,
      String displayEmoji,
      String displayTitle,
      ) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            RecColors.primary(widget.primary, 0.2),
            RecColors.goldOpacity(0.1),
          ],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            displayEmoji,
            style: TextStyle(fontSize: size * 0.25),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              displayTitle,
              style: GoogleFonts.cairo(
                fontSize: (size * 0.07).clamp(10.0, 16.0),
                fontWeight: FontWeight.w700,
                color: widget.primary,
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEqualizer() {
    return AnimatedBuilder(
      animation: _equalizerController,
      builder: (_, __) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(8, (i) {
            final phase =
                _equalizerController.value * 2 * pi + i * 0.5;
            final h = 4.0 + 16.0 * ((sin(phase) + 1) / 2);
            return Container(
              width: 3,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [widget.primary, RecColors.goldOpacity(0.7)],
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      },
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ظ…ط¹ظ„ظˆظ…ط§طھ
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildInfo(bool isTablet) {
    return Consumer<PlaylistService>(
      builder: (_, playlist, __) {
        final hasPlaylist = widget.fromPlaylist && playlist.hasPlaylist;
        final currentItem = hasPlaylist ? playlist.currentItem : null;

        final title = hasPlaylist && currentItem != null
            ? currentItem.title
            : widget.item.title;
        final subtitle = hasPlaylist && currentItem != null
            ? currentItem.subtitle
            : widget.item.subtitle;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // â•گâ•گ ط§ط³ظ… ط§ظ„ظ‚ط§ط¦ظ…ط© â•گâ•گ
              if (hasPlaylist) ...[
                Text(
                  playlist.playlistName,
                  style: GoogleFonts.cairo(
                    fontSize: isTablet ? 12 : 10,
                    color: RecColors.gold,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
              ],

              // â•گâ•گ ط§ط³ظ… ط§ظ„طھظ„ط§ظˆط© â•گâ•گ
              Text(
                title,
                style: GoogleFonts.cairo(
                  fontSize: isTablet ? 24 : 20,
                  fontWeight: FontWeight.w900,
                  color: RecColors.textPrimary(context),
                  height: 1.2,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),

              const SizedBox(height: 6),

              Text(
                subtitle,
                style: GoogleFonts.cairo(
                  fontSize: isTablet ? 14 : 12,
                  color: RecColors.textSecondary(context),
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),

              // â•گâ•گ ط±ظ‚ظ… ط§ظ„طھظ„ط§ظˆط© ظپظٹ ط§ظ„ظ‚ط§ط¦ظ…ط© â•گâ•گ
              if (hasPlaylist) ...[
                const SizedBox(height: 4),
                Text(
                  '${playlist.currentIndex + 1} / ${playlist.totalItems}',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    color: RecColors.textHint(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (!_isLive && _durationNotifier.value.inSeconds > 0) ...[
                  const SizedBox(height: 4),
                  _buildProgressPercentage(),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildProgressPercentage() {
    final position = _positionNotifier.value;
    final duration = _durationNotifier.value;
    final percent = duration.inMilliseconds > 0
        ? ((position.inMilliseconds / duration.inMilliseconds) * 100)
        .toInt()
        : 0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: RecColors.primary(widget.primary, 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        context.tr.radioPercentComplete(percent),
        style: GoogleFonts.cairo(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: RecColors.primary(widget.primary, 0.7),
        ),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // Progress Bar
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildProgressBar(
      bool isTablet,
      Duration position,
      Duration duration,
      Duration buffered,
      ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secondaryColor = isDark ? Colors.white54 : Colors.black26;
    final bufferedValue = duration.inMilliseconds > 0
        ? (buffered.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: _isLive
          ? _buildLiveIndicator()
          : Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderThemeData(
              trackHeight: isTablet ? 5 : 4,
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: isTablet ? 7 : 6,
              ),
              overlayShape: RoundSliderOverlayShape(
                overlayRadius: isTablet ? 16 : 14,
              ),
              activeTrackColor: widget.primary,
              secondaryActiveTrackColor: secondaryColor,
              inactiveTrackColor:
              isDark ? Colors.white12 : RecColors.primary(widget.primary, 0.14),
              thumbColor: widget.primary,
              overlayColor:
              RecColors.primary(widget.primary, 0.15),
            ),
            child: Slider(
              value:
                  _isDraggingSlider
                      ? _dragSliderValue.clamp(0.0, 1.0)
                      : (duration.inMilliseconds > 0
                          ? (position.inMilliseconds / duration.inMilliseconds)
                              .clamp(0.0, 1.0)
                          : 0.0),
              secondaryTrackValue: bufferedValue,
              onChangeStart: (v) {
                setState(() {
                  _isDraggingSlider = true;
                  _dragSliderValue = v.clamp(0.0, 1.0);
                });
              },
              onChanged: (v) {
                setState(() => _dragSliderValue = v.clamp(0.0, 1.0));
              },
              onChangeEnd: (v) {
                final clamped = v.clamp(0.0, 1.0);
                setState(() => _isDraggingSlider = false);
                if (duration.inMilliseconds > 0) {
                  final newPos = Duration(
                    milliseconds: (clamped * duration.inMilliseconds).round(),
                  );
                  _positionNotifier.value = newPos;
                  unawaited(_seekActiveMedia(newPos));
                }
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment:
              MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatDuration(
                    _isDraggingSlider && duration.inMilliseconds > 0
                        ? Duration(
                          milliseconds:
                              (_dragSliderValue * duration.inMilliseconds)
                                  .round(),
                        )
                        : position,
                  ),
                  style: GoogleFonts.poppins(
                    fontSize: isTablet ? 13 : 11,
                    color: RecColors.textSecondary(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  duration.inSeconds > 0
                      ? _formatDuration(duration)
                      : '--:--',
                  style: GoogleFonts.poppins(
                    fontSize: isTablet ? 13 : 11,
                    color: RecColors.textSecondary(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRemainingTime(Duration position, Duration duration) {
    final remaining = duration - position;
    if (remaining.isNegative) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.hourglass_bottom_rounded,
            size: 12,
            color: RecColors.textHint(context),
          ),
          const SizedBox(width: 4),
          Text(
            context.tr.radioRemainingDuration(_formatDuration(remaining)),
            style: GoogleFonts.cairo(
              fontSize: 10,
              color: RecColors.textHint(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveIndicator() {
    return AnimatedBuilder(
      animation: _equalizerController,
      builder: (_, __) {
        final opacity =
            0.5 + 0.5 * sin(_equalizerController.value * 2 * pi);
        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.red.withValues(alpha: opacity),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: opacity),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                context.tr.radioLiveBroadcastLabel,
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.red,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط£ط²ط±ط§ط± ط§ظ„طھط­ظƒظ…
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildControls(
      RadioIntillegence radio,
      bool isPlaying,
      bool isBuffering,
      String? error,
      bool isTablet,
      Duration position,
      Duration duration,
      ) {
    return Consumer<PlaylistService>(
      builder: (_, playlist, __) {
        final coordinator = context.read<AudioCoordinator>();
        final hasPlaylist = widget.fromPlaylist && playlist.hasPlaylist;
        final canPrev = hasPlaylist && playlist.hasPrevious;
        final canNext = hasPlaylist && playlist.hasNext;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null && !isPlaying && !isBuffering) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: Colors.redAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.tr.radioPlaybackErrorTitle,
                          style: GoogleFonts.cairo(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          if (_usesSharedEngine) {
                            unawaited(_initSharedController());
                          } else if (radio.currentStation != null) {
                            unawaited(coordinator.retryCurrent());
                          } else if (widget.isLocal) {
                            unawaited(
                              coordinator.playLocalItem(station: widget.station),
                            );
                          } else {
                            unawaited(
                              coordinator.playOnlineRadio(widget.station),
                            );
                          }
                        },
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.redAccent.withValues(
                            alpha: 0.18,
                          ),
                          foregroundColor: Colors.redAccent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(
                          context.tr.radioRetry,
                          style: GoogleFonts.cairo(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              // â•گâ•گ ط§ظ„طµظپ ط§ظ„ط±ط¦ظٹط³ظٹ â•گâ•گ
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _ctrlBtn(
                    icon: Icons.replay_10_rounded,
                    size: isTablet ? 40.0 : 34.0,
                    onTap: _isLive
                        ? null
                        : () {
                      final newPos =
                          position - const Duration(seconds: 10);
                      unawaited(
                        _seekActiveMedia(
                          newPos < Duration.zero ? Duration.zero : newPos,
                        ),
                      );
                    },
                    isDisabled: _isLive,
                  ),

                  _ctrlBtn(
                    icon: Icons.skip_previous_rounded,
                    size: isTablet ? 42.0 : 36.0,
                    onTap: canPrev
                        ? () async {
                      final prev = playlist.previous();
                      if (prev != null) {
                        await _playPlaylistItemAndRefresh(prev);
                      }
                    }
                        : null,
                    isDisabled: !canPrev,
                  ),

                  GestureDetector(
                    onTap: isBuffering
                        ? null
                        : () {
                      HapticFeedback.mediumImpact();
                      if (_usesSharedEngine) {
                        final c = _sharedController;
                        if (c == null || c.isDisposed) {
                          unawaited(_initSharedController());
                        } else if (c.value.isPlaying) {
                          unawaited(c.pause(userInitiated: true));
                        } else {
                          unawaited(c.play());
                        }
                      } else {
                        radio.togglePlayPause();
                      }
                    },
                    child: Container(
                      width: isTablet ? 68 : 60,
                      height: isTablet ? 68 : 60,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            widget.primary,
                            RecColors.primary(widget.primary, 0.75),
                          ],
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: RecColors.primary(widget.primary, 0.45),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: isBuffering
                          ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                          : Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: isTablet ? 34 : 28,
                      ),
                    ),
                  ),

                  _ctrlBtn(
                    icon: Icons.skip_next_rounded,
                    size: isTablet ? 42.0 : 36.0,
                    onTap: canNext
                        ? () async {
                      final next = playlist.next();
                      if (next != null) {
                        await _playPlaylistItemAndRefresh(next);
                      }
                    }
                        : null,
                    isDisabled: !canNext,
                  ),

                  _ctrlBtn(
                    icon: Icons.forward_10_rounded,
                    size: isTablet ? 40.0 : 34.0,
                    onTap: _isLive
                        ? null
                        : () {
                      final newPos =
                          position + const Duration(seconds: 10);
                      unawaited(
                        _seekActiveMedia(newPos > duration ? duration : newPos),
                      );
                    },
                    isDisabled: _isLive,
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // â•گâ•گ طµظپ ط§ظ„ط£ط¯ظˆط§طھ â•گâ•گ
              _buildToolsRow(playlist, isTablet),

              // â•گâ•گ ظ‚ط§ط¦ظ…ط© ط§ظ„طھظ„ط§ظˆط§طھ (ط¥ظ† ظˆط¬ط¯طھ) â•گâ•گ
              if (hasPlaylist && playlist.totalItems > 1) ...[
                const SizedBox(height: 16),
                _buildPlaylistPreview(playlist, coordinator),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _ctrlBtn({
    required IconData icon,
    required double size,
    required VoidCallback? onTap,
    bool isDisabled = false,
  }) {
    return GestureDetector(
      onTap: isDisabled ? null : onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isDisabled
              ? RecColors.itemBackground(context)
              : RecColors.iconBackground(context),
          shape: BoxShape.circle,
          border: Border.all(
            color: isDisabled
                ? RecColors.itemBorder(context)
                : RecColors.iconBorder(context),
          ),
        ),
        child: Icon(
          icon,
          size: size * 0.5,
          color: isDisabled
              ? RecColors.textHint(context)
              : RecColors.iconColor(context),
        ),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // طµظپ ط§ظ„ط£ط¯ظˆط§طھ
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildToolsRow(PlaylistService playlist, bool isTablet) {
    final hasPlaylist = widget.fromPlaylist && playlist.hasPlaylist;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          if (hasPlaylist) ...[
            _toolBtn(
              icon: Icons.radio_rounded,
              label: playlist.isRadioMode
                  ? context.tr.radioRadioCheck
                  : context.tr.radioTypeRadio,
              isActive: playlist.isRadioMode,
              onTap: () => _openRadioModeSelector(),
            ),
            const SizedBox(width: 8),
          ],

          // ظ‚ط§ط¦ظ…ط© ط§ظ„طھط´ط؛ظٹظ„
          if (hasPlaylist && playlist.totalItems > 1)
            _toolBtn(
              icon: Icons.queue_music_rounded,
              label: context.tr.radioPlaylistCount(playlist.totalItems),
              isActive: false,
              onTap: () => _openFullPlaylist(),
            ),

          if (hasPlaylist && playlist.totalItems > 1)
            const SizedBox(width: 8),

          // ط§ظ„ط³ط±ط¹ط©
          _toolBtn(
            icon: Icons.speed_rounded,
            label: _getSpeedLabel(),
            isActive: _currentSpeed != 1.0,
            onTap: () => _changeSpeed(),
          ),

          const SizedBox(width: 8),

          Selector<AudioCoordinator, bool>(
            selector: (_, coordinator) => coordinator.autoPlayPlaylist,
            builder: (context, autoPlay, _) {
              return _toolBtn(
                icon:
                    autoPlay
                        ? Icons.playlist_play_rounded
                        : Icons.playlist_remove_rounded,
                label: autoPlay ? context.tr.radioAutoNextCheck : context.tr.radioAutoNext,
                isActive: autoPlay,
                onTap: () {
                  final nextValue = !autoPlay;
                  AudioCoordinator().setAutoPlayPlaylist(nextValue);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        nextValue
                            ? context.tr.radioAutoPlayEnabled
                            : context.tr.radioAutoPlayStopped,
                        style: GoogleFonts.cairo(),
                      ),
                      backgroundColor: nextValue ? widget.primary : Colors.grey,
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      duration: const Duration(seconds: 2),
                    ),
                  );
                },
              );
            },
          ),

          const SizedBox(width: 8),

          // المؤقت
          Selector<AudioCoordinator, DateTime?>(
            selector: (_, coordinator) => coordinator.sleepEndsAt,
            builder: (_, sleepEndsAt, _) {
              return _toolBtn(
                icon: Icons.timer_rounded,
                label:
                    sleepEndsAt != null
                        ? _getSleepTimerLabel(sleepEndsAt)
                        : context.tr.radioTimerShort,
                isActive: sleepEndsAt != null,
                onTap: () => _openSleepTimer(),
              );
            },
          ),

          const SizedBox(width: 8),

          // ظ…ظ† ط§ظ„ط¨ط¯ط§ظٹط©
          if (!_isLive)
            _toolBtn(
              icon: Icons.replay_rounded,
              label: context.tr.radioFromStart,
              isActive: false,
              onTap: () {
                unawaited(_seekActiveMedia(Duration.zero));
                setState(() => _positionNotifier.value = Duration.zero);
              },
            ),

          if (!_isLive) const SizedBox(width: 8),

          // +30 ط«ط§ظ†ظٹط©
          if (!_isLive)
            _toolBtn(
              icon: Icons.forward_30_rounded,
              label: context.tr.radioForward30s,
              isActive: false,
              onTap: () {
                final newPos = _positionNotifier.value + const Duration(seconds: 30);
                unawaited(
                  _seekActiveMedia(
                    newPos > _durationNotifier.value
                        ? _durationNotifier.value
                        : newPos,
                  ),
                );
              },
            ),

          if (!_isLive) const SizedBox(width: 8),

          // ظ…ط´ط§ط±ظƒط©
          _toolBtn(
            icon: Icons.share_rounded,
            label: context.tr.radioShare,
            isActive: false,
            onTap: () => _shareCurrentTrack(),
          ),
        ],
      ),
    );
  }

  void _openRadioModeSelector() {
    final playlistService = context.read<PlaylistService>();
    final itemDownloadService = context.read<ItemDownloadService>();

    final offlineOnly = widget.isLocal;
    final candidates =
    playlistService.getRadioCandidates(offlineOnly: offlineOnly);

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            offlineOnly
                ? context.tr.radioNoDownloadedForRadio
                : context.tr.radioNoItemsAvailable,
            style: GoogleFonts.cairo(),
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
      return;
    }

    final selected = <PlaylistItem>{...playlistService.playlist};

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.72,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: RecColors.cardBackground(context),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: RecColors.textHint(context),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),

                  Text(
                    context.tr.radioSelectRadioRecitations,
                    style: GoogleFonts.cairo(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: RecColors.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    offlineOnly
                        ? context.tr.radioShowingDownloadedOnly
                        : context.tr.radioShowingAllAvailable,
                    style: GoogleFonts.cairo(
                      fontSize: 11,
                      color: RecColors.textSecondary(context),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // ط£ط²ط±ط§ط± طھط­ط¯ظٹط¯ ط³ط±ظٹط¹
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setModalState(() {
                              selected.addAll(candidates);
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: RecColors.primary(widget.primary, 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: RecColors.primary(widget.primary, 0.2),
                              ),
                            ),
                            child: Text(
                              context.tr.radioSelectAll,
                              style: GoogleFonts.cairo(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: widget.primary,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setModalState(() {
                              selected.clear();
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: RecColors.iconBackground(context),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: RecColors.iconBorder(context),
                              ),
                            ),
                            child: Text(
                              context.tr.radioDeselectAll,
                              style: GoogleFonts.cairo(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: RecColors.textSecondary(context),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Expanded(
                    child: ListView.builder(
                      physics: const BouncingScrollPhysics(),
                      itemCount: candidates.length,
                      itemBuilder: (_, i) {
                        final item = candidates[i];
                        final isChecked = selected.contains(item);

                        return GestureDetector(
                          onTap: () {
                            setModalState(() {
                              if (isChecked) {
                                selected.remove(item);
                              } else {
                                selected.add(item);
                              }
                            });
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: RecColors.itemBackground(
                                context,
                                isActive: isChecked,
                                primary: widget.primary,
                              ),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: RecColors.itemBorder(
                                  context,
                                  isActive: isChecked,
                                  primary: widget.primary,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: RecColors.primary(widget.primary, 0.14),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: Text(
                                      item.emoji,
                                      style: const TextStyle(fontSize: 16),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        item.title,
                                        style: GoogleFonts.cairo(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: RecColors.textPrimary(context),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              item.subtitle,
                                              style: GoogleFonts.cairo(
                                                fontSize: 10,
                                                color: RecColors.textHint(context),
                                              ),
                                              maxLines: 1,
                                              overflow:
                                              TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (item.isLocal) ...[
                                            const SizedBox(width: 4),
                                            const Icon(
                                              Icons.download_done_rounded,
                                              size: 10,
                                              color: Colors.green,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  isChecked
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  color: isChecked
                                      ? widget.primary
                                      : RecColors.textHint(context),
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 12),

                  // ط²ط± ط§ظ„طھظپط¹ظٹظ„
                  GestureDetector(
                    onTap: () {
                      if (selected.isEmpty) return;

                      final selectedList = selected.toList();

                      final current = playlistService.currentItem;
                      int startIndex = 0;
                      if (current != null) {
                        final idx = selectedList.indexWhere(
                              (e) =>
                          e.title == current.title &&
                              e.subtitle == current.subtitle,
                        );
                        if (idx >= 0) startIndex = idx;
                      }

                      playlistService.setCustomRadioPlaylist(
                        selectedList,
                        startIndex: startIndex,
                      );

                      Navigator.pop(context);

                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            context.tr.radioRadioModeActivated(selectedList.length),
                            style: GoogleFonts.cairo(),
                          ),
                          backgroundColor: widget.primary,
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      );
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        gradient: selected.isNotEmpty
                            ? LinearGradient(
                          colors: [
                            widget.primary,
                            RecColors.primary(widget.primary, 0.8),
                          ],
                        )
                            : null,
                        color: selected.isEmpty
                            ? RecColors.iconBackground(context)
                            : null,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.radio_rounded,
                            color: selected.isNotEmpty
                                ? Colors.white
                                : RecColors.textHint(context),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            selected.isNotEmpty
                                ? context.tr.radioPlaySelectedAsRadio(selected.length)
                                : context.tr.radioSelectRecitationsFirst,
                            style: GoogleFonts.cairo(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: selected.isNotEmpty
                                  ? Colors.white
                                  : RecColors.textHint(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ط¥ظ„ط؛ط§ط، ظˆط¶ط¹ ط§ظ„ط±ط§ط¯ظٹظˆ
                  if (playlistService.isRadioMode) ...[
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () {
                        playlistService.setRadioMode(false);
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              context.tr.radioRadioModeStopped,
                              style: GoogleFonts.cairo(),
                            ),
                            backgroundColor: Colors.grey,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      child: Container(
                        width: double.infinity,
                        padding:
                        const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.red.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Text(
                          context.tr.radioStopRadioMode,
                          style: GoogleFonts.cairo(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.red,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _toolBtn({
    required IconData icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isActive
              ? RecColors.primary(widget.primary, 0.18)
              : RecColors.iconBackground(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isActive
                ? RecColors.primary(widget.primary, 0.35)
                : RecColors.iconBorder(context),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isActive ? widget.primary : RecColors.textHint(context),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: isActive ? widget.primary : RecColors.textHint(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ظ…ط¹ط§ظٹظ†ط© ظ‚ط§ط¦ظ…ط© ط§ظ„طھط´ط؛ظٹظ„ (ظ…طµط؛ظ‘ط±ط©)
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildPlaylistPreview(
      PlaylistService playlist,
      AudioCoordinator coordinator,
      ) {
    final items = playlist.playlist;
    final currentIdx = playlist.currentIndex;

    final start = (currentIdx - 1).clamp(0, items.length - 1);
    final end = (currentIdx + 2).clamp(0, items.length);
    final visible = items.sublist(start, end);
    final startOffset = start;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: RecColors.cardBackground(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: RecColors.cardBorder(context)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ط§ظ„ط¹ظ†ظˆط§ظ†
          Row(
            children: [
              Icon(
                Icons.queue_music_rounded,
                size: 13,
                color: RecColors.textHint(context),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  playlist.playlistName,
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: RecColors.textHint(context),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              GestureDetector(
                onTap: () => _openFullPlaylist(),
                child: Text(
                  context.tr.radioShowAll,
                  style: GoogleFonts.cairo(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: RecColors.gold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // ط§ظ„ط¹ظ†ط§طµط±
          ...visible.asMap().entries.map((entry) {
            final idx = startOffset + entry.key;
            final item = entry.value;
            final isCurrent = idx == currentIdx;

            return GestureDetector(
              onTap: () async {
                final playItem = playlist.playAt(idx);
                if (playItem != null) {
                await _playPlaylistItemAndRefresh(playItem);
                }
              },
              child: Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? RecColors.primary(widget.primary, 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Text(
                      '${idx + 1}',
                      style: GoogleFonts.cairo(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isCurrent
                            ? widget.primary
                            : RecColors.textHint(context),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item.title,
                        style: GoogleFonts.cairo(
                          fontSize: 12,
                          fontWeight:
                          isCurrent ? FontWeight.w800 : FontWeight.w500,
                          color: isCurrent
                              ? widget.primary
                              : RecColors.textSecondary(context),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isCurrent)
                      Icon(
                        Icons.graphic_eq_rounded,
                        size: 14,
                        color: widget.primary,
                      ),
                    if (item.isLocal)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.download_done_rounded,
                          size: 11,
                          color: Colors.green,
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ظ‚ط§ط¦ظ…ط© ط§ظ„طھط´ط؛ظٹظ„ ط§ظ„ظƒط§ظ…ظ„ط©
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  void _openFullPlaylist() {
    final playlist = context.read<PlaylistService>();
    final coordinator = context.read<AudioCoordinator>();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: RecColors.cardBackground(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: RecColors.textHint(context),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr.radioPlaylistItemsCount(
                        playlist.playlistName, playlist.totalItems),
                    style: GoogleFonts.cairo(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: RecColors.textPrimary(context),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (playlist.isRadioMode)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: RecColors.primary(widget.primary, 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      context.tr.radioRadioBadgeEmoji,
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        color: widget.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                physics: const BouncingScrollPhysics(),
                itemCount: playlist.totalItems,
                itemBuilder: (context, i) {
                  final item = playlist.playlist[i];
                  final isCurrent = i == playlist.currentIndex;

                  return GestureDetector(
                    onTap: () async {
                      final playItem = playlist.playAt(i);
                      if (playItem != null) {
                        await _playPlaylistItemAndRefresh(playItem);
                        if (context.mounted) Navigator.pop(context);
                      }
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? RecColors.primary(widget.primary, 0.12)
                            : RecColors.cardBackground(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent
                              ? RecColors.primary(widget.primary, 0.3)
                              : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 28,
                            child: Text(
                              '${i + 1}',
                              style: GoogleFonts.cairo(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isCurrent
                                    ? widget.primary
                                    : RecColors.textHint(context),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.title,
                                  style: GoogleFonts.cairo(
                                    fontSize: 13,
                                    fontWeight: isCurrent
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isCurrent
                                        ? widget.primary
                                        : RecColors.textPrimary(context),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  item.subtitle,
                                  style: GoogleFonts.cairo(
                                    fontSize: 10,
                                    color: RecColors.textHint(context),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          if (item.isLocal)
                            const Icon(
                              Icons.download_done_rounded,
                              size: 13,
                              color: Colors.green,
                            ),
                          if (isCurrent) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 16,
                              color: widget.primary,
                            ),
                          ],
                        ],
                      ),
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

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // طھط؛ظٹظٹط± ط³ط±ط¹ط© ط§ظ„طھط´ط؛ظٹظ„
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  static const List<double> _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  String _getSpeedLabel() {
    if (_currentSpeed == 1.0) return context.tr.radioSpeedLabel;
    return '${_currentSpeed}x';
  }

  void _changeSpeed() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: RecColors.cardBackground(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: RecColors.textHint(context),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.tr.radioPlaybackSpeed,
              style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: RecColors.textPrimary(context),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: _speeds.map((speed) {
                final isActive = _currentSpeed == speed;
                return GestureDetector(
                  onTap: () {
                    setState(() => _currentSpeed = speed);
                    if (_usesSharedEngine) {
                      unawaited(_sharedController?.setPlaybackSpeed(speed));
                    } else {
                      _activePlayer?.setSpeed(speed);
                    }
                    Navigator.pop(context);
                  },
                  child: Container(
                    width: 60,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: isActive
                          ? RecColors.primary(widget.primary, 0.2)
                          : RecColors.iconBackground(context),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isActive
                            ? RecColors.primary(widget.primary, 0.4)
                            : RecColors.iconBorder(context),
                      ),
                    ),
                    child: Text(
                      '${speed}x',
                      style: GoogleFonts.poppins(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isActive
                            ? widget.primary
                            : RecColors.textSecondary(context),
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ظ…ط¤ظ‚طھ ط§ظ„ظ†ظˆظ…
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  String _getSleepTimerLabel(DateTime? sleepEndsAt) {
    if (sleepEndsAt == null) return context.tr.radioTimerShort;
    final remaining = sleepEndsAt.difference(DateTime.now());
    if (remaining.isNegative) return context.tr.radioTimerShort;
    return context.tr.radioMinutesShort(remaining.inMinutes);
  }

  void _openSleepTimer() {
    final durations = [5, 10, 15, 30, 45, 60, 90];
    final hasActiveSleepTimer = AudioCoordinator().sleepEndsAt != null;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: RecColors.cardBackground(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: RecColors.textHint(context),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.tr.radioAutoStopTimer,
              style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: RecColors.textPrimary(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr.radioAutoStopDesc,
              style: GoogleFonts.cairo(
                fontSize: 11,
                color: RecColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: durations.map((min) {
                return GestureDetector(
                  onTap: () {
                    _setSleepTimer(min);
                    Navigator.pop(context);
                  },
                  child: Container(
                    width: 70,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: RecColors.iconBackground(context),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: RecColors.iconBorder(context),
                      ),
                    ),
                    child: Text(
                      context.tr.radioMinutesShort(min),
                      style: GoogleFonts.cairo(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: RecColors.textSecondary(context),
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            if (hasActiveSleepTimer)
              GestureDetector(
                onTap: () {
                  AudioCoordinator().setSleepTimer(null);
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        context.tr.radioTimerCancelled,
                        style: GoogleFonts.cairo(),
                      ),
                      backgroundColor: Colors.grey,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Text(
                    context.tr.radioCancelCurrentTimer,
                    style: GoogleFonts.cairo(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.red,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _setSleepTimer(int minutes) {
    AudioCoordinator().setSleepTimer(Duration(minutes: minutes));

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr.radioWillStopAfterMinutes(minutes),
          style: GoogleFonts.cairo(),
        ),
        backgroundColor: widget.primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ط§ظ„ظ…ط´ط§ط±ظƒط©
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  void _shareCurrentTrack() {
    final playlist = context.read<PlaylistService>();
    final current = widget.fromPlaylist ? playlist.currentItem : null;
    final title = current?.title ?? widget.item.title;
    final subtitle = current?.subtitle ?? widget.item.subtitle;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: RecColors.cardBackground(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: RecColors.textHint(context),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.tr.radioShare,
              style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: RecColors.textPrimary(context),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: RecColors.primary(widget.primary, 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: RecColors.primary(widget.primary, 0.15),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr.radioListeningNowShareHeader,
                    style: GoogleFonts.cairo(
                      fontSize: 12,
                      color: RecColors.textSecondary(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    title,
                    style: GoogleFonts.cairo(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: RecColors.textPrimary(context),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.cairo(
                      fontSize: 12,
                      color: RecColors.textSecondary(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      context.tr.radioInfoCopied,
                      style: GoogleFonts.cairo(),
                    ),
                    backgroundColor: widget.primary,
                    behavior: SnackBarBehavior.floating,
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
                      RecColors.primary(widget.primary, 0.8),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.copy_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.tr.radioCopyInfo,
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
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
  // ظ‚ط³ظ… ط§ظ„طھط­ظ…ظٹظ„
  // â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

  Widget _buildDownloadSection(bool isTablet) {
    final audioUrl = widget.item.audioUrl?.trim() ?? '';
    final videoUrl = (widget.videoUrl ?? widget.item.videoUrl)?.trim() ?? '';
    final videoSource = widget.videoSource ?? widget.item.videoSource;

    final isSharedMp4 = DownloadProgressInfo.isSharedMp4Media(
      audioUrl: audioUrl,
      videoUrl: videoUrl,
      videoSource: videoSource,
    );
    final hasDirectVideo =
        videoUrl.isNotEmpty &&
        videoSource != VideoSource.youtube &&
        VideoCacheManager.isNetworkUrl(videoUrl);

    // Case 1: Shared .mp4 URL -> route exclusively through VideoDownloadService
    if (isSharedMp4) {
      final targetUrl =
          (hasDirectVideo && videoUrl.isNotEmpty) ? videoUrl : audioUrl;
      if (targetUrl.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: _VideoDownloadSectionCard(
          url: targetUrl,
          title: widget.item.title,
          subtitle: widget.item.subtitle,
          label: 'تحميل المقطع (صوت + فيديو)',
          primary: widget.primary,
          onConfirmDelete: (videoDl, videoId) => _confirmVideoDelete(videoDl, videoId),
        ),
      );
    }

    // Case 2: Distinct audioUrl + direct non-YouTube videoUrl
    if (audioUrl.isNotEmpty && hasDirectVideo && audioUrl != videoUrl) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildAudioDownloadBlock(
              isTablet,
              customHint: 'تحميل الصوت فقط',
            ),
            const SizedBox(height: 10),
            _VideoDownloadSectionCard(
              url: videoUrl,
              title: widget.item.title,
              subtitle: widget.item.subtitle,
              label: 'تحميل الفيديو',
              primary: widget.primary,
              onConfirmDelete:
                  (videoDl, videoId) => _confirmVideoDelete(videoDl, videoId),
            ),
          ],
        ),
      );
    }

    // Case 3: Audio-only item
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: _buildAudioDownloadBlock(isTablet),
    );
  }

  Widget _buildAudioDownloadBlock(bool isTablet, {String? customHint}) {
    final itemId = ItemDownloadService.itemIdFromRecitationItem(widget.item);

    return Consumer<ItemDownloadService>(
      builder: (_, service, __) {
        final isDownloaded = service.isDownloaded(itemId);
        final localPath = service.getLocalPath(itemId);
        final info = service.getProgressInfo(itemId);
        final trackedInfo =
            (info != null && info.isTrackedActive) ? info : null;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (trackedInfo != null) ...[
              UnifiedDownloadProgressCard(
                info: trackedInfo,
                primary: widget.primary,
                onPause: () => service.pauseDownload(itemId),
                onResume: () => service.resumeDownload(itemId),
                onCancel: () => service.cancelDownload(itemId),
              ),
            ] else if (!widget.isLocal && !isDownloaded) ...[
              _AudioDownloadInvite(
                item: widget.item,
                primary: widget.primary,
                isTablet: isTablet,
                customLabel: customHint,
              ),
            ],

            if (isDownloaded && localPath != null) ...[
              _buildSavePath(localPath, service, itemId, isTablet),
            ],
          ],
        );
      },
    );
  }

  void _confirmVideoDelete(VideoDownloadService videoDl, String videoId) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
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
          context.tr.radioDeleteVideoConfirm,
          style: GoogleFonts.cairo(color: RecColors.textSecondary(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              context.tr.cancel,
              style: GoogleFonts.cairo(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              videoDl.deleteDownload(videoId);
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

  Widget _buildSavePath(
      String localPath,
      ItemDownloadService service,
      String itemId,
      bool isTablet,
      ) {
    final displayPath = _getDisplayPath(localPath);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.folder_rounded,
                color: Colors.green,
                size: 14,
              ),
              const SizedBox(width: 6),
              Text(
                context.tr.radioSavedOnDevice,
                style: GoogleFonts.cairo(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.green,
                ),
              ),
              const Spacer(),
              FutureBuilder<String>(
                future: service.getFileSize(itemId),
                builder: (_, snap) => Text(
                  snap.data ?? '...',
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    color: Colors.green.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  displayPath,
                  style: GoogleFonts.poppins(
                    fontSize: 10,
                    color: RecColors.textHint(context),
                    height: 1.4,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _confirmDelete(service, itemId),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.delete_rounded,
                        color: Colors.red,
                        size: 12,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        context.tr.radioDelete,
                        style: GoogleFonts.cairo(
                          fontSize: 10,
                          color: Colors.red,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _getDisplayPath(String fullPath) {
    final parts = fullPath.split('/');
    if (parts.length > 4) {
      return '.../${parts.sublist(parts.length - 3).join('/')}';
    }
    return fullPath;
  }

  void _confirmDelete(ItemDownloadService service, String itemId) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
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
          context.tr.radioDeleteItemConfirm(widget.item.title),
          style: GoogleFonts.cairo(color: RecColors.textSecondary(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              context.tr.cancel,
              style: GoogleFonts.cairo(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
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

  String _formatDuration(Duration d) {
    if (d.inHours > 0) {
      return '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    return '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }
}

// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ
// ط±ط³ط§ظ… ط§ظ„ط®ظ„ظپظٹط©
// â•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گâ•گ

class _PlayerBgPainter extends CustomPainter {
  final double progress;
  final Color primary;
  final Color gold;
  final List<Color> backgroundColors;

  _PlayerBgPainter({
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
    for (int i = 0; i < 3; i++) {
      final phase = (progress + i * 0.33) % 1.0;
      final x = size.width * (0.2 + 0.6 * sin(phase * 2 * pi + i * 1.3));
      final y = size.height * (0.1 + 0.3 * cos(phase * 2 * pi + i * 1.7));
      final r = 120.0 + 60.0 * sin(phase * pi + i);

      glow.shader = RadialGradient(
        colors: [
          (i.isEven ? primary : gold).withValues(alpha: 0.06),
          Colors.transparent,
        ],
      ).createShader(
        Rect.fromCircle(center: Offset(x, y), radius: r),
      );

      canvas.drawCircle(Offset(x, y), r, glow);
    }
  }

  @override
  bool shouldRepaint(covariant _PlayerBgPainter old) {
    return old.progress != progress ||
        old.primary != primary ||
        old.gold != gold ||
        old.backgroundColors != backgroundColors;
  }
}

class _RecPlayerUiState {
  final bool isPlaying;
  final bool isBuffering;
  final String? error;

  const _RecPlayerUiState({
    required this.isPlaying,
    required this.isBuffering,
    this.error,
  });

  @override
  bool operator ==(Object other) {
    return other is _RecPlayerUiState &&
        other.isPlaying == isPlaying &&
        other.isBuffering == isBuffering &&
        other.error == error;
  }

  @override
  int get hashCode => Object.hash(isPlaying, isBuffering, error);
}

class _AudioDownloadInvite extends StatefulWidget {
  final RecitationItem item;
  final Color primary;
  final bool isTablet;
  final String? customLabel;

  const _AudioDownloadInvite({
    required this.item,
    required this.primary,
    required this.isTablet,
    this.customLabel,
  });

  @override
  State<_AudioDownloadInvite> createState() => _AudioDownloadInviteState();
}

class _AudioDownloadInviteState extends State<_AudioDownloadInvite> {
  int? _size;
  Timer? _sizeDelayTimer;
  VoidCallback? _coordinatorListener;
  bool _sizeRequested = false;

  @override
  void initState() {
    super.initState();
    _initSize();
  }

  @override
  void didUpdateWidget(covariant _AudioDownloadInvite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.audioUrl != widget.item.audioUrl) {
      _cancelPendingSizeProbe();
      _size = null;
      _sizeRequested = false;
      _initSize();
    }
  }

  @override
  void dispose() {
    _cancelPendingSizeProbe();
    super.dispose();
  }

  void _cancelPendingSizeProbe() {
    _sizeDelayTimer?.cancel();
    _sizeDelayTimer = null;
    final listener = _coordinatorListener;
    if (listener != null) {
      AudioCoordinator().removeListener(listener);
      _coordinatorListener = null;
    }
  }

  void _initSize() {
    final url = widget.item.audioUrl;
    if (url == null || url.isEmpty) return;

    final cached = VideoSizeService().getCachedSizeSync(url);
    if (cached != null) {
      _size = cached;
      return;
    }

    // عدم منافسة تدفق الصوت أثناء البداية: الانتظار 8 ثوانٍ حتى يستقر التشغيل بدون buffering
    _sizeDelayTimer = Timer(const Duration(seconds: 8), () {
      _sizeDelayTimer = null;
      if (!mounted || _sizeRequested) return;
      _tryFetchSizeIfStable(url);
    });
  }

  void _tryFetchSizeIfStable(String url) {
    if (!mounted || _sizeRequested) return;
    final coordinator = AudioCoordinator();
    if (coordinator.isCurrentlyPlaying && !coordinator.isCurrentlyBuffering) {
      _sizeRequested = true;
      _cancelPendingSizeProbe();
      unawaited(_fetchSize(url));
      return;
    }

    if (_coordinatorListener == null) {
      void onAudioStateChanged() {
        if (!mounted || _sizeRequested) {
          _cancelPendingSizeProbe();
          return;
        }
        final c = AudioCoordinator();
        if (c.isCurrentlyPlaying && !c.isCurrentlyBuffering) {
          _sizeRequested = true;
          _cancelPendingSizeProbe();
          unawaited(_fetchSize(url));
        }
      }

      _coordinatorListener = onAudioStateChanged;
      coordinator.addListener(onAudioStateChanged);
    }
  }

  Future<void> _fetchSize(String url) async {
    final size = await VideoSizeService().getSize(url);
    if (mounted && size != null && widget.item.audioUrl == url) {
      setState(() => _size = size);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.blue.withValues(alpha: 0.15)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_download_rounded,
            color: Colors.blue.withValues(alpha: 0.7),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.customLabel ?? context.tr.radioDownloadItemOfflineHint,
                  style: GoogleFonts.cairo(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.blue,
                  ),
                ),
                Row(
                  children: [
                    Text(
                      '${context.tr.radioSizeLabel}: ',
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        color: Colors.blue.withValues(alpha: 0.6),
                      ),
                    ),
                    Text(
                      _size != null
                          ? VideoSizeService.formatBytes(_size)
                          : context.tr.radioChecking,
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Colors.blue.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          RecItemDownloadButton(
            item: widget.item,
            primary: widget.primary,
            isTablet: widget.isTablet,
          ),
        ],
      ),
    );
  }
}

class _VideoDownloadSectionCard extends StatelessWidget {
  final String url;
  final String title;
  final String subtitle;
  final String label;
  final Color primary;
  final void Function(VideoDownloadService service, String videoId)
  onConfirmDelete;

  const _VideoDownloadSectionCard({
    required this.url,
    required this.title,
    required this.subtitle,
    required this.label,
    required this.primary,
    required this.onConfirmDelete,
  });

  @override
  Widget build(BuildContext context) {
    final videoId = VideoDownloadService.videoIdFromUrl(url);

    return Consumer<VideoDownloadService>(
      builder: (_, videoDl, __) {
        final info = videoDl.getProgressInfo(videoId);
        final isDownloaded = videoDl.isDownloaded(videoId);
        final trackedInfo =
            (info != null && info.isTrackedActive) ? info : null;

        if (trackedInfo != null) {
          return UnifiedDownloadProgressCard(
            info: trackedInfo,
            primary: primary,
            onPause: () => videoDl.pauseDownload(videoId),
            onResume: () => videoDl.resumeDownload(videoId),
            onCancel: () => videoDl.cancelDownload(videoId),
          );
        }

        if (isDownloaded) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.download_done_rounded,
                  color: Colors.green,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'محفوظ على الجهاز (MP4)',
                        style: GoogleFonts.cairo(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.green,
                        ),
                      ),
                      FutureBuilder<String>(
                        future: videoDl.getFileSize(videoId),
                        builder: (_, snap) => Text(
                          snap.data ?? '...',
                          style: GoogleFonts.cairo(
                            fontSize: 10.5,
                            color: Colors.green.withValues(alpha: 0.75),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () => onConfirmDelete(videoDl, videoId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.delete_rounded,
                          color: Colors.red,
                          size: 13,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          context.tr.radioDelete,
                          style: GoogleFonts.cairo(
                            fontSize: 10,
                            color: Colors.red,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final cachedSize = VideoSizeService().getCachedSizeSync(url);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: primary.withValues(alpha: 0.2)),
          ),
          child: Row(
            children: [
              Icon(Icons.video_library_rounded, color: primary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: GoogleFonts.cairo(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: RecColors.textPrimary(context),
                      ),
                    ),
                    Text(
                      cachedSize != null
                          ? '${context.tr.radioSizeLabel}: ${VideoSizeService.formatBytes(cachedSize)}'
                          : 'MP4 للاستماع والمشاهدة بدون إنترنت',
                      style: GoogleFonts.cairo(
                        fontSize: 10,
                        color: RecColors.textSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () {
                  videoDl.downloadVideo(
                    videoUrl: url,
                    title: title,
                    subtitle: subtitle,
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: primary.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.download_rounded, size: 14, color: primary),
                      const SizedBox(width: 4),
                      Text(
                        context.tr.radioDownloadBtn,
                        style: GoogleFonts.cairo(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}