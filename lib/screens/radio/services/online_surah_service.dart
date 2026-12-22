// lib/screens/radio/services/online_surah_service.dart

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/radio_station.dart';
import '../models/surah_model.dart';
import '../../channels/services/channels_prefetch_service.dart';
import '../data/quran_data.dart';
import '../data/recitation_categories_data.dart';
import '../video/services/video_size_service.dart';
import '../widgets_recitations_screen/services/duration_cache_service.dart';
import 'audio_cache_proxy_service.dart';
import 'audio_player_factory.dart';
import 'redirect_url_cache.dart';

class OnlineSurahService extends ChangeNotifier {
  static final OnlineSurahService _instance = OnlineSurahService._internal();
  factory OnlineSurahService() => _instance;
  OnlineSurahService._internal();

  AudioPlayer? _player;
  bool _initialized = false;
  bool _isDisposed = false;

  IslamicRadioStation? _currentStation;
  SurahModel? _currentSurah;
  bool _isPlaying = false;
  bool _isLoading = false;
  bool _isBuffering = false;
  String? _error;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _bufferedPosition = Duration.zero;
  List<int> _onlinePlaylist = [];
  int _currentIndex = 0;
  bool _isLooping = false;

  // ══ للتأكد من عدم تشغيل أكثر من طلب في نفس الوقت ══
  int _playRequestId = 0;

  IslamicRadioStation? get currentStation => _currentStation;
  SurahModel? get currentSurah => _currentSurah;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  bool get isBuffering => _isBuffering;
  String? get error => _error;
  Duration get position => _position;
  Duration get duration => _duration;
  Duration get bufferedPosition => _bufferedPosition;
  bool get isLooping => _isLooping;

  int get currentSurahNumber =>
      _onlinePlaylist.isNotEmpty && _currentIndex < _onlinePlaylist.length
          ? _onlinePlaylist[_currentIndex]
          : 0;

  String get currentSurahName => _currentSurah?.name ?? '';

