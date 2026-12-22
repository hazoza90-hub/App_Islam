// lib/screens/radio/services/audio_coordinator.dart

import 'dart:async';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../../../services/native_adhan_bridge.dart';
import '../../channels/services/channels_prefetch_service.dart';
import '../data/quran_data.dart';
import '../data/radio_data.dart';
import '../data/recitation_categories_data.dart';
import '../models/player_snapshot.dart';
import '../models/radio_station.dart';
import '../video/services/direct_video_player_session.dart';
import '../video/services/playback_position_service.dart';
import '../video/services/video_cache_manager.dart';
import '../video/services/video_size_service.dart';
import '../video/services/youtube_player_session.dart';
import '../widgets_recitations_screen/services/duration_cache_service.dart';
import '../widgets_recitations_screen/services/playlist_service.dart';
import 'Radio_Intillegence.dart';
import 'listening_history_service.dart';
import 'offline_radio_service.dart';
import 'online_surah_service.dart';
import 'radio_audio_handler.dart';

enum ActivePlayer { none, online, offlineRadio, onlineSurah }

class AudioCoordinator extends ChangeNotifier {
  static final AudioCoordinator _instance = AudioCoordinator._internal();
  factory AudioCoordinator() => _instance;
  AudioCoordinator._internal() {
    // ✅ استمع لتغييرات كل service وأبلغ المستمعين
    _onlineRadio.addListener(_onServiceChanged);
    _offlineRadio.addListener(_onServiceChanged);
    _onlineSurah.addListener(_onServiceChanged);
  }

  void _onServiceChanged() {
    notifyListeners();
    _audioHandler?.syncFromCoordinator(this);
  }

  final RadioIntillegence _onlineRadio = RadioIntillegence();
  final OfflineRadioService _offlineRadio = OfflineRadioService();
  final OnlineSurahService _onlineSurah = OnlineSurahService();

  ActivePlayer _activePlayer = ActivePlayer.none;
  Future<void>? _initFuture;
  bool _isSwitching = false;
  bool _usesPlaylist = false;
  bool _autoPlayPlaylist = true;
  bool _pausedByInterruption = false;
  double _playbackSpeed = 1.0;
  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;
  List<String>? _lastFailoverUrls;
  Duration? _lastFailoverTimeout;
  AudioSession? _audioSession;
  StreamSubscription<void>? _noisySub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  VoidCallback? _adhanListener;
  RadioAudioHandler? _audioHandler;

  ActivePlayer get activePlayer => _activePlayer;
  RadioIntillegence get onlineRadio => _onlineRadio;
  OfflineRadioService get offlineRadio => _offlineRadio;
  OnlineSurahService get onlineSurah => _onlineSurah;
  bool get autoPlayPlaylist => _autoPlayPlaylist;
  double get playbackSpeed => _playbackSpeed;

  int _requestId = 0;

  bool _isLatest(int requestId) => requestId == _requestId;

