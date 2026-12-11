// lib/screens/radio/services/offline_radio_service.dart

import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/radio_station.dart';
import '../models/surah_model.dart';
import '../data/quran_data.dart';
import 'radio_download_service.dart';

enum OfflinePlayMode { radio, single }

class OfflineRadioService extends ChangeNotifier {
  static final OfflineRadioService _instance =
      OfflineRadioService._internal();
  factory OfflineRadioService() => _instance;
  OfflineRadioService._internal();

  final AudioPlayer _player = AudioPlayer();
  bool _initialized = false;
  final RadioDownloadService _downloadService = RadioDownloadService();

  IslamicRadioStation? _currentStation;
  SurahModel? _currentSurah;
  OfflinePlayMode _playMode = OfflinePlayMode.radio;
  bool _isPlaying = false;
  bool _isLoading = false;
  String? _error;
  List<String> _playlist = [];
  List<int> _playlistSurahNumbers = [];
  List<String> _originalPlaylist = [];
  List<int> _originalSurahNumbers = [];
  int _currentIndex = 0;
  int _playRequestId = 0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isShuffled = false;
  bool _isLooping = false;

  // Getters
  IslamicRadioStation? get currentStation => _currentStation;
  SurahModel? get currentSurah => _currentSurah;
  OfflinePlayMode get playMode => _playMode;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  String? get error => _error;
  int get currentIndex => _currentIndex;
  int get totalSurahs => _playlist.length;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get isShuffled => _isShuffled;
  bool get isLooping => _isLooping;
  AudioPlayer get player => _player;

  String get currentSurahName {
    if (_currentSurah != null) return _currentSurah!.name;
    if (_playlistSurahNumbers.isEmpty) return '';
    if (_currentIndex >= _playlistSurahNumbers.length) return '';
    final num = _playlistSurahNumbers[_currentIndex];
    try {
      return QuranData.surahByNumber(num).name;
    } catch (_) {
      return '';
    }
  }

  int get currentSurahNumber {
    if (_playlistSurahNumbers.isEmpty) return 0;
    if (_currentIndex >= _playlistSurahNumbers.length) return 0;
    return _playlistSurahNumbers[_currentIndex];
  }

  // ══ تهيئة ══
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    _player.playerStateStream.listen((state) {
      final newPlaying =
          state.playing &&
          state.processingState != ProcessingState.idle &&
          state.processingState != ProcessingState.completed;
      if (newPlaying != _isPlaying) {
        _isPlaying = newPlaying;
        notifyListeners();
      }
    });

    DateTime lastPositionNotify = DateTime.now();

    _player.positionStream.listen((pos) {
      _position = pos;

      // ✅ أبلغ المستمعين كل 500 مللي ثانية فقط
      final now = DateTime.now();
      if (now.difference(lastPositionNotify).inMilliseconds >= 500) {
        lastPositionNotify = now;
        notifyListeners();
      }
    });

