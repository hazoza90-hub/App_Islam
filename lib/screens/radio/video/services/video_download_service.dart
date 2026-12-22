// lib/screens/radio/video/services/video_download_service.dart

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/download_progress_info.dart';
import '../../services/download_notification_service.dart';

enum VideoDownloadStatus {
  none,
  queued,
  downloading,
  paused,
  downloaded,
  error,
}

class _VideoDownloadCancelledException implements Exception {
  const _VideoDownloadCancelledException();
}

class _VideoDownloadPausedException implements Exception {
  const _VideoDownloadPausedException();
}

class VideoDownloadInfo {
  VideoDownloadStatus status;
  double progress;
  int receivedBytes;
  int totalBytes;
  double bytesPerSecond;
  String? localPath;
  String? partPath;
  String? title;
  String? subtitle;
  String? url;
  String? error;

  VideoDownloadInfo({
    this.status = VideoDownloadStatus.none,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0.0,
    this.localPath,
    this.partPath,
    this.title,
    this.subtitle,
    this.url,
    this.error,
  });

  bool get isDownloaded => status == VideoDownloadStatus.downloaded;
  bool get isDownloading => status == VideoDownloadStatus.downloading;
  bool get isQueued => status == VideoDownloadStatus.queued;
  bool get isPaused => status == VideoDownloadStatus.paused;
  bool get isError => status == VideoDownloadStatus.error;
  bool get hasKnownTotal => totalBytes > 0;
  int get remainingBytes =>
      totalBytes > receivedBytes ? totalBytes - receivedBytes : 0;
}

class VideoDownloadService extends ChangeNotifier {
  static final VideoDownloadService _instance =
      VideoDownloadService._internal();
  factory VideoDownloadService() => _instance;
  VideoDownloadService._internal();

  static const int _minValidVideoBytes = 1000;
  static const String _notificationSource = 'videos';
  static const String _pendingKeysPref = 'video_pending_keys';
  static const String _pendingMetaPrefix = 'video_pending_';
  static const Duration _progressNotifyInterval = Duration(milliseconds: 250);

  final Queue<_QueuedVideoTask> _queue = Queue<_QueuedVideoTask>();
  final Set<String> _queuedOrActive = {};
  bool _isProcessingQueue = false;
  String? _activeTaskId;
  Completer<void>? _idleCompleter;

  final Map<String, VideoDownloadInfo> _downloads = {};
  final Map<String, String> _videoTitles = {};
  final Map<String, String> _videoSubtitles = {};
  final Map<String, String> _videoUrls = {};
  final Map<String, PendingDownloadMeta> _pendingMeta = {};
  final Map<String, bool> _cancelFlags = {};
  final Map<String, bool> _pauseFlags = {};
  final Map<String, http.Client> _activeClients = {};
  Future<void> _prefsChain = Future<void>.value();
  Directory? _baseDirOverride;

  Future<void> _enqueuePrefs(Future<void> Function() action) {
    final next = _prefsChain.then((_) => action());
    _prefsChain = next.catchError((Object e) {
      debugPrint('⚠️ VideoDownload prefs chain error: $e');
    });
    return next;
  }

  List<String> _currentDownloadedKeys() =>
      _downloads.entries
          .where((e) => e.value.status == VideoDownloadStatus.downloaded)
          .map((e) => e.key)
          .toList();

  VideoDownloadInfo? getInfo(String videoId) => _downloads[videoId];

  VideoDownloadStatus getStatus(String videoId) =>
      _downloads[videoId]?.status ?? VideoDownloadStatus.none;

  double getProgress(String videoId) => _downloads[videoId]?.progress ?? 0;

  bool isDownloaded(String videoId) =>
      _downloads[videoId]?.status == VideoDownloadStatus.downloaded;

  String? getLocalPath(String videoId) => _downloads[videoId]?.localPath;

  DownloadProgressInfo? getProgressInfo(String videoId) {
    final info = _downloads[videoId];
    if (info == null) return null;
    final meta = _pendingMeta[videoId];
    return DownloadProgressInfo(
      id: videoId,
      title: info.title ?? meta?.title ?? _videoTitles[videoId] ?? videoId,
      subtitle: info.subtitle ?? meta?.subtitle ?? _videoSubtitles[videoId] ?? '',
      kind: DownloadMediaKind.video,
      url: info.url ?? meta?.url ?? _videoUrls[videoId] ?? '',
      status: _mapStatus(info.status),
      receivedBytes: info.receivedBytes,
      totalBytes: info.totalBytes,
      bytesPerSecond: info.bytesPerSecond,
      localPath: info.localPath ?? meta?.finalPath,
      partPath: info.partPath ?? meta?.partPath,
      error: info.error,
    );
  }