  Future<void> init() {
    return _initFuture ??= _doInit().catchError((Object e, StackTrace st) {
      _initFuture = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<void> _doInit() async {

    await Future.wait([
      _onlineRadio.init(),
      _offlineRadio.init(),
      _onlineSurah.init(),
    ]);

    try {
      final session = await AudioSession.instance;
      _audioSession = session;
      await session.configure(const AudioSessionConfiguration.music());
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        unawaited(pauseActive());
      });
      _interruptionSub = session.interruptionEventStream.listen((event) {
        if (event.begin) {
          _pausedByInterruption = isCurrentlyPlaying;
          if (_pausedByInterruption) {
            unawaited(pauseActive());
          }
        } else {
          final shouldResume =
              _pausedByInterruption &&
              event.type == AudioInterruptionType.pause &&
              NativeAdhanBridge.playbackState.value['isPlaying'] != true &&
              _activePlayer != ActivePlayer.none;
          _pausedByInterruption = false;
          if (shouldResume) {
            unawaited(resumeActive());
          }
        }
      });
    } catch (e) {
      debugPrint('⚠️ AudioCoordinator AudioSession init error: $e');
    }

    NativeAdhanBridge.initPlaybackListener();
    _adhanListener = () {
      if (NativeAdhanBridge.playbackState.value['isPlaying'] == true &&
          _activePlayer != ActivePlayer.none) {
        _pausedByInterruption = false;
        unawaited(pauseActive());
      }
    };
    NativeAdhanBridge.playbackState.addListener(_adhanListener!);

    _onlineRadio.onTrackCompleted = () {
      if (_activePlayer == ActivePlayer.online &&
          _usesPlaylist &&
          _autoPlayPlaylist) {
        unawaited(playNextInPlaylist());
      }
    };

    try {
      _audioHandler = await RadioAudioHandler.ensureInitialized();
      _audioHandler?.attachCoordinator(this);
    } catch (e) {
      debugPrint('⚠️ AudioCoordinator RadioAudioHandler init error: $e');
    }
  }

  void setAutoPlayPlaylist(bool value) {
    if (_autoPlayPlaylist == value) return;
    _autoPlayPlaylist = value;
    notifyListeners();
  }

  Future<void> _activateAudioSession() async {
    try {
      final session = _audioSession ?? await AudioSession.instance;
      _audioSession = session;
      await session.setActive(true);
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════
  // ✅ Snapshot موحد للمشغل الحالي
  // ══════════════════════════════════════════════════════

  PlayerSnapshot get snapshot {
    switch (_activePlayer) {
      case ActivePlayer.online:
        final station = _onlineRadio.currentStation;
        if (station == null) return PlayerSnapshot.empty;
        final isKnownRadio =
            RadioStationsData.byId(station.id) != null ||
            station.id == RadioIntillegence.quranRadioStationId;
        final canNavigate =
            _usesPlaylist || RadioStationsData.byId(station.id) != null;
        final isLive =
            !_usesPlaylist &&
            !_onlineRadio.isCurrentSourceLocal &&
            isKnownRadio;
        return PlayerSnapshot(
          hasActivePlayer: true,
          name: station.name,
          subtitle: station.category,
          emoji: station.iconEmoji,
          imageUrl: station.imageUrl,
          imageAsset: station.imageAsset,
          isPlaying: _onlineRadio.isPlaying,
          isBuffering: _onlineRadio.isBuffering,
          isOnline: !_onlineRadio.isCurrentSourceLocal,
          isLiveStream: isLive,
          sourceKey: 'online',
          error: _onlineRadio.error,
          canGoNext: canNavigate,
          canGoPrevious: canNavigate,
        );

      case ActivePlayer.offlineRadio:
        final station = _offlineRadio.currentStation;
        if (station == null) return PlayerSnapshot.empty;
        return PlayerSnapshot(
          hasActivePlayer: true,
          name:
              _offlineRadio.currentSurahName.isNotEmpty
                  ? _offlineRadio.currentSurahName
                  : station.name,
          subtitle: station.name,
          emoji: station.iconEmoji,
          imageUrl: station.imageUrl,
          imageAsset: station.imageAsset,
          isPlaying: _offlineRadio.isPlaying,
          isBuffering: false,
          isOnline: false,
          sourceKey: 'offline',
          canGoNext: _offlineRadio.totalSurahs > 1,
          canGoPrevious: _offlineRadio.totalSurahs > 1,
        );

      case ActivePlayer.onlineSurah:
        final station = _onlineSurah.currentStation;
        if (station == null) return PlayerSnapshot.empty;
        return PlayerSnapshot(
          hasActivePlayer: true,
          name: _onlineSurah.currentSurahName,
          subtitle: station.name,
          emoji: station.iconEmoji,
          imageUrl: station.imageUrl,
          imageAsset: station.imageAsset,
          isPlaying: _onlineSurah.isPlaying,
          isBuffering: _onlineSurah.isBuffering,
          isOnline: true,
          sourceKey: 'onlineSurah',
          error: _onlineSurah.error,
          canGoNext: true,
          canGoPrevious: true,
        );

      case ActivePlayer.none:
        return PlayerSnapshot.empty;
    }
  }

  bool get hasActivePlayer =>
      _activePlayer != ActivePlayer.none ||
      _onlineRadio.currentStation != null ||
      _offlineRadio.currentStation != null ||
      _onlineSurah.currentStation != null;
  String get currentName => snapshot.name;
  String get currentSubtitle => snapshot.subtitle;
  String get currentEmoji => snapshot.emoji;
  bool get isCurrentlyPlaying => snapshot.isPlaying;
  bool get isCurrentlyBuffering => snapshot.isBuffering;
  DateTime? get sleepEndsAt => _sleepEndsAt;
  IslamicRadioStation? get activeStation => switch (_activePlayer) {
    ActivePlayer.online => _onlineRadio.currentStation,
    ActivePlayer.offlineRadio => _offlineRadio.currentStation,
    ActivePlayer.onlineSurah => _onlineSurah.currentStation,
    ActivePlayer.none => null,
  };
  Duration get position => switch (_activePlayer) {
    ActivePlayer.online => _onlineRadio.position,
    ActivePlayer.offlineRadio => _offlineRadio.position,
    ActivePlayer.onlineSurah => _onlineSurah.position,
    ActivePlayer.none => Duration.zero,
  };
  Duration get duration => switch (_activePlayer) {
    ActivePlayer.online =>
      snapshot.isLiveStream ? Duration.zero : _onlineRadio.duration,
    ActivePlayer.offlineRadio => _offlineRadio.duration,
    ActivePlayer.onlineSurah => _onlineSurah.duration,
    ActivePlayer.none => Duration.zero,
  };
  Duration get bufferedPosition => switch (_activePlayer) {
    ActivePlayer.online =>
      snapshot.isLiveStream
          ? Duration.zero
          : (_onlineRadio.isCurrentSourceLocal
              ? _onlineRadio.duration
              : _onlineRadio.bufferedPosition),
    ActivePlayer.offlineRadio => _offlineRadio.duration,
    ActivePlayer.onlineSurah => _onlineSurah.bufferedPosition,
    ActivePlayer.none => Duration.zero,
  };

  Future<void> _runSwitch(
    Future<void> Function(int requestId) action, {
    bool activateSessionInAction = false,
  }) async {
    await init();
    final requestId = ++_requestId;
    _isSwitching = true;
    _pausedByInterruption = false;
    _lastFailoverUrls = null;
    _lastFailoverTimeout = null;

    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    DirectVideoPlayerSession().closeIfActive(clearPairedAudio: false);

    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }

    try {
      if (!_isLatest(requestId)) return;

      if (!activateSessionInAction) {
        await _activateAudioSession();
        if (!_isLatest(requestId)) return;
      }

      await action(requestId);
    } catch (e) {
      debugPrint('❌ AudioCoordinator _runSwitch: $e');

      if (_isLatest(requestId)) {
        _activePlayer = ActivePlayer.none;
        notifyListeners();
        _audioHandler?.syncFromCoordinator(this);
      }
    } finally {
      if (_isLatest(requestId)) {
        _isSwitching = false;
      }
    }
  }

  List<Future<void>> _stopIdleAwareFutures({
    bool stopOnlineRadio = false,
    bool stopOfflineRadio = false,
    bool stopOnlineSurah = false,
  }) {
    return <Future<void>>[
      if (stopOnlineRadio &&
          (_onlineRadio.currentStation != null || _onlineRadio.isPlaying))
        _quickStop(() => _onlineRadio.stop()),
      if (stopOfflineRadio &&
          (_offlineRadio.currentStation != null || _offlineRadio.isPlaying))
        _quickStop(() => _offlineRadio.stop()),
      if (stopOnlineSurah &&
          (_onlineSurah.currentStation != null || _onlineSurah.isPlaying))
        _quickStop(() => _onlineSurah.stop()),
    ];
  }

  /// Plays a live radio station through a fast failover list of HTTPS URLs.
  Future<void> playLiveRadioWithFailover({
    required IslamicRadioStation station,
    required List<String> urls,
    Duration perUrlTimeout = const Duration(seconds: 6),
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final stopFutures = _stopIdleAwareFutures(
        stopOfflineRadio: true,
        stopOnlineSurah: true,
      );

      await Future.wait(<Future<void>>[
        _activateAudioSession(),
        ...stopFutures,
      ]);

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.online;
      _lastFailoverUrls = List<String>.unmodifiable(urls);
      _lastFailoverTimeout = perUrlTimeout;
      _onServiceChanged();

      await _onlineRadio.playStation(
        station,
        fallbackUrls: urls,
        perUrlTimeout: perUrlTimeout,
      );

      if (!_isLatest(requestId)) return;

      _saveToHistory(station, 'radio');
      _onServiceChanged();
    }, activateSessionInAction: true);
  }

  // ══ تشغيل راديو أونلاين ══
  Future<void> playOnlineRadio(
    dynamic station, {
    Duration? initialPosition,
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final shouldResolvePos =
          initialPosition == null &&
          station is IslamicRadioStation &&
          RadioStationsData.byId(station.id) == null &&
          station.id != RadioIntillegence.quranRadioStationId;

      Duration? resolvedInitialPos = initialPosition;
      final stopFutures = _stopIdleAwareFutures(
        stopOfflineRadio: true,
        stopOnlineSurah: true,
      );

      await Future.wait(<Future<void>>[
        _activateAudioSession(),
        ...stopFutures,
        if (shouldResolvePos)
          _resolveSavedPosition(station.url).then((pos) {
            resolvedInitialPos = pos;
          }),
      ]);

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.online;
      _onServiceChanged();

      await _onlineRadio.playStation(
        station,
        initialPosition: resolvedInitialPos,
      );

      if (!_isLatest(requestId)) return;

      _saveToHistory(station, 'radio');
      _onServiceChanged();
    }, activateSessionInAction: true);
  }

