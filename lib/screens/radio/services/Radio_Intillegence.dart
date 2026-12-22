// lib/screens/radio/services/radio_service.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../channels/services/channels_prefetch_service.dart';
import '../data/radio_data.dart';
import '../data/recitation_categories_data.dart';
import '../models/radio_station.dart';
import '../video/services/video_size_service.dart';
import '../widgets_recitations_screen/services/duration_cache_service.dart';
import 'audio_cache_proxy_service.dart';
import 'audio_player_factory.dart';
import 'redirect_url_cache.dart';

class RadioIntillegence extends ChangeNotifier {
  static final RadioIntillegence _instance = RadioIntillegence._internal();
  factory RadioIntillegence() => _instance;
  RadioIntillegence._internal();

  AudioPlayer _player = AudioPlayerFactory.createFastMp3Player();
  AudioBufferProfile _activeProfile = AudioBufferProfile.fastMp3;
  bool _initialized = false;
  String? _restoredPositionUrl;

  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<PlaybackEvent>? _playbackEventSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _bufferedPositionSub;
  StreamSubscription<ProcessingState>? _processingStateSub;

  IslamicRadioStation? _currentStation;
  bool _isPlaying = false;
  bool _isLoading = false;
  bool _isBuffering = false;
  int _playRequestId = 0;
  String? _error;
  List<int> _favorites = [];
  List<int> _recentlyPlayed = [];
  Duration _listenDuration = Duration.zero;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _bufferedPosition = Duration.zero;
  Timer? _listenTimer;
  VoidCallback? onTrackCompleted;
  String? _lastOriginalRequestUrl;
  String? _lastEffectiveRequestUrl;

  // ══ Getters ══
  IslamicRadioStation? get currentStation => _currentStation;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  bool get isBuffering => _isBuffering;
  String? get error => _error;
  List<int> get favorites => _favorites;
  List<int> get recentlyPlayed => _recentlyPlayed;
  Duration get listenDuration => _listenDuration;
  Duration get position => _position;
  Duration get duration => _duration;
  Duration get bufferedPosition => _bufferedPosition;
  AudioPlayer get player => _player;
  @visibleForTesting
  AudioBufferProfile get activeProfile => _activeProfile;
  bool hasRestoredInitialPositionFor(String url) =>
      _restoredPositionUrl != null && _restoredPositionUrl == url;

  // ══ تفويض البيانات لملف البيانات ══
  static List<IslamicRadioStation> get allStations => RadioStationsData.all;
  static List<String> get categories => RadioStationsData.categories;
  static List<IslamicRadioStation> stationsByCategory(String cat) =>
      RadioStationsData.byCategory(cat);

  bool get _isCurrentSourceLocal {
    final url = _currentStation?.url ?? '';
    if (url.isEmpty) return false;

    // يعتبر محلياً إذا لم يبدأ بـ http/https
    return !(url.startsWith('http://') || url.startsWith('https://'));
  }

  bool get isCurrentSourceLocal => _isCurrentSourceLocal;

  static const int quranRadioStationId = 9001;

  bool get isLiveRadioStream =>
      _currentStation != null &&
      !_isCurrentSourceLocal &&
      (RadioStationsData.byId(_currentStation!.id) != null ||
          _currentStation!.id == quranRadioStationId);

  void _applyDurationUpdate(Duration? duration) {
    if (duration == null || isLiveRadioStream) {
      if (_duration != Duration.zero) {
        _duration = Duration.zero;
        notifyListeners();
      }
      return;
    }
    _duration = duration;
    if (duration.inSeconds > 0) {
      final url = _currentStation?.url ?? '';
      if (url.isNotEmpty) {
        unawaited(DurationCacheService().cacheKnownDuration(url, duration));
      }
    }
    notifyListeners();
  }

  @visibleForTesting
  void setStationForTest(IslamicRadioStation? station) {
    _currentStation = station;
    _duration = Duration.zero;
    _position = Duration.zero;
  }

  @visibleForTesting
  void handleDurationUpdateForTest(Duration? duration) {
    _applyDurationUpdate(duration);
  }