  // ══ تهيئة المشغل ══
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _initPlayer();
  }

  Future<void> _initPlayer() async {
    // تأكد من عدم وجود مشغل قديم
    if (_player != null) {
      try {
        await _player!.stop();
        await _player!.dispose();
      } catch (_) {}
      _player = null;
    }

    // أنشئ مشغل MP3 سريع البدء (quranicaudio / mp3quran)
    _player = AudioPlayerFactory.createFastMp3Player();

    _player!.playerStateStream.listen((state) {
      if (_isDisposed) return;
      _isPlaying = state.playing;
      _isBuffering =
          state.processingState == ProcessingState.buffering ||
              state.processingState == ProcessingState.loading;
      _safeNotify();
    });

    DateTime lastPosNotify = DateTime.now();

    _player!.positionStream.listen((pos) {
      if (_isDisposed) return;
      _position = pos;

      final now = DateTime.now();
      if (now.difference(lastPosNotify).inMilliseconds >= 500) {
        lastPosNotify = now;
        _safeNotify();
      }
    });

    _player!.durationStream.listen((dur) {
      if (_isDisposed || dur == null) return;
      _duration = dur;
      _safeNotify();
    });

    DateTime lastBufNotify = DateTime.now();
    Duration lastNotifiedBuf = Duration.zero;
    _player!.bufferedPositionStream.listen((buf) {
      if (_isDisposed) return;
      _bufferedPosition = buf;
      final now = DateTime.now();
      if (now.difference(lastBufNotify).inMilliseconds >= 450 ||
          (buf - lastNotifiedBuf).abs() >= const Duration(seconds: 1)) {
        lastBufNotify = now;
        lastNotifiedBuf = buf;
        _safeNotify();
      }
    });

    _player!.processingStateStream.listen((state) {
      if (_isDisposed) return;
      if (state == ProcessingState.completed) {
        _onSurahCompleted();
      }
    });
  }

  void _safeNotify() {
    if (!_isDisposed) notifyListeners();
  }

  void _onSurahCompleted() {
    if (_isLooping) {
      final player = _player;
      if (player != null) {
        unawaited(
          player
              .seek(Duration.zero)
              .then((_) => player.play())
              .catchError((Object e) {
                debugPrint('❌ OnlineSurahService loop error: $e');
              }),
        );
      }
      return;
    }
    if (_onlinePlaylist.length > 1) {
      unawaited(playNext());
    }
  }

  // ══ تشغيل سورة أونلاين ══
  Future<void> playSurahOnline({
    required IslamicRadioStation station,
    required int surahNumber,
  }) async {
    if (station.streamBaseUrl == null) {
      _error = 'هذا القارئ لا يدعم الاستماع المباشر';
      _safeNotify();
      return;
    }

    // زيادة ID الطلب لإلغاء أي طلب قديم
    final requestId = ++_playRequestId;

    _error = null;
    _isLoading = true;
    _isBuffering = true;
    _bufferedPosition = Duration.zero;
    _currentStation = station;
    _onlinePlaylist = List<int>.generate(114, (i) => i + 1);
    _currentIndex = (surahNumber - 1).clamp(0, 113);

    try {
      _currentSurah = QuranData.surahByNumber(surahNumber);
    } catch (_) {}

    _safeNotify();

    try {
      // أوقف المشغل الحالي أولاً إذا لم يكن خاملاً
      if (_player != null &&
          _player!.processingState != ProcessingState.idle) {
        try {
          await _player!.stop();
        } catch (_) {}
      }

      // تحقق إذا تم إلغاء الطلب
      if (requestId != _playRequestId) return;

      // تأكد من أن المشغل جاهز
      if (_player == null) {
        await _initPlayer();
      }

      final url = station.surahStreamUrl(surahNumber);
      if (url == null) throw Exception('رابط غير متاح');

      // تحقق مجدداً
      if (requestId != _playRequestId) return;

      DurationCacheService().cancelBackgroundProbes();
      RecitationCategoriesData.pauseBackgroundSync();
      ChannelsPrefetchService.pauseForActiveMedia();
      VideoSizeService().pauseForActiveMedia();

      bool loaded = false;
      Object? lastError;
      for (int attempt = 0; attempt < 2; attempt++) {
        if (requestId != _playRequestId) return;
        final cachedRedirect = RedirectUrlCache().getCached(url);
        final useCached =
            attempt == 0 &&
            cachedRedirect != null &&
            RedirectUrlCache.isCacheableRedirectSource(url);
        final requestUrl = useCached ? cachedRedirect : url;
        final proxyUrl =
            attempt == 0
                ? await AudioCacheProxyService().getProxyUrl(
                  url,
                  effectiveUrl: requestUrl,
                  isLive: false,
                )
                : null;
        final playUri = proxyUrl ?? requestUrl;
        try {
          // Omit custom headers so just_audio never spins up its own proxy.
          final source = AudioSource.uri(Uri.parse(playUri));
          await _player!
              .setAudioSource(source, preload: false)
              .timeout(const Duration(seconds: 22));
          loaded = true;
          break;
        } catch (e) {
          if (useCached) {
            RedirectUrlCache().invalidateIfMatches(url, requestUrl);
          }
          lastError = e;
          if (attempt == 0) {
            try {
              await _player?.stop();
            } catch (_) {}
            await Future.delayed(const Duration(milliseconds: 350));
          }
        }
      }

      if (!loaded) {
        throw lastError ?? Exception('Failed to load surah');
      }

      // تحقق مجدداً قبل التشغيل
      if (requestId != _playRequestId) {
        try {
          await _player?.stop();
        } catch (_) {}
        return;
      }

      unawaited(
        _player!.play().catchError((Object e) {
          debugPrint('❌ OnlineSurahService play error: $e');
          if (requestId == _playRequestId) {
            _error = 'فشل تشغيل السورة';
            _isLoading = false;
            _isBuffering = false;
            _isPlaying = false;
            _safeNotify();
          }
        }),
      );

      _isLoading = false;
      _isBuffering = true;
      _safeNotify();
    } catch (e) {
      if (requestId != _playRequestId) return;

      _error = 'فشل تحميل السورة';
      _isLoading = false;
      _isBuffering = false;
      _isPlaying = false;
      _safeNotify();
      debugPrint('❌ OnlineSurahService: $e');
    }
  }

  Future<void> pause() async {
    try {
      await _player?.pause();
    } catch (_) {}
    _isPlaying = false;
    _safeNotify();
  }

  Future<void> resume() async {
    final station = _currentStation;
    if (station == null) return;
    if (_player == null ||
        _player!.processingState == ProcessingState.idle) {
      if (currentSurahNumber > 0) {
        await playSurahOnline(
          station: station,
          surahNumber: currentSurahNumber,
        );
      }
      return;
    }

    final requestId = ++_playRequestId;
    _error = null;
    unawaited(
      _player!.play().catchError((Object e) {
        debugPrint('❌ OnlineSurahService resume error: $e');
        if (requestId == _playRequestId) {
          _error = 'فشل استئناف التشغيل';
          _isPlaying = false;
          _safeNotify();
        }
      }),
    );
    _isPlaying = true;
    _safeNotify();
  }

  Future<void> stop() async {
    _playRequestId++;

    try {
      await _player?.stop();
    } catch (_) {}

    _currentStation = null;
    _currentSurah = null;
    _isPlaying = false;
    _isLoading = false;
    _isBuffering = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _bufferedPosition = Duration.zero;
    _onlinePlaylist = [];
    _error = null;
    _safeNotify();
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> playNext() async {
    if (_onlinePlaylist.isEmpty || _currentStation == null) return;
    final next = (_currentIndex + 1) % _onlinePlaylist.length;
    _currentIndex = next;
    final surahNum = _onlinePlaylist[next];

    try {
      _currentSurah = QuranData.surahByNumber(surahNum);
    } catch (_) {}

    await playSurahOnline(
      station: _currentStation!,
      surahNumber: surahNum,
    );
  }

  Future<void> playPrevious() async {
    if (_onlinePlaylist.isEmpty || _currentStation == null) return;

    if (_position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }

    final prev =
        (_currentIndex - 1 + _onlinePlaylist.length) % _onlinePlaylist.length;
    _currentIndex = prev;
    final surahNum = _onlinePlaylist[prev];

    try {
      _currentSurah = QuranData.surahByNumber(surahNum);
    } catch (_) {}

    await playSurahOnline(
      station: _currentStation!,
      surahNumber: surahNum,
    );
  }

  Future<void> seek(Duration position) async {
    try {
      await _player?.seek(position);
    } catch (_) {}
  }

  Future<void> setSpeed(double speed) async {
    try {
      await _player?.setSpeed(speed);
    } catch (_) {}
  }

  void toggleLoop() {
    _isLooping = !_isLooping;
    _safeNotify();
  }

  String formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (h > 0) return '$h:$m:$s';
    return '$m:$s';
  }

  @override
  void dispose() {
    _isDisposed = true;
    _player?.dispose();
    _player = null;
    super.dispose();
  }
}
