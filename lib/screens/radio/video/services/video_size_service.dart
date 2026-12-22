// lib/screens/radio/video/services/video_size_service.dart

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class VideoSizeService {
  static final VideoSizeService _instance = VideoSizeService._internal();
  factory VideoSizeService() => _instance;
  VideoSizeService._internal();

  static const int _maxConcurrent = 2;
  static const Duration _failureCooldown = Duration(minutes: 5);

  final http.Client _client = http.Client();
  final Map<String, int> _cache = {};
  final Map<String, DateTime> _failedAt = {};
  final Map<String, Future<int?>> _inFlight = {};
  final List<Completer<void>> _waitQueue = [];
  int _activeRequests = 0;
  bool _pausedForMedia = false;

  bool get isPausedForMedia => _pausedForMedia;

  void pauseForActiveMedia() {
    _pausedForMedia = true;
  }

  void resumeAfterMedia() {
    _pausedForMedia = false;
  }

  @visibleForTesting
  void resetForTesting() {
    _pausedForMedia = false;
    _cache.clear();
    _failedAt.clear();
    _inFlight.clear();
  }

  /// قراءة فورية للحجم من الكاش في الذاكرة بدون أي طلب شبكة.
  int? getCachedSizeSync(String url) => url.isEmpty ? null : _cache[url];

  /// قراءة فورية للحجم من الكاش (اسم متوافق).
  int? getCachedSize(String url) => getCachedSizeSync(url);

  Future<void> _acquireSlot() async {
    if (_activeRequests < _maxConcurrent) {
      _activeRequests++;
      return;
    }
    final completer = Completer<void>();
    _waitQueue.add(completer);
    await completer.future;
  }

  void _releaseSlot() {
    if (_waitQueue.isNotEmpty) {
      final next = _waitQueue.removeAt(0);
      next.complete();
    } else if (_activeRequests > 0) {
      _activeRequests--;
    }
  }

  bool _isInFailureCooldown(String url) {
    final failedTime = _failedAt[url];
    if (failedTime == null) return false;
    if (DateTime.now().difference(failedTime) < _failureCooldown) {
      return true;
    }
    _failedAt.remove(url);
    return false;
  }

  /// جلب الحجم بالبايتات (مع كاش، حد أقصى للتزامن 2، وتجاهل الفشل المؤقت 5 دقائق).
  /// يعود فوراً بقيمة null بدون تسجيل فشل إذا كانت الوسائط قيد التحميل/التشغيل.
  Future<int?> getSize(String url, {bool allowDuringMedia = false}) async {
    if (url.isEmpty) return null;

    if (_cache.containsKey(url)) return _cache[url];

    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt('vsize_$url');
      if (saved != null && saved > 0) {
        _cache[url] = saved;
        return saved;
      }
    } catch (_) {}

    if (_pausedForMedia && !allowDuringMedia) return null;

    if (_isInFailureCooldown(url)) return null;

    final existing = _inFlight[url];
    if (existing != null) return existing;

    final future = _fetchSize(url, allowDuringMedia: allowDuringMedia);
    _inFlight[url] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(url);
    }
  }

  Future<int?> _fetchSize(String url, {bool allowDuringMedia = false}) async {
    if (_pausedForMedia && !allowDuringMedia) return null;
    await _acquireSlot();
    try {
      if (_pausedForMedia && !allowDuringMedia) return null;
      final response = await _client
          .head(
            Uri.parse(url),
            headers: const {
              'User-Agent': 'Mozilla/5.0',
              'Accept': '*/*',
            },
          )
          .timeout(const Duration(seconds: 8));

      final contentLength = response.headers['content-length'];
      if (contentLength != null) {
        final bytes = int.tryParse(contentLength);
        if (bytes != null && bytes > 0) {
          _cache[url] = bytes;
          _failedAt.remove(url);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt('vsize_$url', bytes);
          } catch (_) {}
          return bytes;
        }
      }
      _failedAt[url] = DateTime.now();
    } catch (e) {
      _failedAt[url] = DateTime.now();
      debugPrint('⚠️ VideoSizeService: $e');
    } finally {
      _releaseSlot();
    }
    return null;
  }

  /// تنسيق الحجم
  static String formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}