    _player.durationStream.listen((dur) {
      if (dur != null) {
        _duration = dur;
        notifyListeners();
      }
    });

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        _onSurahCompleted();
      }
    });
  }

  void _onSurahCompleted() {
    if (_isLooping) {
      unawaited(
        _player
            .seek(Duration.zero)
            .then((_) => _player.play())
            .catchError((Object e) {
              debugPrint('❌ OfflineRadio loop error: $e');
            }),
      );
      return;
    }
    if (_playMode == OfflinePlayMode.single) {
      _isPlaying = false;
      notifyListeners();
      return;
    }
    // وضع الراديو - انتقل للتالي تلقائياً
    unawaited(_playNext());
  }

  // ══════════════════════════════════════════════════════
  // تشغيل وضع الراديو (دائري لا نهائي)
  // ══════════════════════════════════════════════════════

  Future<void> playRadioMode(IslamicRadioStation station) async {
    _error = null;
    _isLoading = true;
    _currentStation = station;
    _playMode = OfflinePlayMode.radio;
    notifyListeners();

    final paths = await _downloadService.getDownloadedPaths(station.id);

    if (paths.isEmpty) {
      _isLoading = false;
      notifyListeners();
      return;
    }

    _playlist = paths;
    _playlistSurahNumbers = _extractSurahNumbers(paths);
    _originalPlaylist = List<String>.from(_playlist);
    _originalSurahNumbers = List<int>.from(_playlistSurahNumbers);
    _isShuffled = false;

    // ابدأ من نقطة عشوائية مثل الراديو الحقيقي
    _currentIndex = Random().nextInt(_playlist.length);

    await _playAtIndex(_currentIndex);
  }

  // ══════════════════════════════════════════════════════
  // تشغيل سورة محددة (وضع المستمع)
  // ══════════════════════════════════════════════════════

  Future<void> playSingleSurah({
    required IslamicRadioStation station,
    required int surahNumber,
    bool playAllFromHere = false,
  }) async {
    _error = null;
    _isLoading = true;
    _currentStation = station;
    _playMode = OfflinePlayMode.single;
    notifyListeners();

    if (playAllFromHere) {
      // شغّل كل السور المحملة ابتداءً من هذه السورة
      final paths = await _downloadService.getDownloadedPaths(station.id);
      _playlist = paths;
      _playlistSurahNumbers = _extractSurahNumbers(paths);
      _originalPlaylist = List<String>.from(_playlist);
      _originalSurahNumbers = List<int>.from(_playlistSurahNumbers);
      _isShuffled = false;
      _currentIndex = _playlistSurahNumbers.indexOf(surahNumber);
      if (_currentIndex < 0) _currentIndex = 0;
      _playMode = OfflinePlayMode.radio;
    } else {
      // شغّل السورة وحدها
      final path =
          await _downloadService.getSurahPath(station.id, surahNumber);
      if (path == null) {
        _isLoading = false;
        notifyListeners();
        return;
      }
      _playlist = [path];
      _playlistSurahNumbers = [surahNumber];
      _originalPlaylist = [path];
      _originalSurahNumbers = [surahNumber];
      _isShuffled = false;
      _currentIndex = 0;
    }

    try {
      _currentSurah = QuranData.surahByNumber(surahNumber);
    } catch (_) {
      _currentSurah = null;
    }

    await _playAtIndex(_currentIndex);
  }

  // ══════════════════════════════════════════════════════
  // التحكم الأساسي
  // ══════════════════════════════════════════════════════

  Future<void> _playAtIndex(int index, {int failedAttempts = 0}) async {
    if (_playlist.isEmpty || index < 0 || index >= _playlist.length) {
      _isLoading = false;
      _isPlaying = false;
      notifyListeners();
      return;
    }
    if (failedAttempts >= _playlist.length) {
      _isLoading = false;
      _isPlaying = false;
      _error = 'تعذر تشغيل السور المحملة';
      notifyListeners();
      return;
    }

    final reqId = ++_playRequestId;
    _error = null;
    _currentIndex = index;
    _isLoading = true;
    if (_playlistSurahNumbers.isNotEmpty &&
        index < _playlistSurahNumbers.length) {
      try {
        _currentSurah = QuranData.surahByNumber(_playlistSurahNumbers[index]);
      } catch (_) {
        _currentSurah = null;
      }
    }
    notifyListeners();

    try {
      try {
        await _player.stop();
      } catch (_) {}
      if (reqId != _playRequestId) return;

      await _player.setFilePath(_playlist[index]);
      if (reqId != _playRequestId) {
        try {
          await _player.stop();
        } catch (_) {}
        return;
      }

      unawaited(
        _player.play().catchError((Object e) {
          debugPrint('❌ OfflineRadio.play error: $e');
          if (reqId == _playRequestId) {
            _isLoading = false;
            _isPlaying = false;
            _error = 'تعذر تشغيل السورة';
            notifyListeners();
          }
        }),
      );

      _isLoading = false;
      _isPlaying = true;
      notifyListeners();
    } catch (e) {
      if (reqId != _playRequestId) return;
      debugPrint('❌ OfflineRadio._playAtIndex: $e');
      if (failedAttempts + 1 >= _playlist.length) {
        _isLoading = false;
        _isPlaying = false;
        _error = 'تعذر تشغيل السور المحملة';
        notifyListeners();
        return;
      }
      await _playNext(failedAttempts: failedAttempts + 1);
    }
  }

  Future<void> _playNext({int failedAttempts = 0}) async {
    if (_playlist.isEmpty) return;
    final next = (_currentIndex + 1) % _playlist.length;
    await _playAtIndex(next, failedAttempts: failedAttempts);
  }

  Future<void> playNext() => _playNext();

  Future<void> playPrevious() async {
    if (_playlist.isEmpty) return;
    // إذا مضى أكثر من 3 ثواني أعد السورة من البداية
    if (_position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final prev = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    await _playAtIndex(prev);
  }

  Future<void> pause() async {
    try {
      await _player.pause();
    } catch (_) {}
    _isPlaying = false;
    notifyListeners();
  }

  Future<void> resume() async {
    final reqId = ++_playRequestId;
    _error = null;
    if (_player.processingState == ProcessingState.completed) {
      try {
        await _player.seek(Duration.zero);
      } catch (e) {
        debugPrint('❌ OfflineRadio.resume seek error: $e');
      }
      if (reqId != _playRequestId) return;
    }
    unawaited(
      _player.play().catchError((Object e) {
        debugPrint('❌ OfflineRadio.resume error: $e');
        if (reqId == _playRequestId) {
          _isPlaying = false;
          notifyListeners();
        }
      }),
    );
    _isPlaying = true;
    notifyListeners();
  }

  Future<void> stop() async {
    _playRequestId++;
    try {
      await _player.stop();
    } catch (_) {}

    _currentStation = null;
    _currentSurah = null;
    _isPlaying = false;
    _isLoading = false;
    _error = null;
    _playlist = [];
    _playlistSurahNumbers = [];
    _originalPlaylist = [];
    _originalSurahNumbers = [];
    _isShuffled = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> seek(Duration position) async {
    await _player.seek(position);
    notifyListeners();
  }

  // ══ خلط وتكرار ══
  void toggleShuffle() {
    final currentPath =
        (_playlist.isNotEmpty && _currentIndex < _playlist.length)
            ? _playlist[_currentIndex]
            : null;
    if (_originalPlaylist.isEmpty && _playlist.isNotEmpty) {
      _originalPlaylist = List<String>.from(_playlist);
      _originalSurahNumbers = List<int>.from(_playlistSurahNumbers);
    }

    _isShuffled = !_isShuffled;
    if (_isShuffled) {
      _playlist.shuffle(Random());
      _playlistSurahNumbers = _extractSurahNumbers(_playlist);
    } else if (_originalPlaylist.isNotEmpty) {
      _playlist = List<String>.from(_originalPlaylist);
      _playlistSurahNumbers = List<int>.from(_originalSurahNumbers);
    }

    if (currentPath != null && _playlist.isNotEmpty) {
      final idx = _playlist.indexOf(currentPath);
      _currentIndex = idx >= 0 ? idx : 0;
    } else {
      _currentIndex = 0;
    }
    notifyListeners();
  }

  void toggleLoop() {
    _isLooping = !_isLooping;
    notifyListeners();
  }

  // ══ مساعدات ══
  List<int> _extractSurahNumbers(List<String> paths) {
    return paths.map((p) {
      final name = p.split('/').last.replaceAll('.mp3', '');
      return int.tryParse(name) ?? 0;
    }).toList();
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
    _player.dispose();
    super.dispose();
  }
}
