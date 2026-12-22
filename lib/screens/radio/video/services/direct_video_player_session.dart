// lib/screens/radio/video/services/direct_video_player_session.dart

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../channels/services/channels_prefetch_service.dart';
import '../../data/recitation_categories_data.dart';
import '../../models/radio_station.dart';
import '../../widgets_recitations_screen/services/duration_cache_service.dart';
import 'smart_video_controller.dart';
import 'video_size_service.dart';

enum DirectVideoSourceType {
  none,
  videoPlayer,
  recItemVideo,
  videoFeed,
}

/// Snapshot of the transferred non-YouTube video session returned when
/// expanding from the floating mini-player back into its exact source screen.
class DirectVideoExpandPayload {
  final DirectVideoSourceType sourceType;
  final SmartVideoController controller;
  final Color primaryColor;

  // Shared display item
  final RecitationSubItem item;

  // VideoPlayerScreen metadata
  final bool isLocal;

  // RecItemPlayerScreen metadata
  final RecitationItem? recItem;
  final IslamicRadioStation? station;
  final bool fromPlaylist;
  final String? videoUrl;
  final VideoSource? videoSource;
  final bool initialVideoTab;

  // VideoFeedScreen metadata
  final List<RecitationSubItem> feedVideos;
  final int feedIndex;
  final String feedCategoryTitle;

  const DirectVideoExpandPayload({
    required this.sourceType,
    required this.controller,
    required this.primaryColor,
    required this.item,
    this.isLocal = false,
    this.recItem,
    this.station,
    this.fromPlaylist = false,
    this.videoUrl,
    this.videoSource,
    this.initialVideoTab = true,
    this.feedVideos = const [],
    this.feedIndex = 0,
    this.feedCategoryTitle = '',
  });
}

/// Global floating mini-player session for non-YouTube (Media3 ExoPlayer)
/// videos. Holds ownership of a live [SmartVideoController] across minimize
/// and expand transitions so zero reload or re-buffering occurs.
class DirectVideoPlayerSession extends ChangeNotifier {
  static final DirectVideoPlayerSession _instance =
      DirectVideoPlayerSession._internal();
  factory DirectVideoPlayerSession() => _instance;
  DirectVideoPlayerSession._internal();

  DirectVideoSourceType _sourceType = DirectVideoSourceType.none;
  SmartVideoController? _controller;
  Color _primaryColor = const Color(0xFF123C33);
  RecitationSubItem? _item;

  // Source-specific restoration metadata
  bool _isLocal = false;
  RecitationItem? _recItem;
  IslamicRadioStation? _station;
  bool _fromPlaylist = false;
  String? _videoUrl;
  VideoSource? _videoSource;
  bool _initialVideoTab = true;

  List<RecitationSubItem> _feedVideos = const [];
  int _feedIndex = 0;
  String _feedCategoryTitle = '';

  /// Optional paired-audio cleanup (used when minimized from AudioVideoSwiper
  /// so tapping X on the mini-player also stops the paused reserved audio).
  VoidCallback? _onCloseCleanup;

  bool _isVisible = false;
  bool _isTestMode = false;
  bool? _lastNotifiedPlaying;
  bool? _lastNotifiedBuffering;
  bool? _lastNotifiedHasError;

  // Getters
  DirectVideoSourceType get sourceType => _sourceType;
  SmartVideoController? get controller => _controller;
  Color get primaryColor => _primaryColor;
  RecitationSubItem? get item => _item;
  bool get isLocal => _isLocal;
  RecitationItem? get recItem => _recItem;
  IslamicRadioStation? get station => _station;
  bool get fromPlaylist => _fromPlaylist;
  String? get videoUrl => _videoUrl;
  VideoSource? get videoSource => _videoSource;
  bool get initialVideoTab => _initialVideoTab;
  List<RecitationSubItem> get feedVideos => _feedVideos;
  int get feedIndex => _feedIndex;
  String get feedCategoryTitle => _feedCategoryTitle;

  bool get isActive => _isVisible && _controller != null;
  bool get isVisible => isActive;
  bool get isPlaying => _controller?.value.isPlaying ?? false;
  bool get isBuffering => _controller?.value.isBuffering ?? false;
  String get title => _item?.title ?? '';
  String get subtitle => _item?.subtitle ?? '';

  @visibleForTesting
  void configureForTest({bool testMode = true}) {
    _isTestMode = testMode;
  }

  @visibleForTesting
  void resetForTesting() {
    final c = _controller;
    _detachControllerListener(c);
    _clearFields();
    if (c != null && !c.isDisposed) {
      unawaited(c.dispose());
    }
    _isTestMode = false;
    notifyListeners();
  }

