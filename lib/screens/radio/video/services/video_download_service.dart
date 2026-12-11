
// lib/screens/radio/video/services/video_download_service.dart

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum VideoDownloadStatus { none, downloading, downloaded, error }

class _VideoDownloadCancelledException implements Exception {
  const _VideoDownloadCancelledException();
}

class VideoDownloadInfo {
  VideoDownloadStatus status;
  double progress;
  String? localPath;
  String? error;

  VideoDownloadInfo({
    this.status = VideoDownloadStatus.none,
    this.progress = 0,
    this.localPath,
    this.error,
  });
}

class VideoDownloadService extends ChangeNotifier {
  static final VideoDownloadService _instance =
      VideoDownloadService._internal();
  factory VideoDownloadService() => _instance;
  VideoDownloadService._internal();

  static const int _minValidVideoBytes = 1000;

  final Map<String, VideoDownloadInfo> _downloads = {};
  final Map<String, String> _videoTitles = {};
  final Map<String, bool> _cancelFlags = {};
  final Map<String, double> _lastNotifiedProgress = {};
  final Map<String, http.Client> _activeClients = {};

  VideoDownloadInfo? getInfo(String videoId) => _downloads[videoId];

  VideoDownloadStatus getStatus(String videoId) =>
      _downloads[videoId]?.status ?? VideoDownloadStatus.none;

  double getProgress(String videoId) => _downloads[videoId]?.progress ?? 0;

  bool isDownloaded(String videoId) =>
      _downloads[videoId]?.status == VideoDownloadStatus.downloaded;

  String? getLocalPath(String videoId) => _downloads[videoId]?.localPath;

  static String videoIdFromUrl(String url) {
    int hash = 5381;
    for (int i = 0; i < url.length; i++) {
      hash = ((hash << 5) + hash) + url.codeUnitAt(i);
      hash &= 0x7FFFFFFF;
    }
    return 'v_$hash';
  }

  // ══════════════════════════════════════════════════════
  // تهيئة
  // ══════════════════════════════════════════════════════

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getStringList('video_downloads_keys') ?? [];
      final validKeys = <String>[];
      var pruned = false;

      for (final key in keys) {
        final path = prefs.getString('video_path_$key');
        final savedTitle = prefs.getString('video_title_$key');
        if (path != null) {
          final file = File(path);
          if (await file.exists() &&
              await file.length() >= _minValidVideoBytes) {
            validKeys.add(key);
            _downloads[key] = VideoDownloadInfo(
              status: VideoDownloadStatus.downloaded,
              progress: 1.0,
              localPath: path,
            );
            if (savedTitle != null && savedTitle.isNotEmpty) {
              _videoTitles[key] = savedTitle;
            }
          } else {
            pruned = true;
            await prefs.remove('video_path_$key');
            await prefs.remove('video_title_$key');
          }
        } else {
          pruned = true;
        }
      }