  // ══ تهيئة ══
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _loadFavorites();
    await _loadRecentlyPlayed();
    _bindPlayerListeners();
  }

  Future<void> _unbindPlayerListeners() async {
    final subs = <StreamSubscription<dynamic>?>[
      _playerStateSub,
      _playbackEventSub,
      _positionSub,
      _durationSub,
      _bufferedPositionSub,
      _processingStateSub,
    ];
    _playerStateSub = null;
    _playbackEventSub = null;
    _positionSub = null;
    _durationSub = null;
    _bufferedPositionSub = null;
    _processingStateSub = null;
    for (final sub in subs) {
      if (sub != null) {
        try {
          await sub.cancel();
        } catch (_) {}
      }
    }
  }

  void _bindPlayerListeners() {
    unawaited(_unbindPlayerListeners());

    _playerStateSub = _player.playerStateStream.listen((state) {
      final newPlaying =
          state.playing &&
          state.processingState != ProcessingState.idle &&
          state.processingState != ProcessingState.completed;
      final newBuffering =
          state.processingState == ProcessingState.buffering ||
              state.processingState == ProcessingState.loading;

      // ✅ فقط إذا تغيرت الحالة فعلاً
      if (newPlaying != _isPlaying || newBuffering != _isBuffering) {
        _isPlaying = newPlaying;
        _isBuffering = newBuffering;
        notifyListeners();
      }
    });

    _playbackEventSub = _player.playbackEventStream.listen(
      (_) {},
      onError: (e, st) {
        final orig = _lastOriginalRequestUrl;
        final eff = _lastEffectiveRequestUrl;
        if (orig != null && eff != null && orig != eff) {
          RedirectUrlCache().invalidateIfMatches(orig, eff);
        }
        _error = 'حدث خطأ في التشغيل';
        _isLoading = false;
        _isPlaying = false;
        notifyListeners();
      },
    );

    DateTime lastPositionNotify = DateTime.now();
    _positionSub = _player.positionStream.listen((position) {
      _position = position;
      final now = DateTime.now();
      if (now.difference(lastPositionNotify).inMilliseconds >= 500) {
        lastPositionNotify = now;
        notifyListeners();
      }
    });
    _durationSub = _player.durationStream.listen((duration) {
      _applyDurationUpdate(duration);
    });
    DateTime lastBufferedNotify = DateTime.now();
    Duration lastNotifiedBuffered = Duration.zero;
    _bufferedPositionSub = _player.bufferedPositionStream.listen((buffered) {
      _bufferedPosition = buffered;
      final now = DateTime.now();
      if (now.difference(lastBufferedNotify).inMilliseconds >= 500 ||
          (buffered - lastNotifiedBuffered).abs() >=
              const Duration(seconds: 1)) {
        lastBufferedNotify = now;
        lastNotifiedBuffered = buffered;
        notifyListeners();
      }
    });

    _processingStateSub = _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        _isPlaying = false;
        _isLoading = false;
        _isBuffering = false;
        _stopListenTimer();
        notifyListeners();
        onTrackCompleted?.call();
      }
    });
  }

  Future<void> _ensurePlayerForUrl(String url) async {
    final targetProfile = AudioPlayerFactory.profileForUrl(url);
    if (targetProfile == _activeProfile) return;

    await _unbindPlayerListeners();
    final oldPlayer = _player;
    try {
      if (oldPlayer.processingState != ProcessingState.idle) {
        await oldPlayer.stop();
      }
    } catch (_) {}
    try {
      await oldPlayer.dispose();
    } catch (_) {}

    _activeProfile = targetProfile;
    _player = AudioPlayerFactory.createPlayer(profile: targetProfile);
    _bufferedPosition = Duration.zero;
    if (_initialized) {
      _bindPlayerListeners();
    }
    notifyListeners();
  }

  // ══ تشغيل محطة ══
  // في دالة playStation أضف try-catch أقوى

  Future<void> playStation(
    IslamicRadioStation station, {
    Duration? initialPosition,
    List<String>? fallbackUrls,
    Duration? perUrlTimeout,
  }) async {
    final reqId = ++_playRequestId;
    try {
      final isLive =
          RadioStationsData.byId(station.id) != null ||
          station.id == quranRadioStationId;
      final effectiveInitialPos =
          (!isLive && initialPosition != null && initialPosition.inSeconds > 3)
              ? initialPosition
              : null;

      _error = null;
      _duration = Duration.zero;
      _bufferedPosition = Duration.zero;
      _position = effectiveInitialPos ?? Duration.zero;
      _restoredPositionUrl = effectiveInitialPos != null ? station.url : null;
      _isLoading = true;
      _isBuffering = true;
      _currentStation = station;
      _stopListenTimer();
      notifyListeners();

      final candidateUrls = <String>[
        if (fallbackUrls != null && fallbackUrls.isNotEmpty)
          ...fallbackUrls
        else
          station.url,
      ];

      final hasFailoverList = candidateUrls.length > 1;
      final loadTimeout =
          perUrlTimeout ??
          (isLive ? const Duration(seconds: 12) : const Duration(seconds: 25));

      bool loaded = false;
      String? activeUrl;
      String? activeOriginalUrl;
      Object? lastError;

      DurationCacheService().cancelBackgroundProbes();
      RecitationCategoriesData.pauseBackgroundSync();
      ChannelsPrefetchService.pauseForActiveMedia();
      VideoSizeService().pauseForActiveMedia();

      for (final targetUrl in candidateUrls) {
        if (reqId != _playRequestId) return;

        await _ensurePlayerForUrl(targetUrl);
        if (reqId != _playRequestId) return;

        if (_player.processingState != ProcessingState.idle) {
          try {
            await _player.stop();
          } catch (_) {}
        }
        if (reqId != _playRequestId) return;

        final attempts = hasFailoverList ? 1 : 2;
        for (int attempt = 0; attempt < attempts; attempt++) {
          if (reqId != _playRequestId) return;
          final cachedRedirect = RedirectUrlCache().getCached(targetUrl);
          final useCached =
              attempt == 0 &&
              cachedRedirect != null &&
              RedirectUrlCache.isCacheableRedirectSource(targetUrl);
          final requestUrl = useCached ? cachedRedirect : targetUrl;
          // On attempt 0 for non-live recitations, stream through our loopback
          // proxy backed by the shared 128 MB SimpleCache (zero double-load,
          // instant reopen, captures 302 into RedirectUrlCache). Attempt 1
          // falls back directly to HTTPS without proxy for 100% reliability.
          final proxyUrl =
              (!isLive && attempt == 0)
                  ? await AudioCacheProxyService().getProxyUrl(
                    targetUrl,
                    effectiveUrl: requestUrl,
                    isLive: isLive,
                  )
                  : null;
          final playUri = proxyUrl ?? requestUrl;
          try {
            // Omit custom headers so just_audio never spins up its own proxy.
            final source = AudioSource.uri(Uri.parse(playUri));
            await _player
                .setAudioSource(
                  source,
                  initialPosition: effectiveInitialPos,
                  preload: false,
                )
                .timeout(loadTimeout);
            loaded = true;
            activeUrl = requestUrl;
            activeOriginalUrl = targetUrl;
            _lastOriginalRequestUrl = targetUrl;
            _lastEffectiveRequestUrl = requestUrl;
            break;
          } catch (e) {
            if (useCached) {
              RedirectUrlCache().invalidateIfMatches(targetUrl, requestUrl);
            }
            lastError = e;
            if (attempt + 1 < attempts) {
              try {
                await _player.stop();
              } catch (_) {}
              await Future.delayed(const Duration(milliseconds: 300));
            }
          }
        }
        if (loaded) break;
      }

      if (reqId != _playRequestId) {
        if (loaded) {
          try {
            await _player.stop();
          } catch (_) {}
        }
        return;
      }

      if (!loaded) {
        throw lastError ?? Exception('Failed to load station');
      }

      _error = null;
      // Do not await _player.play() on infinite live streams; it resolves only when stopped.
      unawaited(
        _player.play().catchError((Object e) {
          if (activeOriginalUrl != null &&
              activeUrl != null &&
              activeOriginalUrl != activeUrl) {
            RedirectUrlCache().invalidateIfMatches(
              activeOriginalUrl,
              activeUrl,
            );
          }
          debugPrint('❌ RadioIntillegence.playStation play error: $e');
          if (reqId == _playRequestId) {
            _error = 'تعذّر الاتصال بالمحطة';
            _isLoading = false;
            _isBuffering = false;
            _isPlaying = false;
            _stopListenTimer();
            notifyListeners();
          }
        }),
      );

      _isLoading = false;
      _isBuffering = true;

      if (RadioStationsData.byId(station.id) != null) {
        _addToRecentlyPlayed(station.id);
      }
      _startListenTimer();
      notifyListeners();

      debugPrint('▶️ online station play requested: ${activeUrl ?? station.url}');
    } catch (e) {
      if (reqId != _playRequestId) return;
      _error = 'تعذّر الاتصال بالمحطة';
      _isLoading = false;
      _isBuffering = false;
      _isPlaying = false;
      _stopListenTimer();
      notifyListeners();
      debugPrint('❌ RadioIntillegence.playStation: $e');
    }
  }

