import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class ImageCacheService {
  static final ImageCacheService _instance = ImageCacheService._internal();
  factory ImageCacheService() => _instance;
  ImageCacheService._internal();

  static const int _maxCachedImages = 300;
  static const int _maxConcurrentPreloads = 4;
  static const Duration _downloadTimeout = Duration(seconds: 12);

  final Map<String, String> _pathCache = {};
  final Set<String> _downloading = {};
  final http.Client _client = http.Client();

  bool _initialized = false;
  Future<void>? _initFuture;
  bool _isEvicting = false;
  String? _cacheDir;

  bool _isValidImageUrl(String url) {
    if (url.isEmpty) return false;
    if (!url.startsWith('https://')) return false;
    if (url.toLowerCase().contains('hozifa460')) return false;
    return true;
  }

  Future<void> init() {
    if (_initialized) return Future.value();
    return _initFuture ??= _doInit().catchError((Object e, StackTrace st) {
      _initFuture = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<void> _doInit() async {
    final dir = await getTemporaryDirectory();
    _cacheDir = '${dir.path}/radio_image_cache';

    final cacheFolder = Directory(_cacheDir!);
    if (!await cacheFolder.exists()) {
      await cacheFolder.create(recursive: true);
    }

    await _loadExistingPaths();
    _initialized = true;

    debugPrint('✅ ImageCacheService initialized');
  }

  Future<void> _loadExistingPaths() async {
    if (_cacheDir == null) return;

    final dir = Directory(_cacheDir!);
    if (!await dir.exists()) return;

    await for (final entity in dir.list()) {
      if (entity is File) {
        final fileName =
            entity.path.split(Platform.pathSeparator).last.split('/').last;
        _pathCache[fileName] = entity.path;
      }
    }
  }

  Future<void> preloadImages(List<String> imageUrls) async {
    await init();

    final urls = imageUrls.where(_isValidImageUrl).toSet().toList();
    if (urls.isEmpty) return;

    final toFetch = <({String url, String key})>[];
    for (final url in urls) {
      final key = _keyFromUrl(url);
      if (_pathCache.containsKey(key) || _downloading.contains(key)) {
        continue;
      }
      toFetch.add((url: url, key: key));
    }
    if (toFetch.isEmpty) return;

    for (var i = 0; i < toFetch.length; i += _maxConcurrentPreloads) {
      final end =
          (i + _maxConcurrentPreloads < toFetch.length)
              ? i + _maxConcurrentPreloads
              : toFetch.length;
      final batch = toFetch.sublist(i, end);

      await Future.wait(
        batch.map((entry) async {
          _downloading.add(entry.key);
          try {
            await _downloadAndCache(entry.url, entry.key, client: _client);
          } finally {
            _downloading.remove(entry.key);
          }
        }),
      );
    }
  }

  String? getLocalPath(String imageUrl) {
    if (!_isValidImageUrl(imageUrl)) return null;
    final key = _keyFromUrl(imageUrl);
    return _pathCache[key];
  }

  Future<String?> getLocalPathAsync(String imageUrl) async {
    if (!_isValidImageUrl(imageUrl)) return null;

    await init();

    final key = _keyFromUrl(imageUrl);

    if (_pathCache.containsKey(key)) {
      return _pathCache[key];
    }

    if (_downloading.contains(key)) return null;

    _downloading.add(key);
    try {
      return await _downloadAndCache(imageUrl, key);
    } finally {
      _downloading.remove(key);
    }
  }

  bool isCached(String imageUrl) {
    if (!_isValidImageUrl(imageUrl)) return false;
    final key = _keyFromUrl(imageUrl);
    return _pathCache.containsKey(key);
  }

  Future<String?> _downloadAndCache(
    String url,
    String key, {
    http.Client? client,
  }) async {
    if (!_isValidImageUrl(url)) return null;

    final activeClient = client ?? _client;

    try {
      if (_cacheDir == null) await init();
      if (_cacheDir == null) return null;

      final filePath = '$_cacheDir/$key';
      final file = File(filePath);

      if (await file.exists()) {
        final size = await file.length();
        if (size > 100) {
          _pathCache[key] = filePath;
          return filePath;
        }
      }

      final response = await activeClient
          .get(Uri.parse(url), headers: const {'User-Agent': 'Mozilla/5.0'})
          .timeout(_downloadTimeout);

      if (response.statusCode != 200 || response.bodyBytes.length < 100) {
        return null;
      }

      await file.writeAsBytes(response.bodyBytes);
      _pathCache[key] = filePath;

      if (_pathCache.length > _maxCachedImages) {
        await _evictOldestIfNeeded();
      }
      return filePath;
    } catch (e) {
      debugPrint('❌ ImageCacheService download error: $e');
      return null;
    }
  }

  Future<void> _evictOldestIfNeeded() async {
    if (_isEvicting || _cacheDir == null) return;
    _isEvicting = true;
    try {
      final dir = Directory(_cacheDir!);
      if (!await dir.exists()) return;

      final entries = <({File file, String key, DateTime modified})>[];
      await for (final entity in dir.list()) {
        if (entity is File) {
          final stat = await entity.stat();
          final key =
              entity.path.split(Platform.pathSeparator).last.split('/').last;
          entries.add((file: entity, key: key, modified: stat.modified));
        }
      }

      if (entries.length <= _maxCachedImages) return;

      entries.sort((a, b) => a.modified.compareTo(b.modified));
      final toRemove = entries.length - _maxCachedImages;
      for (var i = 0; i < toRemove; i++) {
        try {
          if (await entries[i].file.exists()) {
            await entries[i].file.delete();
          }
          _pathCache.remove(entries[i].key);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('⚠️ ImageCacheService eviction error: $e');
    } finally {
      _isEvicting = false;
    }
  }

  Future<void> clearAll() async {
    _pathCache.clear();

    if (_cacheDir != null) {
      final dir = Directory(_cacheDir!);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
    }
  }

  Future<String> getCacheSize() async {
    if (_cacheDir == null) return '0 MB';

    try {
      final dir = Directory(_cacheDir!);
      if (!await dir.exists()) return '0 MB';

      int totalBytes = 0;
      await for (final entity in dir.list()) {
        if (entity is File) {
          totalBytes += await entity.length();
        }
      }

      if (totalBytes < 1024 * 1024) {
        return '${(totalBytes / 1024).toStringAsFixed(1)} KB';
      }
      return '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return '0 MB';
    }
  }

  int get cachedCount => _pathCache.length;

  Future<void> removeImage(String imageUrl) async {
    final key = _keyFromUrl(imageUrl);
    final path = _pathCache.remove(key);
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  String _keyFromUrl(String url) {
    final bytes = utf8.encode(url);
    final hash = sha256.convert(bytes).toString().substring(0, 32);

    String ext = 'jpg';
    if (url.toLowerCase().contains('.png')) {
      ext = 'png';
    } else if (url.toLowerCase().contains('.webp')) {
      ext = 'webp';
    } else if (url.toLowerCase().contains('.jpeg')) {
      ext = 'jpeg';
    }

    return '$hash.$ext';
  }
}