// lib/screens/radio/widgets_recitations_screen/services/duration_cache_service.dart

import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DurationCacheService {
  static final DurationCacheService _instance =
      DurationCacheService._internal();
  factory DurationCacheService() => _instance;
  DurationCacheService._internal();

  static const int _maxQueueSize = 15;

  final Map<String, Duration> _memCache = {};
  AudioPlayer? _sharedPlayer;

  final List<_DurationTask> _queue = [];
  bool _isProcessing = false;
  final Set<String> _pending = {};

  bool _probesPaused = false;
  int _probeGeneration = 0;

  Future<Duration?> Function(String url)? _probeOverrideForTest;

  @visibleForTesting
  bool get areProbesPaused => _probesPaused;

  @visibleForTesting
  int get queuedCount => _queue.length;

  @visibleForTesting
  void configureForTest({Future<Duration?> Function(String url)? probe}) {
    _probeOverrideForTest = probe;
  }

  @visibleForTesting
  void resetForTesting() {
    cancelBackgroundProbes();
    _probesPaused = false;
    _probeOverrideForTest = null;
    _memCache.clear();
  }

  /// Immediately cancels any in-flight duration probe, drains the queue,
  /// and prevents new background probes while active audio/video plays.
  void cancelBackgroundProbes() {
    _probesPaused = true;
    _probeGeneration++;

    for (final task in _queue) {
      if (!task.completer.isCompleted) {
        task.completer.complete(null);
      }
    }
    _queue.clear();
    _pending.clear();

    final player = _sharedPlayer;
    if (player != null) {
      try {
        unawaited(player.stop().catchError((_) {}));
      } catch (_) {}
    }
  }

  /// Alias for [cancelBackgroundProbes] for readability at call sites.
  void pauseBackgroundProbes() => cancelBackgroundProbes();

  /// Allows background probes to run again once active playback has stopped.
  void resumeBackgroundProbes() {
    _probesPaused = false;
  }

  @visibleForTesting
  static bool shouldSkipBackgroundProbe(String url) {
    final lower = url.trim().toLowerCase();
    if (lower.isEmpty) return false;
    final cleanPath = lower.split('?').first;
    return lower.contains('archive.org') || cleanPath.endsWith('.mp4');
  }

  Duration? getCached(String audioUrl) {
    if (audioUrl.isEmpty) return null;
    return _memCache[_keyFrom(audioUrl)];
  }

  Future<void> cacheKnownDuration(String url, Duration duration) async {
    if (url.isEmpty || duration.inSeconds <= 0) return;
    final key = _keyFrom(url);
    if (_memCache[key] == duration) return;
    _memCache[key] = duration;
    await _saveToPrefs(key, duration);
  }

  Future<Duration?> getDuration(String audioUrl) async {
    if (audioUrl.isEmpty) return null;

    final key = _keyFrom(audioUrl);

    if (_memCache.containsKey(key)) return _memCache[key];

    final saved = await _loadFromPrefs(key);
    if (saved != null) {
      _memCache[key] = saved;
      return saved;
    }

    // Never probe archive.org or .mp4 files or while media playback is active.
    if (_probesPaused || shouldSkipBackgroundProbe(audioUrl)) {
      return null;
    }

    if (_pending.contains(key)) return null;

    while (_queue.length >= _maxQueueSize) {
      final oldest = _queue.removeAt(0);
      _pending.remove(oldest.key);
      if (!oldest.completer.isCompleted) {
        oldest.completer.complete(null);
      }
    }

    final completer = Completer<Duration?>();
    _queue.add(
      _DurationTask(
        url: audioUrl,
        key: key,
        completer: completer,
        generation: _probeGeneration,
      ),
    );
    _pending.add(key);

    if (!_isProcessing) _processQueue();

    return completer.future;
  }

  Future<void> _processQueue() async {
    _isProcessing = true;

    while (_queue.isNotEmpty) {
      if (_probesPaused) {
        cancelBackgroundProbes();
        break;
      }

      final task = _queue.removeAt(0);
      if (task.generation != _probeGeneration) {
        _pending.remove(task.key);
        if (!task.completer.isCompleted) {
          task.completer.complete(null);
        }
        continue;
      }

      try {
        final duration = await _fetchDuration(task.url);
        if (_probesPaused || task.generation != _probeGeneration) {
          if (!task.completer.isCompleted) {
            task.completer.complete(null);
          }
          continue;
        }
        if (duration != null && duration.inSeconds > 0) {
          _memCache[task.key] = duration;
          await _saveToPrefs(task.key, duration);
        }
        if (!task.completer.isCompleted) {
          task.completer.complete(duration);
        }
      } catch (_) {
        if (!task.completer.isCompleted) {
          task.completer.complete(null);
        }
      } finally {
        _pending.remove(task.key);
      }

      if (_queue.isNotEmpty && !_probesPaused) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
    }

    _isProcessing = false;
  }

  Future<Duration?> _fetchDuration(String url) async {
    final override = _probeOverrideForTest;
    if (override != null) {
      return override(url);
    }
    if (_probesPaused) return null;

    try {
      _sharedPlayer ??= AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );

      final duration = await _sharedPlayer!
          .setUrl(url)
          .timeout(const Duration(seconds: 15));

      await _sharedPlayer!.stop();

      return duration;
    } catch (e) {
      debugPrint('⚠️ DurationCache: $e');
      return null;
    }
  }

  Future<Duration?> _loadFromPrefs(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt('dur_$key');
      if (saved != null && saved > 0) {
        return Duration(seconds: saved);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _saveToPrefs(String key, Duration duration) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('dur_$key', duration.inSeconds);
    } catch (_) {}
  }

  String _keyFrom(String url) =>
      sha256.convert(utf8.encode(url)).toString().substring(0, 16);

  void clearMemCache() => _memCache.clear();

  static String formatDuration(Duration? d) {
    if (d == null || d.inSeconds <= 0) return '';
    if (d.inHours > 0) {
      final h = d.inHours;
      final m = (d.inMinutes % 60).toString().padLeft(2, '0');
      final s = (d.inSeconds % 60).toString().padLeft(2, '0');
      return '$h:$m:$s';
    }
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void dispose() {
    cancelBackgroundProbes();
    _sharedPlayer?.dispose();
    _sharedPlayer = null;
  }
}

class _DurationTask {
  final String url;
  final String key;
  final Completer<Duration?> completer;
  final int generation;

  _DurationTask({
    required this.url,
    required this.key,
    required this.completer,
    required this.generation,
  });
}