  void _onControllerChanged() {
    if (!isActive) return;
    final v = _controller?.value;
    if (v == null) return;
    // Position/buffered ticks are consumed directly inside _DirectMiniCardBody's
    // ListenableBuilder so the outer overlay shell does not rebuild 4x/sec.
    if (v.isPlaying == _lastNotifiedPlaying &&
        v.isBuffering == _lastNotifiedBuffering &&
        v.hasError == _lastNotifiedHasError) {
      return;
    }
    _lastNotifiedPlaying = v.isPlaying;
    _lastNotifiedBuffering = v.isBuffering;
    _lastNotifiedHasError = v.hasError;
    notifyListeners();
  }

  void _attachControllerListener(SmartVideoController c) {
    c.addListener(_onControllerChanged);
  }

  void _detachControllerListener(SmartVideoController? c) {
    c?.removeListener(_onControllerChanged);
  }

  void _disposePreviousIfDifferent(SmartVideoController nextController) {
    final prev = _controller;
    final prevCleanup = _onCloseCleanup;
    _onCloseCleanup = null;

    if (prev != null && !identical(prev, nextController)) {
      _detachControllerListener(prev);
      if (!prev.isDisposed) {
        unawaited(prev.dispose());
      }
      if (prevCleanup != null) {
        prevCleanup();
      }
    } else if (prev != null) {
      _detachControllerListener(prev);
    }
  }

  void _clearFields() {
    _sourceType = DirectVideoSourceType.none;
    _controller = null;
    _item = null;
    _isLocal = false;
    _recItem = null;
    _station = null;
    _fromPlaylist = false;
    _videoUrl = null;
    _videoSource = null;
    _initialVideoTab = true;
    _feedVideos = const [];
    _feedIndex = 0;
    _feedCategoryTitle = '';
    _onCloseCleanup = null;
    _isVisible = false;
    _lastNotifiedPlaying = null;
    _lastNotifiedBuffering = null;
    _lastNotifiedHasError = null;
  }

  void _prepareMiniSession(SmartVideoController controller) {
    if (!_isTestMode) {
      DurationCacheService().cancelBackgroundProbes();
      RecitationCategoriesData.pauseBackgroundSync();
      ChannelsPrefetchService.pauseForActiveMedia();
      VideoSizeService().pauseForActiveMedia();
    }
    _lastNotifiedPlaying = controller.value.isPlaying;
    _lastNotifiedBuffering = controller.value.isBuffering;
    _lastNotifiedHasError = controller.value.hasError;
    _attachControllerListener(controller);
    _isVisible = true;
    notifyListeners();
  }

  /// Minimizes a live [VideoPlayerScreen] controller into the floating PiP.
  void minimizeFromVideoPlayer({
    required SmartVideoController controller,
    required RecitationSubItem item,
    required Color primary,
    bool isLocal = false,
  }) {
    _disposePreviousIfDifferent(controller);

    _sourceType = DirectVideoSourceType.videoPlayer;
    _controller = controller;
    _item = item;
    _primaryColor = primary;
    _isLocal = isLocal;
    _recItem = null;
    _station = null;
    _fromPlaylist = false;
    _videoUrl = item.videoUrl;
    _videoSource = item.videoSource;
    _initialVideoTab = true;
    _feedVideos = const [];
    _feedIndex = 0;
    _feedCategoryTitle = '';
    _onCloseCleanup = null;
    _prepareMiniSession(controller);
  }

  /// Minimizes a live [RecItemPlayerScreen] video-tab controller into the
  /// floating PiP while keeping paired audio paused & ready.
  /// [onCloseCleanup] is called ONLY when the user closes the mini-player via X.
  void minimizeFromRecItem({
    required SmartVideoController controller,
    required RecitationSubItem item,
    required RecitationItem recItem,
    required IslamicRadioStation station,
    required Color primary,
    required bool isLocal,
    required bool fromPlaylist,
    String? videoUrl,
    VideoSource? videoSource,
    bool initialVideoTab = true,
    VoidCallback? onCloseCleanup,
  }) {
    _disposePreviousIfDifferent(controller);

    _sourceType = DirectVideoSourceType.recItemVideo;
    _controller = controller;
    _item = item;
    _primaryColor = primary;
    _isLocal = isLocal;
    _recItem = recItem;
    _station = station;
    _fromPlaylist = fromPlaylist;
    _videoUrl = videoUrl ?? item.videoUrl;
    _videoSource = videoSource ?? item.videoSource;
    _initialVideoTab = initialVideoTab;
    _feedVideos = const [];
    _feedIndex = 0;
    _feedCategoryTitle = '';
    _onCloseCleanup = onCloseCleanup;
    _prepareMiniSession(controller);
  }