      if (pruned) {
        await prefs.setStringList('video_downloads_keys', validKeys);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('❌ VideoDownloadService init: $e');
    }
  }

  // ══════════════════════════════════════════════════════
  // تحميل (Scoped Storage + اسم فريد + .tmp ذري + finally مضمون)
  // ══════════════════════════════════════════════════════

  Future<void> downloadVideo({
    required String videoUrl,
    required String title,
    String? customDir,
  }) async {
    final videoId = videoIdFromUrl(videoUrl);

    if (_downloads[videoId]?.status == VideoDownloadStatus.downloading) {
      return;
    }

    _cancelFlags[videoId] = false;
    _downloads[videoId] = VideoDownloadInfo(
      status: VideoDownloadStatus.downloading,
    );
    notifyListeners();

    try {
      final dir = await _getVideoDir(customDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
          .replaceAll(RegExp(r'\s+'), '_')
          .trim();

      final fileName =
          safeName.isNotEmpty ? '${safeName}_$videoId.mp4' : '$videoId.mp4';
      final file = File('${dir.path}/$fileName');
      final tmpFile = File('${file.path}.tmp');

      if (await file.exists() && await file.length() >= _minValidVideoBytes) {
        _downloads[videoId] = VideoDownloadInfo(
          status: VideoDownloadStatus.downloaded,
          progress: 1.0,
          localPath: file.path,
        );
        await _saveDownload(videoId, file.path);
        notifyListeners();
        return;
      }

      final request = http.Request('GET', Uri.parse(videoUrl));
      request.headers.addAll({
        'User-Agent': 'Mozilla/5.0',
        'Accept': '*/*',
      });

      final client = http.Client();
      _activeClients[videoId] = client;
      IOSink? sink;
      var completedSuccessfully = false;

      try {
        final response = await client
            .send(request)
            .timeout(const Duration(minutes: 30));

        if (response.statusCode != 200) {
          throw Exception('HTTP ${response.statusCode}');
        }

        final totalBytes = response.contentLength ?? 0;
        int receivedBytes = 0;

        sink = tmpFile.openWrite();

        await for (final chunk in response.stream) {
          if (_cancelFlags[videoId] == true) {
            throw const _VideoDownloadCancelledException();
          }

          receivedBytes += chunk.length;
          sink.add(chunk);

          if (totalBytes > 0) {
            final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
            final lastNotified = _lastNotifiedProgress[videoId] ?? -1.0;
            if (progress - lastNotified >= 0.02 || progress >= 1.0) {
              _downloads[videoId]?.progress = progress;
              _lastNotifiedProgress[videoId] = progress;
              notifyListeners();
            }
          }
        }

        if (_cancelFlags[videoId] == true) {
          throw const _VideoDownloadCancelledException();
        }

        await sink.flush();
        await sink.close();
        sink = null;

        final savedSize = await tmpFile.length();
        if (savedSize < _minValidVideoBytes ||
            (totalBytes > 0 && receivedBytes < totalBytes)) {
          throw Exception('ملف الفيديو غير مكتمل');
        }

        if (await file.exists()) {
          await file.delete();
        }
        await tmpFile.rename(file.path);
        completedSuccessfully = true;
      } finally {
        try {
          await sink?.close();
        } catch (_) {}
        if (identical(_activeClients[videoId], client)) {
          _activeClients.remove(videoId);
        }
        client.close();
        if (!completedSuccessfully && await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
      }

      _downloads[videoId] = VideoDownloadInfo(
        status: VideoDownloadStatus.downloaded,
        progress: 1.0,
        localPath: file.path,
      );
      _videoTitles[videoId] = title;

      _cancelFlags.remove(videoId);
      _lastNotifiedProgress.remove(videoId);
      await _saveDownload(videoId, file.path, title: title);
      notifyListeners();
    } on _VideoDownloadCancelledException {
      _downloads[videoId] = VideoDownloadInfo(
        status: VideoDownloadStatus.none,
        progress: 0,
      );
      _cancelFlags.remove(videoId);
      _lastNotifiedProgress.remove(videoId);
      notifyListeners();
    } catch (e) {
      debugPrint('❌ Video download error: $e');
      if (_cancelFlags[videoId] == true) {
        _downloads[videoId] = VideoDownloadInfo(
          status: VideoDownloadStatus.none,
          progress: 0,
        );
      } else {
        _downloads[videoId] = VideoDownloadInfo(
          status: VideoDownloadStatus.error,
          error: e.toString(),
        );
      }
      _cancelFlags.remove(videoId);
      _lastNotifiedProgress.remove(videoId);
      notifyListeners();
    }
  }

  void cancelDownload(String videoId) {
    _cancelFlags[videoId] = true;
    _activeClients.remove(videoId)?.close();
  }

  Future<void> deleteDownload(String videoId) async {
    cancelDownload(videoId);
    final path = _downloads[videoId]?.localPath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    _downloads.remove(videoId);
    _cancelFlags.remove(videoId);
    _lastNotifiedProgress.remove(videoId);
    await _removeDownload(videoId);
    notifyListeners();
  }

  Future<String> getFileSize(String videoId) async {
    final path = _downloads[videoId]?.localPath;
    if (path == null) return '0 MB';
    final file = File(path);
    if (!await file.exists()) return '0 MB';
    final bytes = await file.length();
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<Directory> _getVideoDir([String? customDir]) async {
    final base = await getApplicationDocumentsDirectory();
    if (customDir != null && customDir.isNotEmpty) {
      return Directory('${base.path}/videos_offline/$customDir');
    }
    return Directory('${base.path}/videos_offline');
  }

  Future<void> _saveDownload(
    String videoId,
    String path, {
    String? title,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getStringList('video_downloads_keys') ?? [];
    if (!keys.contains(videoId)) {
      keys.add(videoId);
      await prefs.setStringList('video_downloads_keys', keys);
    }
    await prefs.setString('video_path_$videoId', path);
    if (title != null && title.isNotEmpty) {
      await prefs.setString('video_title_$videoId', title);
    }
  }

  Future<void> _removeDownload(String videoId) async {
    _videoTitles.remove(videoId);
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getStringList('video_downloads_keys') ?? [];
    keys.remove(videoId);
    await prefs.setStringList('video_downloads_keys', keys);
    await prefs.remove('video_path_$videoId');
    await prefs.remove('video_title_$videoId');
  }

  List<({String videoId, String localPath, String title})>
  get downloadedVideos {
    final items = <({String videoId, String localPath, String title})>[];
    for (final entry in _downloads.entries) {
      final info = entry.value;
      if (info.status != VideoDownloadStatus.downloaded ||
          info.localPath == null) {
        continue;
      }
      final rawFile = info.localPath!.split(Platform.pathSeparator).last.split('/').last;
      final fallback = rawFile
          .replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '')
          .replaceAll('_', ' ')
          .trim();
      items.add((
        videoId: entry.key,
        localPath: info.localPath!,
        title: _videoTitles[entry.key] ?? (fallback.isNotEmpty ? fallback : entry.key),
      ));
    }
    return items;
  }
}