  List<DownloadProgressInfo> get activeTasks {
    final list = <DownloadProgressInfo>[];
    for (final entry in _downloads.entries) {
      final st = entry.value.status;
      if (st == VideoDownloadStatus.downloading ||
          st == VideoDownloadStatus.queued ||
          st == VideoDownloadStatus.paused ||
          st == VideoDownloadStatus.error) {
        final snap = getProgressInfo(entry.key);
        if (snap != null) list.add(snap);
      }
    }
    list.sort((a, b) => _statusRank(a.status).compareTo(_statusRank(b.status)));
    return list;
  }

  List<DownloadProgressInfo> get allTrackedDownloads => activeTasks;

  static int _statusRank(UnifiedDownloadStatus s) {
    switch (s) {
      case UnifiedDownloadStatus.downloading:
        return 0;
      case UnifiedDownloadStatus.queued:
        return 1;
      case UnifiedDownloadStatus.paused:
        return 2;
      case UnifiedDownloadStatus.error:
        return 3;
      case UnifiedDownloadStatus.downloaded:
        return 4;
      case UnifiedDownloadStatus.notDownloaded:
        return 5;
    }
  }

  static UnifiedDownloadStatus _mapStatus(VideoDownloadStatus status) {
    switch (status) {
      case VideoDownloadStatus.none:
        return UnifiedDownloadStatus.notDownloaded;
      case VideoDownloadStatus.queued:
        return UnifiedDownloadStatus.queued;
      case VideoDownloadStatus.downloading:
        return UnifiedDownloadStatus.downloading;
      case VideoDownloadStatus.paused:
        return UnifiedDownloadStatus.paused;
      case VideoDownloadStatus.downloaded:
        return UnifiedDownloadStatus.downloaded;
      case VideoDownloadStatus.error:
        return UnifiedDownloadStatus.error;
    }
  }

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
        final savedSubtitle = prefs.getString('video_subtitle_$key');
        final savedUrl = prefs.getString('video_url_$key');
        if (path != null) {
          final file = File(path);
          if (await file.exists()) {
            final size = await file.length();
            if (size >= _minValidVideoBytes) {
              validKeys.add(key);
              _downloads[key] = VideoDownloadInfo(
                status: VideoDownloadStatus.downloaded,
                progress: 1.0,
                receivedBytes: size,
                totalBytes: size,
                localPath: path,
                title: savedTitle,
                subtitle: savedSubtitle,
                url: savedUrl,
              );
              if (savedTitle != null && savedTitle.isNotEmpty) {
                _videoTitles[key] = savedTitle;
              }
              if (savedSubtitle != null && savedSubtitle.isNotEmpty) {
                _videoSubtitles[key] = savedSubtitle;
              }
              if (savedUrl != null && savedUrl.isNotEmpty) {
                _videoUrls[key] = savedUrl;
              }
              continue;
            }
          }
          pruned = true;
          await prefs.remove('video_path_$key');
          await prefs.remove('video_title_$key');
          await prefs.remove('video_subtitle_$key');
          await prefs.remove('video_url_$key');
        } else {
          pruned = true;
        }
      }

      if (pruned) {
        await prefs.setStringList('video_downloads_keys', validKeys);
      }
      await _cleanupLegacyTmpFiles();
      await _loadPendingDownloads();
      _notifyWithSync();
    } catch (e) {
      debugPrint('❌ VideoDownloadService init: $e');
    }
  }

  Future<void> _cleanupLegacyTmpFiles() async {
    try {
      final dir = await _getVideoDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('⚠️ Video cleanupLegacyTmpFiles: $e');
    }
  }

  Future<void> _loadPendingDownloads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pendingKeys = prefs.getStringList(_pendingKeysPref) ?? [];
      final validPendingKeys = <String>[];
      var pruned = false;

      for (final key in pendingKeys) {
        if (_downloads[key]?.status == VideoDownloadStatus.downloaded) {
          pruned = true;
          await prefs.remove('$_pendingMetaPrefix$key');
          continue;
        }
        final raw = prefs.getString('$_pendingMetaPrefix$key');
        if (raw == null || raw.isEmpty) {
          pruned = true;
          continue;
        }
        Map<String, dynamic>? map;
        try {
          map = jsonDecode(raw) as Map<String, dynamic>;
        } catch (_) {
          pruned = true;
          await prefs.remove('$_pendingMetaPrefix$key');
          continue;
        }
        final meta = PendingDownloadMeta.fromJson(map);
        if (meta == null) {
          pruned = true;
          await prefs.remove('$_pendingMetaPrefix$key');
          continue;
        }
        final partFile = File(meta.partPath);
        if (!await partFile.exists()) {
          pruned = true;
          await prefs.remove('$_pendingMetaPrefix$key');
          continue;
        }
        final partBytes = await partFile.length();
        final restored = meta.copyWith(
          receivedBytes: partBytes,
          status: 'paused',
          clearError: true,
        );
        validPendingKeys.add(key);
        _pendingMeta[key] = restored;
        _videoTitles[key] = restored.title;
        _videoSubtitles[key] = restored.subtitle;
        _videoUrls[key] = restored.url;
        _downloads[key] = VideoDownloadInfo(
          status: VideoDownloadStatus.paused,
          progress:
              restored.totalBytes > 0
                  ? (partBytes / restored.totalBytes).clamp(0.0, 1.0)
                  : 0,
          receivedBytes: partBytes,
          totalBytes: restored.totalBytes,
          bytesPerSecond: 0,
          localPath: restored.finalPath,
          partPath: restored.partPath,
          title: restored.title,
          subtitle: restored.subtitle,
          url: restored.url,
        );
      }

      if (pruned) {
        await prefs.setStringList(_pendingKeysPref, validPendingKeys);
      }
    } catch (e) {
      debugPrint('❌ Video _loadPendingDownloads: $e');
    }
  }

  // ══════════════════════════════════════════════════════
  // تحميل (طابور متسلسل 1 فيديو في الوقت + .part + HTTP Range)
  // ══════════════════════════════════════════════════════

  Future<void> downloadVideo({
    required String videoUrl,
    required String title,
    String subtitle = '',
    String? customDir,
  }) async {
    final videoId = videoIdFromUrl(videoUrl);
    if (videoUrl.trim().isEmpty) return;
    if (_queuedOrActive.contains(videoId)) return;

    unawaited(DownloadNotificationService().ensurePermissionOnStart());

    final existingMeta = _pendingMeta[videoId];
    final existingInfo = _downloads[videoId];
    final prevReceived =
        existingInfo?.receivedBytes ?? existingMeta?.receivedBytes ?? 0;
    final prevTotal =
        existingInfo?.totalBytes ?? existingMeta?.totalBytes ?? 0;
    final prevPartPath = existingInfo?.partPath ?? existingMeta?.partPath;
    final prevFinalPath = existingMeta?.finalPath;
    final effectiveDir = customDir ?? existingMeta?.customDir;

    _cancelFlags[videoId] = false;
    _pauseFlags[videoId] = false;
    _queuedOrActive.add(videoId);
    _videoTitles[videoId] = title;
    _videoSubtitles[videoId] = subtitle;
    _videoUrls[videoId] = videoUrl;

    final shouldQueue = _activeTaskId != null || _isProcessingQueue;
    final initialStatus =
        shouldQueue
            ? VideoDownloadStatus.queued
            : VideoDownloadStatus.downloading;

    _downloads[videoId] = VideoDownloadInfo(
      status: initialStatus,
      progress: prevTotal > 0 ? (prevReceived / prevTotal).clamp(0.0, 1.0) : 0,
      receivedBytes: prevReceived,
      totalBytes: prevTotal,
      bytesPerSecond: 0,
      localPath: prevFinalPath,
      partPath: prevPartPath,
      title: title,
      subtitle: subtitle,
      url: videoUrl,
    );

    if (prevPartPath != null && prevFinalPath != null) {
      final meta = PendingDownloadMeta(
        id: videoId,
        url: videoUrl,
        title: title,
        subtitle: subtitle,
        partPath: prevPartPath,
        finalPath: prevFinalPath,
        receivedBytes: prevReceived,
        totalBytes: prevTotal,
        customDir: effectiveDir,
        status: shouldQueue ? 'queued' : 'downloading',
      );
      _pendingMeta[videoId] = meta;
      unawaited(_savePendingMeta(meta));
    }

    _queue.add(
      _QueuedVideoTask(
        videoId: videoId,
        videoUrl: videoUrl,
        title: title,
        subtitle: subtitle,
        customDir: effectiveDir,
      ),
    );

    _notifyWithSync();
    unawaited(_processQueue());
  }

  Future<void> resumeDownload(String videoId) async {
    if (_queuedOrActive.contains(videoId)) return;
    final meta = _pendingMeta[videoId];
    if (meta == null) return;
    await downloadVideo(
      videoUrl: meta.url,
      title: meta.title,
      subtitle: meta.subtitle,
      customDir: meta.customDir,
    );
  }

  Future<void> _processQueue() async {
    if (_isProcessingQueue) return;
    _isProcessingQueue = true;

    while (_queue.isNotEmpty) {
      final task = _queue.removeFirst();
      _activeTaskId = task.videoId;

      if (_cancelFlags[task.videoId] == true) {
        await _finalizeCancel(task.videoId);
        _queuedOrActive.remove(task.videoId);
        _activeTaskId = null;
        continue;
      }

      if (_pauseFlags[task.videoId] == true) {
        _queuedOrActive.remove(task.videoId);
        _activeTaskId = null;
        continue;
      }

      final info = _downloads[task.videoId];
      if (info != null) {
        info.status = VideoDownloadStatus.downloading;
        info.error = null;
        info.bytesPerSecond = 0;
        _notifyWithSync();
      }

      await _performDownload(task);

      _queuedOrActive.remove(task.videoId);
      _activeTaskId = null;

      if (_queue.isNotEmpty) {
        await Future.delayed(const Duration(milliseconds: 120));
      }
    }

    _isProcessingQueue = false;
    _syncNotification();
    final completer = _idleCompleter;
    if (completer != null && !completer.isCompleted) {
      _idleCompleter = null;
      completer.complete();
    }
  }

  Future<void> _performDownload(_QueuedVideoTask task) async {
    final videoId = task.videoId;
    final videoUrl = task.videoUrl;
    final title = task.title;
    final subtitle = task.subtitle;

    File? partFile;
    File? finalFile;
    int existingBytes = 0;
    int knownTotalBytes = _pendingMeta[videoId]?.totalBytes ?? 0;

    try {
      final dir = await _getVideoDir(task.customDir);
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
      final part = File('${file.path}.part');
      finalFile = file;
      partFile = part;

      if (await file.exists()) {
        final existingSize = await file.length();
        if (existingSize >= _minValidVideoBytes) {
          _downloads[videoId] = VideoDownloadInfo(
            status: VideoDownloadStatus.downloaded,
            progress: 1.0,
            receivedBytes: existingSize,
            totalBytes: existingSize,
            localPath: file.path,
            title: title,
            subtitle: subtitle,
            url: videoUrl,
          );
          _videoTitles[videoId] = title;
          _videoSubtitles[videoId] = subtitle;
          _videoUrls[videoId] = videoUrl;
          _pendingMeta.remove(videoId);
          await _removePendingMeta(videoId);
          await _saveDownload(
            videoId,
            file.path,
            title: title,
            subtitle: subtitle,
            url: videoUrl,
          );
          DownloadNotificationService().recordCompleted(
            _notificationSource,
            videoId,
            title: title,
          );
          _notifyWithSync();
          return;
        }
      }

      if (await part.exists()) {
        existingBytes = await part.length();
      }

      final meta = PendingDownloadMeta(
        id: videoId,
        url: videoUrl,
        title: title,
        subtitle: subtitle,
        partPath: part.path,
        finalPath: file.path,
        receivedBytes: existingBytes,
        totalBytes: knownTotalBytes,
        customDir: task.customDir,
        status: 'downloading',
      );
      _pendingMeta[videoId] = meta;
      unawaited(_savePendingMeta(meta));

      final completed = await _streamWithRange(
        videoId: videoId,
        videoUrl: videoUrl,
        title: title,
        subtitle: subtitle,
        finalFile: file,
        partFile: part,
        initialExistingBytes: existingBytes,
        initialTotalBytes: knownTotalBytes,
        customDir: task.customDir,
        allowRetryOn416: true,
      );

      if (!completed) return;

      final savedSize = await file.length();
      _downloads[videoId] = VideoDownloadInfo(
        status: VideoDownloadStatus.downloaded,
        progress: 1.0,
        receivedBytes: savedSize,
        totalBytes: savedSize,
        bytesPerSecond: 0,
        localPath: file.path,
        title: title,
        subtitle: subtitle,
        url: videoUrl,
      );
      _videoTitles[videoId] = title;
      _videoSubtitles[videoId] = subtitle;
      _videoUrls[videoId] = videoUrl;
      _pendingMeta.remove(videoId);
      _cancelFlags.remove(videoId);
      _pauseFlags.remove(videoId);

      await _removePendingMeta(videoId);
      await _saveDownload(
        videoId,
        file.path,
        title: title,
        subtitle: subtitle,
        url: videoUrl,
      );
      DownloadNotificationService().recordCompleted(
        _notificationSource,
        videoId,
        title: title,
      );
      _notifyWithSync();
    } on _VideoDownloadCancelledException {
      await _finalizeCancel(videoId, partFileOverride: partFile);
      _notifyWithSync();
    } on _VideoDownloadPausedException {
      await _finalizePause(
        videoId,
        partFile: partFile,
        finalFile: finalFile,
        videoUrl: videoUrl,
        title: title,
        subtitle: subtitle,
        customDir: task.customDir,
      );
      _notifyWithSync();
    } catch (e) {
      debugPrint('❌ Video download error: $e');
      if (_cancelFlags[videoId] == true) {
        await _finalizeCancel(videoId, partFileOverride: partFile);
      } else if (_pauseFlags[videoId] == true) {
        await _finalizePause(
          videoId,
          partFile: partFile,
          finalFile: finalFile,
          videoUrl: videoUrl,
          title: title,
          subtitle: subtitle,
          customDir: task.customDir,
        );
      } else {
        final friendly = DownloadProgressInfo.friendlyErrorMessage(e);
        int currentReceived = _downloads[videoId]?.receivedBytes ?? existingBytes;
        if (partFile != null && await partFile.exists()) {
          try {
            currentReceived = await partFile.length();
          } catch (_) {}
        }
        final currentTotal = _downloads[videoId]?.totalBytes ?? knownTotalBytes;

        final dInfo = _downloads[videoId];
        if (dInfo != null) {
          dInfo.status = VideoDownloadStatus.error;
          dInfo.bytesPerSecond = 0;
          dInfo.receivedBytes = currentReceived;
          dInfo.totalBytes = currentTotal;
          dInfo.progress =
              currentTotal > 0
                  ? (currentReceived / currentTotal).clamp(0.0, 1.0)
                  : 0;
          dInfo.error = friendly;
        }
        if (partFile != null && finalFile != null && await partFile.exists()) {
          final meta = PendingDownloadMeta(
            id: videoId,
            url: videoUrl,
            title: title,
            subtitle: subtitle,
            partPath: partFile.path,
            finalPath: finalFile.path,
            receivedBytes: currentReceived,
            totalBytes: currentTotal,
            customDir: task.customDir,
            status: 'error',
            error: friendly,
          );
          _pendingMeta[videoId] = meta;
          await _savePendingMeta(meta);
        }
      }
      _notifyWithSync();
    }
  }

  Future<bool> _streamWithRange({
    required String videoId,
    required String videoUrl,
    required String title,
    required String subtitle,
    required File finalFile,
    required File partFile,
    required int initialExistingBytes,
    required int initialTotalBytes,
    required String? customDir,
    required bool allowRetryOn416,
  }) async {
    final request = http.Request('GET', Uri.parse(videoUrl));
    request.headers.addAll({
      'User-Agent': 'Mozilla/5.0',
      'Accept': '*/*',
    });
    if (initialExistingBytes > 0) {
      request.headers['Range'] = 'bytes=$initialExistingBytes-';
    }

    final client = http.Client();
    _activeClients[videoId] = client;
    IOSink? sink;

    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 45));

      if (_cancelFlags[videoId] == true) {
        throw const _VideoDownloadCancelledException();
      }
      if (_pauseFlags[videoId] == true) {
        throw const _VideoDownloadPausedException();
      }

      if (response.statusCode == 416) {
        final rangeTotal = DownloadProgressInfo.parseTotalBytesFromContentRange(
          response.headers['content-range'],
        );
        if (rangeTotal > 0 &&
            initialExistingBytes >= rangeTotal &&
            initialExistingBytes >= _minValidVideoBytes &&
            await partFile.exists()) {
          if (await finalFile.exists()) await finalFile.delete();
          await partFile.rename(finalFile.path);
          return true;
        }
        if (allowRetryOn416) {
          if (await partFile.exists()) {
            try {
              await partFile.delete();
            } catch (_) {}
          }
          if (identical(_activeClients[videoId], client)) {
            _activeClients.remove(videoId);
          }
          client.close();
          return _streamWithRange(
            videoId: videoId,
            videoUrl: videoUrl,
            title: title,
            subtitle: subtitle,
            finalFile: finalFile,
            partFile: partFile,
            initialExistingBytes: 0,
            initialTotalBytes: 0,
            customDir: customDir,
            allowRetryOn416: false,
          );
        }
        throw const HttpException('HTTP 416');
      }

      if (response.statusCode != 200 && response.statusCode != 206) {
        throw HttpException('HTTP ${response.statusCode}');
      }

      final isPartial = response.statusCode == 206 && initialExistingBytes > 0;
      int receivedBytes;
      int totalBytes;
      FileMode fileMode;

      if (isPartial) {
        receivedBytes = initialExistingBytes;
        fileMode = FileMode.append;
        final fromRange = DownloadProgressInfo.parseTotalBytesFromContentRange(
          response.headers['content-range'],
        );
        if (fromRange > 0) {
          totalBytes = fromRange;
        } else if (response.contentLength != null && response.contentLength! > 0) {
          totalBytes = initialExistingBytes + response.contentLength!;
        } else {
          totalBytes = initialTotalBytes;
        }
      } else {
        receivedBytes = 0;
        fileMode = FileMode.write;
        totalBytes = response.contentLength ?? 0;
      }

      final estimator = DownloadSpeedEstimator(initialBytes: receivedBytes);
      var lastNotifyTime = DateTime.fromMillisecondsSinceEpoch(0);
      sink = partFile.openWrite(mode: fileMode);

      final info = _downloads[videoId];
      if (info != null) {
        info.receivedBytes = receivedBytes;
        info.totalBytes = totalBytes;
        info.progress =
            totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
        info.partPath = partFile.path;
        info.localPath = finalFile.path;
      }

      final updatedMeta = PendingDownloadMeta(
        id: videoId,
        url: videoUrl,
        title: title,
        subtitle: subtitle,
        partPath: partFile.path,
        finalPath: finalFile.path,
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        customDir: customDir,
        status: 'downloading',
      );
      _pendingMeta[videoId] = updatedMeta;
      unawaited(_savePendingMeta(updatedMeta));

      await for (final chunk in response.stream) {
        if (_cancelFlags[videoId] == true) {
          throw const _VideoDownloadCancelledException();
        }
        if (_pauseFlags[videoId] == true) {
          throw const _VideoDownloadPausedException();
        }

        sink.add(chunk);
        receivedBytes += chunk.length;
        final speed = estimator.update(receivedBytes);

        final now = DateTime.now();
        if (now.difference(lastNotifyTime) >= _progressNotifyInterval) {
          final currentInfo = _downloads[videoId];
          if (currentInfo != null) {
            currentInfo.receivedBytes = receivedBytes;
            currentInfo.totalBytes = totalBytes;
            currentInfo.bytesPerSecond = speed;
            currentInfo.progress =
                totalBytes > 0
                    ? (receivedBytes / totalBytes).clamp(0.0, 1.0)
                    : 0;
          }
          lastNotifyTime = now;
          _notifyWithSync();
        }
      }

      if (_cancelFlags[videoId] == true) {
        throw const _VideoDownloadCancelledException();
      }
      if (_pauseFlags[videoId] == true) {
        throw const _VideoDownloadPausedException();
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final savedSize = await partFile.length();
      if (savedSize < _minValidVideoBytes ||
          (totalBytes > 0 && receivedBytes < totalBytes)) {
        throw Exception('ملف الفيديو غير مكتمل');
      }

      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalFile.path);
      return true;
    } finally {
      if (sink != null) {
        try {
          await sink.flush();
        } catch (_) {}
        try {
          await sink.close();
        } catch (_) {}
      }
      if (identical(_activeClients[videoId], client)) {
        _activeClients.remove(videoId);
      }
      client.close();
    }
  }

  Future<void> _finalizePause(
    String videoId, {
    required File? partFile,
    required File? finalFile,
    required String videoUrl,
    required String title,
    required String subtitle,
    required String? customDir,
  }) async {
    int receivedBytes = _downloads[videoId]?.receivedBytes ?? 0;
    final effectivePart =
        partFile ??
        (_pendingMeta[videoId] != null
            ? File(_pendingMeta[videoId]!.partPath)
            : null);
    if (effectivePart != null && await effectivePart.exists()) {
      try {
        receivedBytes = await effectivePart.length();
      } catch (_) {}
    }
    final totalBytes =
        _downloads[videoId]?.totalBytes ?? _pendingMeta[videoId]?.totalBytes ?? 0;

    final info = _downloads[videoId];
    if (info != null) {
      info.status = VideoDownloadStatus.paused;
      info.bytesPerSecond = 0;
      info.receivedBytes = receivedBytes;
      info.totalBytes = totalBytes;
      info.progress =
          totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
      info.error = null;
      info.partPath = effectivePart?.path ?? info.partPath;
    }

    final finalPath =
        finalFile?.path ?? _pendingMeta[videoId]?.finalPath ?? info?.localPath;
    if (effectivePart != null && finalPath != null) {
      final meta = PendingDownloadMeta(
        id: videoId,
        url: videoUrl,
        title: title,
        subtitle: subtitle,
        partPath: effectivePart.path,
        finalPath: finalPath,
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        customDir: customDir,
        status: 'paused',
      );
      _pendingMeta[videoId] = meta;
      await _savePendingMeta(meta);
    }
    _pauseFlags.remove(videoId);
  }

  Future<void> _finalizeCancel(
    String videoId, {
    File? partFileOverride,
  }) async {
    final partPath =
        partFileOverride?.path ??
        _pendingMeta[videoId]?.partPath ??
        _downloads[videoId]?.partPath;
    if (partPath != null && partPath.isNotEmpty) {
      final f = File(partPath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    _pendingMeta.remove(videoId);
    _cancelFlags.remove(videoId);
    _pauseFlags.remove(videoId);
    final info = _downloads[videoId];
    if (info != null) {
      info.status = VideoDownloadStatus.none;
      info.progress = 0;
      info.receivedBytes = 0;
      info.totalBytes = 0;
      info.bytesPerSecond = 0;
      info.localPath = null;
      info.partPath = null;
      info.error = null;
    }
    await _removePendingMeta(videoId);
  }

  void pauseDownload(String videoId) {
    final info = _downloads[videoId];
    if (info == null) return;
    if (info.status != VideoDownloadStatus.downloading &&
        info.status != VideoDownloadStatus.queued) {
      return;
    }

    _pauseFlags[videoId] = true;
    _cancelFlags[videoId] = false;

    if (_activeTaskId != videoId) {
      _queue.removeWhere((t) => t.videoId == videoId);
      _queuedOrActive.remove(videoId);
      info.status = VideoDownloadStatus.paused;
      info.bytesPerSecond = 0;
      final meta = _pendingMeta[videoId];
      if (meta != null) {
        final updated = meta.copyWith(
          status: 'paused',
          receivedBytes: info.receivedBytes,
          totalBytes: info.totalBytes,
          clearError: true,
        );
        _pendingMeta[videoId] = updated;
        unawaited(_savePendingMeta(updated));
      }
      _pauseFlags.remove(videoId);
      _notifyWithSync();
      return;
    }

    _activeClients.remove(videoId)?.close();
  }

  void cancelDownload(String videoId) {
    _cancelFlags[videoId] = true;
    _pauseFlags[videoId] = false;
    _activeClients.remove(videoId)?.close();

    if (_activeTaskId != videoId) {
      _queue.removeWhere((task) => task.videoId == videoId);
      _queuedOrActive.remove(videoId);
      unawaited(_finalizeCancel(videoId).then((_) => _notifyWithSync()));
      _notifyWithSync();
    }
  }

  Future<void> deleteDownload(String videoId) async {
    cancelDownload(videoId);
    final path = _downloads[videoId]?.localPath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    final partPath =
        _pendingMeta[videoId]?.partPath ?? _downloads[videoId]?.partPath;
    if (partPath != null) {
      final pFile = File(partPath);
      if (await pFile.exists()) await pFile.delete();
    }
    _pendingMeta.remove(videoId);
    _downloads.remove(videoId);
    _cancelFlags.remove(videoId);
    _pauseFlags.remove(videoId);
    await _removePendingMeta(videoId);
    await _removeDownload(videoId);
    _notifyWithSync();
  }

  Future<void> deleteAllDownloads() async {
    final ids = _downloads.keys.toList();
    for (final id in ids) {
      await deleteDownload(id);
    }
  }

  Future<String> getFileSize(String videoId) async {
    final path = _downloads[videoId]?.localPath;
    if (path == null) return '0 MB';
    final file = File(path);
    if (!await file.exists()) return '0 MB';
    final bytes = await file.length();
    return DownloadProgressInfo.formatBytes(bytes);
  }

  Future<Directory> _getVideoDir([String? customDir]) async {
    final base = _baseDirOverride ?? await getApplicationDocumentsDirectory();
    if (customDir != null && customDir.isNotEmpty) {
      return Directory('${base.path}/videos_offline/$customDir');
    }
    return Directory('${base.path}/videos_offline');
  }

  Future<void> _saveDownload(
    String videoId,
    String path, {
    String? title,
    String? subtitle,
    String? url,
  }) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = _currentDownloadedKeys();
      if (!keys.contains(videoId) &&
          _downloads[videoId]?.status == VideoDownloadStatus.downloaded) {
        keys.add(videoId);
      }
      await prefs.setStringList('video_downloads_keys', keys);
      await prefs.setString('video_path_$videoId', path);
      if (title != null && title.isNotEmpty) {
        await prefs.setString('video_title_$videoId', title);
      }
      if (subtitle != null && subtitle.isNotEmpty) {
        await prefs.setString('video_subtitle_$videoId', subtitle);
      }
      if (url != null && url.isNotEmpty) {
        await prefs.setString('video_url_$videoId', url);
      }
    });
  }

  Future<void> _removeDownload(String videoId) {
    _videoTitles.remove(videoId);
    _videoSubtitles.remove(videoId);
    _videoUrls.remove(videoId);
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = _currentDownloadedKeys();
      await prefs.setStringList('video_downloads_keys', keys);
      await prefs.remove('video_path_$videoId');
      await prefs.remove('video_title_$videoId');
      await prefs.remove('video_subtitle_$videoId');
      await prefs.remove('video_url_$videoId');
    });
  }

  Future<void> _savePendingMeta(PendingDownloadMeta meta) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = List<String>.from(prefs.getStringList(_pendingKeysPref) ?? []);
      if (!keys.contains(meta.id)) {
        keys.add(meta.id);
        await prefs.setStringList(_pendingKeysPref, keys);
      }
      await prefs.setString(
        '$_pendingMetaPrefix${meta.id}',
        jsonEncode(meta.toJson()),
      );
    });
  }

  Future<void> _removePendingMeta(String videoId) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = List<String>.from(prefs.getStringList(_pendingKeysPref) ?? []);
      if (keys.remove(videoId)) {
        await prefs.setStringList(_pendingKeysPref, keys);
      }
      await prefs.remove('$_pendingMetaPrefix$videoId');
    });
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
      final rawFile =
          info.localPath!.split(Platform.pathSeparator).last.split('/').last;
      final fallback = rawFile
          .replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '')
          .replaceAll('_', ' ')
          .trim();
      items.add((
        videoId: entry.key,
        localPath: info.localPath!,
        title:
            _videoTitles[entry.key] ??
            info.title ??
            (fallback.isNotEmpty ? fallback : entry.key),
      ));
    }
    return items;
  }

  void _syncNotification() {
    DownloadNotificationService().updateSource(_notificationSource, activeTasks);
  }

  void _notifyWithSync() {
    _syncNotification();
    notifyListeners();
  }

  @visibleForTesting
  Future<void> waitForIdle() async {
    if (_isProcessingQueue || _queue.isNotEmpty) {
      _idleCompleter ??= Completer<void>();
      await _idleCompleter!.future;
    }
    await _prefsChain;
  }

  @visibleForTesting
  Future<void> resetForTesting({Directory? baseDirOverride}) async {
    for (final client in _activeClients.values) {
      try {
        client.close();
      } catch (_) {}
    }
    _activeClients.clear();
    _queue.clear();
    _queuedOrActive.clear();
    _isProcessingQueue = false;
    _activeTaskId = null;
    _idleCompleter = null;
    _downloads.clear();
    _videoTitles.clear();
    _videoSubtitles.clear();
    _videoUrls.clear();
    _pendingMeta.clear();
    _cancelFlags.clear();
    _pauseFlags.clear();
    _baseDirOverride = baseDirOverride;
    _prefsChain = Future<void>.value();
    DownloadNotificationService().updateSource(_notificationSource, const []);
  }
}

class _QueuedVideoTask {
  final String videoId;
  final String videoUrl;
  final String title;
  final String subtitle;
  final String? customDir;

  _QueuedVideoTask({
    required this.videoId,
    required this.videoUrl,
    required this.title,
    this.subtitle = '',
    this.customDir,
  });
}