  Future<Duration?> _resolveSavedPosition(String key) async {
    if (key.isEmpty) return null;
    final cached = VideoCacheManager().getSavedPosition(key);
    if (cached != null && cached.inSeconds > 3) return cached;
    final saved = await PlaybackPositionService().getPositionAsync(key);
    if (saved.inSeconds > 3) return saved;
    return null;
  }

  // ══ تشغيل راديو أوفلاين ══
  Future<void> playOfflineRadio(dynamic station) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final stops = _stopIdleAwareFutures(
        stopOnlineRadio: true,
        stopOnlineSurah: true,
      );
      if (stops.isNotEmpty) {
        await Future.wait(stops);
      }

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.offlineRadio;
      _onServiceChanged();

      await _offlineRadio.playRadioMode(station);

      if (!_isLatest(requestId)) return;

      _saveToHistory(station, 'radio');
      _onServiceChanged();
    });
  }

  // ══ تشغيل سورة أوفلاين ══
  Future<void> playOfflineSurah({
    required dynamic station,
    required int surahNumber,
    bool playAllFromHere = false,
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final stops = _stopIdleAwareFutures(
        stopOnlineRadio: true,
        stopOnlineSurah: true,
      );
      if (stops.isNotEmpty) {
        await Future.wait(stops);
      }

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.offlineRadio;
      _onServiceChanged();

      await _offlineRadio.playSingleSurah(
        station: station,
        surahNumber: surahNumber,
        playAllFromHere: playAllFromHere,
      );

      if (!_isLatest(requestId)) return;

      _saveToHistorySurah(station, surahNumber);
      _onServiceChanged();
    });
  }

  // ══ تشغيل سورة أونلاين ══
  Future<void> playOnlineSurah({
    required dynamic station,
    required int surahNumber,
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final stops = _stopIdleAwareFutures(
        stopOnlineRadio: true,
        stopOfflineRadio: true,
      );
      if (stops.isNotEmpty) {
        await Future.wait(stops);
      }

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.onlineSurah;
      _onServiceChanged();

      await _onlineSurah.playSurahOnline(
        station: station,
        surahNumber: surahNumber,
      );

      if (!_isLatest(requestId)) return;

      _saveToHistorySurah(station, surahNumber);
      _onServiceChanged();
    });
  }

  // ══ تشغيل سورة (محلي أو أونلاين) ══
  Future<void> playSurahTrack({
    required IslamicRadioStation station,
    required int surahNumber,
    required bool isLocal,
    String? localPath,
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final surah = QuranData.surahByNumber(surahNumber);
      final source =
          isLocal
              ? (localPath ?? '')
              : (station.surahStreamUrl(surahNumber) ?? '');

      if (source.isEmpty) return;

      final stops = _stopIdleAwareFutures(
        stopOfflineRadio: true,
        stopOnlineSurah: true,
      );
      if (stops.isNotEmpty) {
        await Future.wait(stops);
      }

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.online;
      _onServiceChanged();

      final tempStation = IslamicRadioStation(
        id: source.hashCode.abs(),
        name: 'سورة ${surah.name}',
        nameEn: surah.name,
        url: source,
        category: station.name,
        categoryEn: 'Surah',
        description: station.name,
        descriptionEn: station.name,
        iconEmoji: station.iconEmoji,
        imageUrl: station.imageUrl,
        imageAsset: station.imageAsset,
      );

      if (isLocal) {
        await _onlineRadio.playLocalFile(tempStation);
      } else {
        await _onlineRadio.playStation(tempStation);
      }

      if (!_isLatest(requestId)) return;

      _saveToHistorySurah(station, surahNumber);
      _onServiceChanged();
    });
  }

  // ══ تشغيل عنصر من القائمة ══
  Future<void> playPlaylistItem(dynamic item, {Duration? initialPosition}) {
    return _runSwitch((requestId) async {
      _usesPlaylist = true;
      if (!_isLatest(requestId)) return;

      final String positionKey =
          (item.audioUrl != null && (item.audioUrl as String).isNotEmpty)
              ? item.audioUrl as String
              : (item.localPath ?? '') as String;

      Duration? resolvedInitialPos = initialPosition;
      final stopFutures = _stopIdleAwareFutures(
        stopOfflineRadio: true,
        stopOnlineSurah: true,
      );

      await Future.wait(<Future<void>>[
        _activateAudioSession(),
        ...stopFutures,
        if (resolvedInitialPos == null)
          _resolveSavedPosition(positionKey).then((pos) {
            resolvedInitialPos = pos;
          }),
      ]);

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.online;
      _onServiceChanged();

      final station = IslamicRadioStation(
        id: (item.localPath ?? item.audioUrl).hashCode.abs(),
        name: item.title,
        nameEn: item.title,
        url: item.localPath ?? item.audioUrl,
        category: 'تلاوات',
        categoryEn: 'Recitations',
        description: item.subtitle,
        descriptionEn: item.subtitle,
        iconEmoji: item.emoji,
        imageUrl: item.imageUrl,
      );

      if (item.isLocal && item.localPath != null) {
        await _onlineRadio.playLocalFile(
          station,
          initialPosition: resolvedInitialPos,
        );
      } else {
        await _onlineRadio.playStation(
          station,
          initialPosition: resolvedInitialPos,
        );
      }

      if (!_isLatest(requestId)) return;

      _saveToHistory(station, 'recitation');
      _onServiceChanged();
    }, activateSessionInAction: true);
  }

  // ══ تشغيل ملف محلي ══
  Future<void> playLocalItem({
    required dynamic station,
    Duration? initialPosition,
  }) {
    return _runSwitch((requestId) async {
      _usesPlaylist = false;
      if (!_isLatest(requestId)) return;

      final stops = _stopIdleAwareFutures(
        stopOfflineRadio: true,
        stopOnlineSurah: true,
      );
      if (stops.isNotEmpty) {
        await Future.wait(stops);
      }

      if (!_isLatest(requestId)) return;

      Duration? resolvedInitialPos = initialPosition;
      if (resolvedInitialPos == null && station is IslamicRadioStation) {
        resolvedInitialPos = await _resolveSavedPosition(station.url);
      }

      if (!_isLatest(requestId)) return;

      _activePlayer = ActivePlayer.online;
      _onServiceChanged();

      await _onlineRadio.playLocalFile(
        station,
        initialPosition: resolvedInitialPos,
      );

      if (!_isLatest(requestId)) return;

      _saveToHistory(station, 'local');
      _onServiceChanged();
    });
  }

  // ══ إيقاف الكل ══
  Future<void> stopAll({bool includeMiniRadio = true}) async {
    final stops = _stopIdleAwareFutures(
      stopOnlineRadio: true,
      stopOfflineRadio: true,
      stopOnlineSurah: true,
    );
    if (_activePlayer == ActivePlayer.none && !_usesPlaylist && stops.isEmpty) {
      _lastFailoverUrls = null;
      _lastFailoverTimeout = null;
      if (!DirectVideoPlayerSession().isActive &&
          YouTubePlayerSession().isHidden) {
        DurationCacheService().resumeBackgroundProbes();
        RecitationCategoriesData.resumeBackgroundSync();
        ChannelsPrefetchService.resumeAfterMedia();
        VideoSizeService().resumeAfterMedia();
      }
      return;
    }

    _requestId++;
    _isSwitching = true;
    _pausedByInterruption = false;
    _lastFailoverUrls = null;
    _lastFailoverTimeout = null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;

    if (stops.isNotEmpty) {
      try {
        await Future.wait(stops);
      } catch (_) {}
    }

    _activePlayer = ActivePlayer.none;
    _usesPlaylist = false;
    _isSwitching = false;
    if (!DirectVideoPlayerSession().isActive &&
        YouTubePlayerSession().isHidden) {
      DurationCacheService().resumeBackgroundProbes();
      RecitationCategoriesData.resumeBackgroundSync();
      ChannelsPrefetchService.resumeAfterMedia();
      VideoSizeService().resumeAfterMedia();
    }
    _onServiceChanged();
  }

  Future<void> _quickStop(Future<void> Function() stopFn) async {
    try {
      await stopFn().timeout(
        const Duration(milliseconds: 2000),
        onTimeout: () {},
      );
    } catch (_) {}
  }

  Future<void> pauseActive() async {
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.pause();
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.pause();
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.pause();
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  Future<void> resumeActive() async {
    await init();
    await _activateAudioSession();
    _pausedByInterruption = false;
    DurationCacheService().cancelBackgroundProbes();
    RecitationCategoriesData.pauseBackgroundSync();
    ChannelsPrefetchService.pauseForActiveMedia();
    VideoSizeService().pauseForActiveMedia();
    DirectVideoPlayerSession().closeIfActive(clearPairedAudio: false);
    if (!YouTubePlayerSession().isHidden) {
      unawaited(YouTubePlayerSession().close());
    }
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.resume();
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.resume();
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.resume();
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  // ══ تبديل تشغيل/إيقاف ══
  Future<void> togglePlayPause() async {
    if (isCurrentlyPlaying) {
      _pausedByInterruption = false;
      await pauseActive();
    } else {
      await resumeActive();
    }
  }

  // ══ التالي ══
  Future<void> playNext() async {
    if (_usesPlaylist) {
      await playNextInPlaylist();
      return;
    }
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.playNext();
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.playNext();
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.playNext();
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  // ══ السابق ══
  Future<void> playPrevious() async {
    if (_usesPlaylist) {
      await playPreviousInPlaylist();
      return;
    }
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.playPrevious();
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.playPrevious();
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.playPrevious();
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  /// التالي في القائمة
  Future<void> playNextInPlaylist() async {
    final playlistService = PlaylistService();
    final nextItem = playlistService.next();
    if (nextItem != null) {
      await playPlaylistItem(nextItem);
    }
  }

  /// السابق في القائمة
  Future<void> playPreviousInPlaylist() async {
    final playlistService = PlaylistService();
    final prevItem = playlistService.previous();
    if (prevItem != null) {
      await playPlaylistItem(prevItem);
    }
  }

  Future<void> seek(Duration value) async {
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.player.seek(value);
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.seek(value);
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.seek(value);
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  Future<void> retryCurrent() async {
    await init();
    await _activateAudioSession();
    switch (_activePlayer) {
      case ActivePlayer.online:
        final station = _onlineRadio.currentStation;
        if (station != null &&
            (_onlineRadio.error != null ||
                _onlineRadio.player.processingState == ProcessingState.idle)) {
          if (_onlineRadio.isCurrentSourceLocal) {
            await _onlineRadio.playLocalFile(station);
          } else {
            final isQuranRadio =
                station.id == RadioIntillegence.quranRadioStationId &&
                _lastFailoverUrls != null &&
                _lastFailoverUrls!.isNotEmpty;
            await _onlineRadio.playStation(
              station,
              fallbackUrls: isQuranRadio ? _lastFailoverUrls : null,
              perUrlTimeout: isQuranRadio ? _lastFailoverTimeout : null,
            );
          }
        } else {
          await _onlineRadio.resume();
        }
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.resume();
        break;
      case ActivePlayer.onlineSurah:
        final station = _onlineSurah.currentStation;
        final surahNumber = _onlineSurah.currentSurahNumber;
        if (station != null && surahNumber > 0) {
          await _onlineSurah.playSurahOnline(
            station: station,
            surahNumber: surahNumber,
          );
        }
        break;
      case ActivePlayer.none:
        final station = _onlineRadio.currentStation;
        if (station != null) {
          _activePlayer = ActivePlayer.online;
          if (_onlineRadio.isCurrentSourceLocal) {
            await _onlineRadio.playLocalFile(station);
          } else {
            final isQuranRadio =
                station.id == RadioIntillegence.quranRadioStationId &&
                _lastFailoverUrls != null &&
                _lastFailoverUrls!.isNotEmpty;
            await _onlineRadio.playStation(
              station,
              fallbackUrls: isQuranRadio ? _lastFailoverUrls : null,
              perUrlTimeout: isQuranRadio ? _lastFailoverTimeout : null,
            );
          }
        }
        break;
    }
    _onServiceChanged();
  }

  Future<void> setSpeed(double speed) async {
    _playbackSpeed = speed;
    switch (_activePlayer) {
      case ActivePlayer.online:
        await _onlineRadio.player.setSpeed(speed);
        break;
      case ActivePlayer.offlineRadio:
        await _offlineRadio.player.setSpeed(speed);
        break;
      case ActivePlayer.onlineSurah:
        await _onlineSurah.setSpeed(speed);
        break;
      case ActivePlayer.none:
        break;
    }
    _onServiceChanged();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    if (duration != null) {
      _sleepEndsAt = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () {
        _sleepTimer = null;
        _sleepEndsAt = null;
        unawaited(stopAll());
      });
    }
    _onServiceChanged();
  }

  void _saveToHistory(dynamic station, String type) {
    try {
      if (station is IslamicRadioStation) {
        ListeningHistoryService().addItem(
          ListeningHistoryItem(
            title: station.name,
            subtitle: station.description,
            emoji: station.iconEmoji,
            imageUrl:
                (station.imageUrl != null && station.imageUrl!.isNotEmpty)
                    ? station.imageUrl
                    : null,
            imageAsset:
                (station.imageAsset != null && station.imageAsset!.isNotEmpty)
                    ? station.imageAsset
                    : null,
            audioUrl: station.url,
            type: type,
            stationName: station.name,
            stationId: station.id,
          ),
        );
      }
    } catch (e) {
      debugPrint('❌ _saveToHistory error: $e');
    }
  }

  void _saveToHistorySurah(dynamic station, int surahNumber) {
    try {
      if (station is IslamicRadioStation) {
        final surahName =
            surahNumber > 0 && surahNumber <= 114
                ? QuranData.surahByNumber(surahNumber).name
                : 'سورة $surahNumber';

        ListeningHistoryService().addItem(
          ListeningHistoryItem(
            title: 'سورة $surahName',
            subtitle: station.name,
            emoji: station.iconEmoji,
            imageUrl:
                (station.imageUrl != null && station.imageUrl!.isNotEmpty)
                    ? station.imageUrl
                    : null,
            imageAsset:
                (station.imageAsset != null && station.imageAsset!.isNotEmpty)
                    ? station.imageAsset
                    : null,
            audioUrl: station.surahStreamUrl(surahNumber) ?? station.url,
            type: 'surah',
            stationName: station.name,
            stationId: station.id,
            surahNumber: surahNumber,
          ),
        );
      }
    } catch (_) {}
  }

  void onPlayerStopped(ActivePlayer player) {
    if (_isSwitching) return;

    if (_activePlayer == player) {
      _activePlayer = ActivePlayer.none;
      _onServiceChanged();
    }
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _noisySub?.cancel();
    _interruptionSub?.cancel();
    if (_adhanListener != null) {
      NativeAdhanBridge.playbackState.removeListener(_adhanListener!);
    }
    super.dispose();
  }
}