// في دالة stop
  Future<void> stop() async {
    _playRequestId++;
    _restoredPositionUrl = null;
    try {
      await _player.stop();
    } catch (_) {}

    _currentStation = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _bufferedPosition = Duration.zero;
    _isPlaying = false;
    _isLoading = false;
    _isBuffering = false;
    _stopListenTimer();
    notifyListeners();
  }

  Future<void> pause() async {
    try {
      await _player.pause();
    } catch (e) {
      debugPrint('❌ pause error: $e');
    }

    _isPlaying = false;
    _stopListenTimer();
    notifyListeners();
  }

  Future<void> resume() async {
    final station = _currentStation;
    if (station == null) return;

    if (!_isCurrentSourceLocal &&
        _player.processingState == ProcessingState.idle) {
      await playStation(station);
      return;
    }

    final reqId = ++_playRequestId;
    try {
      _error = null;
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
        if (reqId != _playRequestId) return;
      }
      unawaited(
        _player.play().catchError((Object e) {
          debugPrint('⚠️ resume fallback: $e');
          if (reqId != _playRequestId || _currentStation == null) return;
          if (_isCurrentSourceLocal) {
            unawaited(playLocalFile(_currentStation!));
          } else {
            unawaited(playStation(_currentStation!));
          }
        }),
      );
      _isPlaying = true;
      _isLoading = false;
      _isBuffering = false;
      _startListenTimer();
      notifyListeners();
    } catch (e) {
      debugPrint('⚠️ resume fallback: $e');

      // ✅ فرق مهم: إذا المصدر محلي أعد تشغيله محلياً
      if (_isCurrentSourceLocal) {
        await playLocalFile(station);
      } else {
        await playStation(station);
      }
    }
  }

  // في Radio_Intillegence.dart أضف:

  // في Radio_Intillegence.dart

  Future<void> playLocalFile(
    IslamicRadioStation station, {
    Duration? initialPosition,
  }) async {
    final reqId = ++_playRequestId;
    try {
      final effectiveInitialPos =
          (initialPosition != null && initialPosition.inSeconds > 3)
              ? initialPosition
              : null;

      _error = null;
      _duration = Duration.zero;
      _position = effectiveInitialPos ?? Duration.zero;
      _restoredPositionUrl = effectiveInitialPos != null ? station.url : null;
      _isLoading = true;
      _isBuffering = false;
      _currentStation = station;
      _stopListenTimer();
      notifyListeners();

      debugPrint('🎵 RadioIntillegence.playLocalFile: ${station.url}');

      // Ensure local playback always uses fastMp3 profile (not stuck on archiveSafe).
      await _ensurePlayerForUrl(station.url);
      if (reqId != _playRequestId) return;

      // Stop any previous playback
      if (_player.processingState != ProcessingState.idle) {
        try {
          await _player.stop();
        } catch (_) {}
      }
      if (reqId != _playRequestId) return;

      final file = File(station.url);
      if (!await file.exists()) {
        throw Exception('الملف غير موجود: ${station.url}');
      }

      debugPrint('📄 الملف موجود: ${await file.length()} bytes');

      await _player.setAudioSource(
        AudioSource.file(station.url),
        initialPosition: effectiveInitialPos,
        preload: true,
      );
      if (reqId != _playRequestId) {
        try {
          await _player.stop();
        } catch (_) {}
        return;
      }

      unawaited(
        _player.play().catchError((Object e) {
          debugPrint('❌ playLocalFile play error: $e');
          if (reqId == _playRequestId) {
            _error = 'فشل تشغيل الملف';
            _isLoading = false;
            _isBuffering = false;
            _isPlaying = false;
            _stopListenTimer();
            notifyListeners();
          }
        }),
      );

      _isLoading = false;
      _isBuffering = false;
      _isPlaying = true;
      _startListenTimer();
      notifyListeners();

      debugPrint('✅ local file playing');
    } catch (e) {
      if (reqId != _playRequestId) return;
      _error = 'فشل تشغيل الملف';
      _isLoading = false;
      _isBuffering = false;
      _isPlaying = false;
      _stopListenTimer();
      notifyListeners();
      debugPrint('❌ playLocalFile error: $e');
    }
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> playNext() async {
    if (_currentStation == null) return;
    final list = RadioStationsData.all;
    final idx = list.indexWhere((s) => s.id == _currentStation!.id);
    if (idx < 0) return;
    final next = (idx + 1) % list.length;
    await playStation(list[next]);
  }

  Future<void> playPrevious() async {
    if (_currentStation == null) return;
    final list = RadioStationsData.all;
    final idx = list.indexWhere((s) => s.id == _currentStation!.id);
    if (idx < 0) return;
    final prev = (idx - 1 + list.length) % list.length;
    await playStation(list[prev]);
  }

  // ══ المفضلة ══
  bool isFavorite(int id) => _favorites.contains(id);

  Future<void> toggleFavorite(int id) async {
    if (_favorites.contains(id)) {
      _favorites.remove(id);
    } else {
      _favorites.add(id);
    }
    await _saveFavorites();
    notifyListeners();
  }

  List<IslamicRadioStation> get favoriteStations =>
      RadioStationsData.all
          .where((s) => _favorites.contains(s.id))
          .toList();

  // ══ الأخيرة ══
  List<IslamicRadioStation> get recentStations {
    return _recentlyPlayed
        .map((id) {
      try {
        return RadioStationsData.all.firstWhere((s) => s.id == id);
      } catch (_) {
        return null;
      }
    })
        .whereType<IslamicRadioStation>()
        .take(6)
        .toList();
  }

  void _addToRecentlyPlayed(int id) async {
    _recentlyPlayed.remove(id);
    _recentlyPlayed.insert(0, id);
    if (_recentlyPlayed.length > 10) {
      _recentlyPlayed = _recentlyPlayed.sublist(0, 10);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'radio_recent',
        _recentlyPlayed.map((e) => e.toString()).toList(),
      );
    } catch (_) {}
  }

  // ══ التخزين المحلي ══
  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('radio_favorites') ?? [];
      _favorites = list.map((e) => int.tryParse(e) ?? 0).toList();
    } catch (_) {}
  }

  Future<void> _saveFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'radio_favorites',
        _favorites.map((e) => e.toString()).toList(),
      );
    } catch (_) {}
  }

  Future<void> _loadRecentlyPlayed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('radio_recent') ?? [];
      _recentlyPlayed = list.map((e) => int.tryParse(e) ?? 0).toList();
    } catch (_) {}
  }

  // ══ مؤقت الاستماع ══
  void _startListenTimer() {
    _stopListenTimer();
    _listenTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _listenDuration += const Duration(seconds: 1);
    });
  }

  void _stopListenTimer() {
    _listenTimer?.cancel();
    _listenTimer = null;
  }

  @override
  void dispose() {
    unawaited(_unbindPlayerListeners());
    _player.dispose();
    _listenTimer?.cancel();
    super.dispose();
  }
}