  /// Minimizes a live [VideoFeedScreen] controller while preserving the entire
  /// playlist, active index, and category title for zero-reload resume.
  void minimizeFromVideoFeed({
    required SmartVideoController controller,
    required List<RecitationSubItem> videos,
    required int currentIndex,
    required String categoryTitle,
    required Color primary,
  }) {
    if (videos.isEmpty) return;
    final safeIdx = currentIndex.clamp(0, videos.length - 1);
    _disposePreviousIfDifferent(controller);

    _sourceType = DirectVideoSourceType.videoFeed;
    _controller = controller;
    _item = videos[safeIdx];
    _primaryColor = primary;
    _isLocal = false;
    _recItem = null;
    _station = null;
    _fromPlaylist = false;
    _videoUrl = videos[safeIdx].videoUrl;
    _videoSource = videos[safeIdx].videoSource;
    _initialVideoTab = true;
    _feedVideos = List<RecitationSubItem>.unmodifiable(videos);
    _feedIndex = safeIdx;
    _feedCategoryTitle = categoryTitle;
    _onCloseCleanup = null;
    _prepareMiniSession(controller);
  }

  /// Transfers ownership of the live controller and metadata back to the source
  /// screen WITHOUT disposing the controller or triggering paired-audio cleanup.
  DirectVideoExpandPayload? takePayloadForExpand() {
    final c = _controller;
    final currentItem = _item;
    if (!_isVisible || c == null || currentItem == null) return null;

    _detachControllerListener(c);

    final payload = DirectVideoExpandPayload(
      sourceType: _sourceType,
      controller: c,
      primaryColor: _primaryColor,
      item: currentItem,
      isLocal: _isLocal,
      recItem: _recItem,
      station: _station,
      fromPlaylist: _fromPlaylist,
      videoUrl: _videoUrl,
      videoSource: _videoSource,
      initialVideoTab: _initialVideoTab,
      feedVideos: _feedVideos,
      feedIndex: _feedIndex,
      feedCategoryTitle: _feedCategoryTitle,
    );

    _clearFields();
    notifyListeners();
    return payload;
  }

  Future<void> togglePlayPause() async {
    final c = _controller;
    if (c == null || c.isDisposed) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (!_isTestMode) {
        DurationCacheService().cancelBackgroundProbes();
        RecitationCategoriesData.pauseBackgroundSync();
        ChannelsPrefetchService.pauseForActiveMedia();
        VideoSizeService().pauseForActiveMedia();
      }
      await c.play();
    }
    notifyListeners();
  }

  /// Closes the floating mini-player immediately, disposing the live video
  /// controller (0 KB/s network immediately) and optionally clearing paired
  /// paused audio reserved by AudioVideoSwiper.
  ///
  /// When [resumeProbes] is omitted, background duration probes are resumed
  /// only if [clearPairedAudio] is true (i.e. explicit user close, not handoff
  /// to another active audio/video/YouTube player).
  Future<void> close({
    bool clearPairedAudio = true,
    bool? resumeProbes,
  }) async {
    final c = _controller;
    final cleanup = _onCloseCleanup;
    if (c == null && !_isVisible && cleanup == null) return;

    final shouldResumeProbes = resumeProbes ?? clearPairedAudio;

    _detachControllerListener(c);
    _clearFields();
    notifyListeners();

    if (c != null && !c.isDisposed) {
      try {
        await c.pause();
      } catch (_) {}
      try {
        await c.dispose();
      } catch (_) {}
    }

    if (clearPairedAudio && cleanup != null) {
      cleanup();
    }

    if (shouldResumeProbes && !_isTestMode) {
      DurationCacheService().resumeBackgroundProbes();
      RecitationCategoriesData.resumeBackgroundSync();
      ChannelsPrefetchService.resumeAfterMedia();
      VideoSizeService().resumeAfterMedia();
    }
  }

  /// Safe synchronous-triggered hook used by AudioCoordinator / YouTubePlayerSession
  /// to comply with the single-active-player rule without risking deadlocks.
  void closeIfActive({
    bool clearPairedAudio = true,
    bool? resumeProbes,
  }) {
    if (!isActive && _controller == null) return;
    unawaited(
      close(
        clearPairedAudio: clearPairedAudio,
        resumeProbes: resumeProbes ?? false,
      ),
    );
  }
}
