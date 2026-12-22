// lib/screens/radio/widgets_recitations_screen/services/item_download_service.dart

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/quran_data.dart';
import '../../data/radio_data.dart';
import '../../data/recitation_categories_data.dart';
import '../../models/download_progress_info.dart';
import '../../models/radio_station.dart';
import '../../services/download_notification_service.dart';
import '../../services/radio_download_service.dart';
import '../models/downloadable_item.dart';

class _ItemDownloadCancelledException implements Exception {
  const _ItemDownloadCancelledException();
}

class _ItemDownloadPausedException implements Exception {
  const _ItemDownloadPausedException();
}

class ItemDownloadService extends ChangeNotifier {
  static final ItemDownloadService _instance =
      ItemDownloadService._internal();
  factory ItemDownloadService() => _instance;
  ItemDownloadService._internal();

  static const int _minValidAudioBytes = 1000;
  static const String _notificationSource = 'items';
  static const String _pendingKeysPref = 'item_pending_keys';
  static const String _pendingMetaPrefix = 'item_pending_';
  static const Duration _progressNotifyInterval = Duration(milliseconds: 250);

  final Queue<_QueuedDownloadTask> _queue = Queue<_QueuedDownloadTask>();
  final Set<String> _queuedOrActive = {};
  bool _isProcessingQueue = false;
  String? _activeTaskId;
  Completer<void>? _idleCompleter;

  // خريطة حالات التحميل - المفتاح هو id العنصر
  final Map<String, DownloadableItemInfo> _downloads = {};
  final Map<String, String> _itemUrls = {};
  final Map<String, String> _itemTitles = {};
  final Map<String, String> _itemSubtitles = {};
  final Map<String, PendingDownloadMeta> _pendingMeta = {};
  final Map<String, bool> _cancelFlags = {};
  final Map<String, bool> _pauseFlags = {};
  final Map<String, http.Client> _activeClients = {};
  Future<void> _prefsChain = Future<void>.value();
  Directory? _baseDirOverride;

  Future<void> _enqueuePrefs(Future<void> Function() action) {
    final next = _prefsChain.then((_) => action());
    _prefsChain = next.catchError((Object e) {
      debugPrint('⚠️ ItemDownload prefs chain error: $e');
    });
    return next;
  }

  List<String> _currentDownloadedKeys() =>
      _downloads.entries
          .where((e) => e.value.status == ItemDownloadStatus.downloaded)
          .map((e) => e.key)
          .toList();

  // Getters
  DownloadableItemInfo? getInfo(String itemId) => _downloads[itemId];

  ItemDownloadStatus getStatus(String itemId) =>
      _downloads[itemId]?.status ?? ItemDownloadStatus.notDownloaded;

  double getProgress(String itemId) => _downloads[itemId]?.progress ?? 0;

  bool isDownloaded(String itemId) =>
      _downloads[itemId]?.status == ItemDownloadStatus.downloaded;

  String? getLocalPath(String itemId) => _downloads[itemId]?.localPath;

  bool isSurahMirroredUrl(String? url) => _matchStationSurah(url) != null;

  DownloadProgressInfo? getProgressInfo(String itemId) {
    final info = _downloads[itemId];
    if (info == null) return null;
    final meta = _pendingMeta[itemId];
    final url = info.url ?? meta?.url ?? _itemUrls[itemId] ?? '';
    final title = info.title ?? meta?.title ?? _itemTitles[itemId] ?? itemId;
    final subtitle = info.subtitle ?? meta?.subtitle ?? _itemSubtitles[itemId] ?? '';
    return DownloadProgressInfo(
      id: itemId,
      title: title,
      subtitle: subtitle,
      kind:
          isSurahMirroredUrl(url)
              ? DownloadMediaKind.surah
              : DownloadMediaKind.recitation,
      url: url,
      status: _mapStatus(info.status),
      receivedBytes: info.receivedBytes,
      totalBytes: info.totalBytes,
      bytesPerSecond: info.bytesPerSecond,
      localPath: info.localPath ?? meta?.finalPath,
      partPath: info.partPath ?? meta?.partPath,
      error: info.error,
    );
  }

  /// Active, queued, paused, or errored tasks sorted by priority.
  List<DownloadProgressInfo> get activeTasks {
    final list = <DownloadProgressInfo>[];
    for (final entry in _downloads.entries) {
      final st = entry.value.status;
      if (st == ItemDownloadStatus.downloading ||
          st == ItemDownloadStatus.queued ||
          st == ItemDownloadStatus.paused ||
          st == ItemDownloadStatus.error) {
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

  static UnifiedDownloadStatus _mapStatus(ItemDownloadStatus status) {
    switch (status) {
      case ItemDownloadStatus.notDownloaded:
        return UnifiedDownloadStatus.notDownloaded;
      case ItemDownloadStatus.queued:
        return UnifiedDownloadStatus.queued;
      case ItemDownloadStatus.downloading:
        return UnifiedDownloadStatus.downloading;
      case ItemDownloadStatus.paused:
        return UnifiedDownloadStatus.paused;
      case ItemDownloadStatus.downloaded:
        return UnifiedDownloadStatus.downloaded;
      case ItemDownloadStatus.error:
        return UnifiedDownloadStatus.error;
    }
  }

  // ══ تهيئة ══
  Future<void> init() async {
    await _loadSavedDownloads();
    await _cleanupLegacyTmpFiles();
    await _loadPendingDownloads();
    _syncNotification();
  }

  /// تحميل مع مجلد واسم مخصص (يدعم الطابور بحد أقصى تحميل صوتي واحد متزامن)
  Future<void> downloadItem(
    RecitationItem item, {
    String? customDir,
    String? customFileName,
  }) async {
    final itemId = _itemId(item);
    final audioUrl = item.audioUrl;

    if (audioUrl == null || audioUrl.isEmpty) return;

    // إذا كان في الطابور أو جارٍ التحميل فعلاً
    if (_queuedOrActive.contains(itemId)) return;

    // إشعار وطلب الإذن بلطف دون تعطيل التحميل
    unawaited(DownloadNotificationService().ensurePermissionOnStart());

    final existingMeta = _pendingMeta[itemId];
    final existingInfo = _downloads[itemId];
    final prevReceived = existingInfo?.receivedBytes ?? existingMeta?.receivedBytes ?? 0;
    final prevTotal = existingInfo?.totalBytes ?? existingMeta?.totalBytes ?? 0;
    final prevPartPath = existingInfo?.partPath ?? existingMeta?.partPath;
    final prevFinalPath = existingMeta?.finalPath;
    final effectiveDir = customDir ?? existingMeta?.customDir;
    final effectiveFileName = customFileName ?? existingMeta?.customFileName;

    _cancelFlags[itemId] = false;
    _pauseFlags[itemId] = false;
    _queuedOrActive.add(itemId);
    _itemUrls[itemId] = audioUrl;
    _itemTitles[itemId] = item.title;
    _itemSubtitles[itemId] = item.subtitle;

    final shouldQueue = _activeTaskId != null || _isProcessingQueue;
    final initialStatus =
        shouldQueue ? ItemDownloadStatus.queued : ItemDownloadStatus.downloading;

    _downloads[itemId] = DownloadableItemInfo(
      itemId: itemId,
      status: initialStatus,
      progress: prevTotal > 0 ? (prevReceived / prevTotal).clamp(0.0, 1.0) : 0,
      receivedBytes: prevReceived,
      totalBytes: prevTotal,
      bytesPerSecond: 0,
      localPath: prevFinalPath,
      partPath: prevPartPath,
      title: item.title,
      subtitle: item.subtitle,
      url: audioUrl,
    );

    if (prevPartPath != null && prevFinalPath != null) {
      final meta = PendingDownloadMeta(
        id: itemId,
        url: audioUrl,
        title: item.title,
        subtitle: item.subtitle,
        partPath: prevPartPath,
        finalPath: prevFinalPath,
        receivedBytes: prevReceived,
        totalBytes: prevTotal,
        customDir: effectiveDir,
        customFileName: effectiveFileName,
        status: shouldQueue ? 'queued' : 'downloading',
      );
      _pendingMeta[itemId] = meta;
      unawaited(_savePendingMeta(meta));
    }

    _queue.add(
      _QueuedDownloadTask(
        item: item,
        itemId: itemId,
        customDir: effectiveDir,
        customFileName: effectiveFileName,
      ),
    );

    _notifyWithSync();
    unawaited(_processQueue());
  }

  /// استئناف تحميل متوقف مؤقتاً أو فشل بسبب الشبكة
  Future<void> resumeDownload(String itemId) async {
    if (_queuedOrActive.contains(itemId)) return;
    final meta = _pendingMeta[itemId];
    if (meta == null) return;

    final item = RecitationItem(
      title: meta.title,
      subtitle: meta.subtitle,
      emoji: '🎙️',
      audioUrl: meta.url,
    );
    await downloadItem(
      item,
      customDir: meta.customDir,
      customFileName: meta.customFileName,
    );
  }

  Future<void> _processQueue() async {
    if (_isProcessingQueue) return;
    _isProcessingQueue = true;

    while (_queue.isNotEmpty) {
      final task = _queue.removeFirst();
      _activeTaskId = task.itemId;

      if (_cancelFlags[task.itemId] == true) {
        await _finalizeCancel(task.itemId);
        _queuedOrActive.remove(task.itemId);
        _activeTaskId = null;
        continue;
      }

      if (_pauseFlags[task.itemId] == true) {
        _queuedOrActive.remove(task.itemId);
        _activeTaskId = null;
        continue;
      }

      final info = _downloads[task.itemId];
      if (info != null) {
        info.status = ItemDownloadStatus.downloading;
        info.error = null;
        info.bytesPerSecond = 0;
        _notifyWithSync();
      }

      await _performDownload(task);

      _queuedOrActive.remove(task.itemId);
      _activeTaskId = null;

      // تهدئة خفيفة بين التحميلات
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

  Future<void> _performDownload(_QueuedDownloadTask task) async {
    final item = task.item;
    final itemId = task.itemId;
    final audioUrl = item.audioUrl!;

    File? partFile;
    File? finalFile;
    int existingBytes = 0;
    int knownTotalBytes = _pendingMeta[itemId]?.totalBytes ?? 0;

    try {
      final Directory dir;
      if (task.customDir != null && task.customDir!.isNotEmpty) {
        final baseDir = await _getItemDir();
        dir = Directory('${baseDir.path}/${task.customDir}');
      } else {
        dir = await _getItemDir();
      }

      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final String fileName;
      if (task.customFileName != null && task.customFileName!.isNotEmpty) {
        fileName = '${task.customFileName}_$itemId.mp3';
      } else {
        final safeName = item.title
            .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
            .replaceAll(RegExp(r'\s+'), '_')
            .trim();
        fileName =
            safeName.isNotEmpty ? '${safeName}_$itemId.mp3' : '$itemId.mp3';
      }

      final file = File('${dir.path}/$fileName');
      final part = File('${file.path}.part');
      finalFile = file;
      partFile = part;

      // إذا الملف موجود سابقاً ومكتمل
      if (await file.exists()) {
        final existingSize = await file.length();
        if (existingSize >= _minValidAudioBytes) {
          _downloads[itemId] = DownloadableItemInfo(
            itemId: itemId,
            status: ItemDownloadStatus.downloaded,
            progress: 1.0,
            receivedBytes: existingSize,
            totalBytes: existingSize,
            localPath: file.path,
            title: item.title,
            subtitle: item.subtitle,
            url: audioUrl,
          );
          _itemUrls[itemId] = audioUrl;
          _itemTitles[itemId] = item.title;
          _itemSubtitles[itemId] = item.subtitle;
          _pendingMeta.remove(itemId);
          await _removePendingMeta(itemId);
          await _saveDownload(
            itemId,
            file.path,
            audioUrl: audioUrl,
            title: item.title,
            subtitle: item.subtitle,
          );
          _notifyRadioOnSurahDownloaded(audioUrl, file.path);
          DownloadNotificationService().recordCompleted(
            _notificationSource,
            itemId,
            title: item.title,
          );
          _notifyWithSync();
          return;
        }
      }

      if (await part.exists()) {
        existingBytes = await part.length();
      }

      final meta = PendingDownloadMeta(
        id: itemId,
        url: audioUrl,
        title: item.title,
        subtitle: item.subtitle,
        partPath: part.path,
        finalPath: file.path,
        receivedBytes: existingBytes,
        totalBytes: knownTotalBytes,
        customDir: task.customDir,
        customFileName: task.customFileName,
        status: 'downloading',
      );
      _pendingMeta[itemId] = meta;
      unawaited(_savePendingMeta(meta));

      final info = _downloads[itemId];
      if (info != null) {
        info.localPath = file.path;
        info.partPath = part.path;
        info.receivedBytes = existingBytes;
        info.totalBytes = knownTotalBytes;
        info.progress =
            knownTotalBytes > 0
                ? (existingBytes / knownTotalBytes).clamp(0.0, 1.0)
                : 0;
        info.title = item.title;
        info.subtitle = item.subtitle;
        info.url = audioUrl;
      }

      final completed = await _streamWithRange(
        itemId: itemId,
        audioUrl: audioUrl,
        title: item.title,
        subtitle: item.subtitle,
        finalFile: file,
        partFile: part,
        initialExistingBytes: existingBytes,
        initialTotalBytes: knownTotalBytes,
        customDir: task.customDir,
        customFileName: task.customFileName,
        allowRetryOn416: true,
      );

      if (!completed) return;

      final savedSize = await file.length();
      _downloads[itemId] = DownloadableItemInfo(
        itemId: itemId,
        status: ItemDownloadStatus.downloaded,
        progress: 1.0,
        receivedBytes: savedSize,
        totalBytes: savedSize,
        bytesPerSecond: 0,
        localPath: file.path,
        title: item.title,
        subtitle: item.subtitle,
        url: audioUrl,
      );
      _itemUrls[itemId] = audioUrl;
      _itemTitles[itemId] = item.title;
      _itemSubtitles[itemId] = item.subtitle;
      _pendingMeta.remove(itemId);
      _pauseFlags.remove(itemId);
      _cancelFlags.remove(itemId);

      await _removePendingMeta(itemId);
      await _saveDownload(
        itemId,
        file.path,
        audioUrl: audioUrl,
        title: item.title,
        subtitle: item.subtitle,
      );
      _notifyRadioOnSurahDownloaded(audioUrl, file.path);
      DownloadNotificationService().recordCompleted(
        _notificationSource,
        itemId,
        title: item.title,
      );
      _notifyWithSync();
    } on _ItemDownloadCancelledException {
      await _finalizeCancel(itemId, partFileOverride: partFile);
      _notifyWithSync();
    } on _ItemDownloadPausedException {
      await _finalizePause(
        itemId,
        partFile: partFile,
        finalFile: finalFile,
        audioUrl: audioUrl,
        title: item.title,
        subtitle: item.subtitle,
        customDir: task.customDir,
        customFileName: task.customFileName,
      );
      _notifyWithSync();
    } catch (e) {
      if (_cancelFlags[itemId] == true) {
        await _finalizeCancel(itemId, partFileOverride: partFile);
      } else if (_pauseFlags[itemId] == true) {
        await _finalizePause(
          itemId,
          partFile: partFile,
          finalFile: finalFile,
          audioUrl: audioUrl,
          title: item.title,
          subtitle: item.subtitle,
          customDir: task.customDir,
          customFileName: task.customFileName,
        );
      } else {
        final friendly = DownloadProgressInfo.friendlyErrorMessage(e);
        int currentReceived = _downloads[itemId]?.receivedBytes ?? existingBytes;
        if (partFile != null && await partFile.exists()) {
          try {
            currentReceived = await partFile.length();
          } catch (_) {}
        }
        final currentTotal = _downloads[itemId]?.totalBytes ?? knownTotalBytes;

        final dInfo = _downloads[itemId];
        if (dInfo != null) {
          dInfo.status = ItemDownloadStatus.error;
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
            id: itemId,
            url: audioUrl,
            title: item.title,
            subtitle: item.subtitle,
            partPath: partFile.path,
            finalPath: finalFile.path,
            receivedBytes: currentReceived,
            totalBytes: currentTotal,
            customDir: task.customDir,
            customFileName: task.customFileName,
            status: 'error',
            error: friendly,
          );
          _pendingMeta[itemId] = meta;
          await _savePendingMeta(meta);
        }
      }
      _notifyWithSync();
    }
  }

  Future<bool> _streamWithRange({
    required String itemId,
    required String audioUrl,
    required String title,
    required String subtitle,
    required File finalFile,
    required File partFile,
    required int initialExistingBytes,
    required int initialTotalBytes,
    required String? customDir,
    required String? customFileName,
    required bool allowRetryOn416,
  }) async {
    final request = http.Request('GET', Uri.parse(audioUrl));
    request.headers.addAll({
      'User-Agent': 'Mozilla/5.0',
      'Accept': '*/*',
    });
    if (initialExistingBytes > 0) {
      request.headers['Range'] = 'bytes=$initialExistingBytes-';
    }

    final client = http.Client();
    _activeClients[itemId] = client;
    IOSink? sink;

    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 45));

      if (_cancelFlags[itemId] == true) {
        throw const _ItemDownloadCancelledException();
      }
      if (_pauseFlags[itemId] == true) {
        throw const _ItemDownloadPausedException();
      }

      if (response.statusCode == 416) {
        final rangeTotal = DownloadProgressInfo.parseTotalBytesFromContentRange(
          response.headers['content-range'],
        );
        if (rangeTotal > 0 &&
            initialExistingBytes >= rangeTotal &&
            initialExistingBytes >= _minValidAudioBytes &&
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
          if (identical(_activeClients[itemId], client)) {
            _activeClients.remove(itemId);
          }
          client.close();
          return _streamWithRange(
            itemId: itemId,
            audioUrl: audioUrl,
            title: title,
            subtitle: subtitle,
            finalFile: finalFile,
            partFile: partFile,
            initialExistingBytes: 0,
            initialTotalBytes: 0,
            customDir: customDir,
            customFileName: customFileName,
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
        // Server responded 200 OK (no Range support) -> restart cleanly from byte 0.
        receivedBytes = 0;
        fileMode = FileMode.write;
        totalBytes = response.contentLength ?? 0;
      }

      final estimator = DownloadSpeedEstimator(initialBytes: receivedBytes);
      var lastNotifyTime = DateTime.fromMillisecondsSinceEpoch(0);
      sink = partFile.openWrite(mode: fileMode);

      final info = _downloads[itemId];
      if (info != null) {
        info.receivedBytes = receivedBytes;
        info.totalBytes = totalBytes;
        info.progress =
            totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
        info.partPath = partFile.path;
        info.localPath = finalFile.path;
      }

      final updatedMeta = PendingDownloadMeta(
        id: itemId,
        url: audioUrl,
        title: title,
        subtitle: subtitle,
        partPath: partFile.path,
        finalPath: finalFile.path,
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        customDir: customDir,
        customFileName: customFileName,
        status: 'downloading',
      );
      _pendingMeta[itemId] = updatedMeta;
      unawaited(_savePendingMeta(updatedMeta));

      await for (final chunk in response.stream) {
        if (_cancelFlags[itemId] == true) {
          throw const _ItemDownloadCancelledException();
        }
        if (_pauseFlags[itemId] == true) {
          throw const _ItemDownloadPausedException();
        }

        sink.add(chunk);
        receivedBytes += chunk.length;
        final speed = estimator.update(receivedBytes);

        final now = DateTime.now();
        if (now.difference(lastNotifyTime) >= _progressNotifyInterval) {
          final currentInfo = _downloads[itemId];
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

      if (_cancelFlags[itemId] == true) {
        throw const _ItemDownloadCancelledException();
      }
      if (_pauseFlags[itemId] == true) {
        throw const _ItemDownloadPausedException();
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final savedSize = await partFile.length();
      if (savedSize < _minValidAudioBytes ||
          (totalBytes > 0 && receivedBytes < totalBytes)) {
        throw Exception('الملف المحمّل غير مكتمل');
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
      if (identical(_activeClients[itemId], client)) {
        _activeClients.remove(itemId);
      }
      client.close();
    }
  }

  Future<void> _finalizePause(
    String itemId, {
    required File? partFile,
    required File? finalFile,
    required String audioUrl,
    required String title,
    required String subtitle,
    required String? customDir,
    required String? customFileName,
  }) async {
    int receivedBytes = _downloads[itemId]?.receivedBytes ?? 0;
    final effectivePart =
        partFile ??
        (_pendingMeta[itemId] != null
            ? File(_pendingMeta[itemId]!.partPath)
            : null);
    if (effectivePart != null && await effectivePart.exists()) {
      try {
        receivedBytes = await effectivePart.length();
      } catch (_) {}
    }
    final totalBytes =
        _downloads[itemId]?.totalBytes ?? _pendingMeta[itemId]?.totalBytes ?? 0;

    final info = _downloads[itemId];
    if (info != null) {
      info.status = ItemDownloadStatus.paused;
      info.bytesPerSecond = 0;
      info.receivedBytes = receivedBytes;
      info.totalBytes = totalBytes;
      info.progress =
          totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
      info.error = null;
      info.partPath = effectivePart?.path ?? info.partPath;
    }

    final finalPath =
        finalFile?.path ?? _pendingMeta[itemId]?.finalPath ?? info?.localPath;
    if (effectivePart != null && finalPath != null) {
      final meta = PendingDownloadMeta(
        id: itemId,
        url: audioUrl,
        title: title,
        subtitle: subtitle,
        partPath: effectivePart.path,
        finalPath: finalPath,
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        customDir: customDir,
        customFileName: customFileName,
        status: 'paused',
      );
      _pendingMeta[itemId] = meta;
      await _savePendingMeta(meta);
    }
    _pauseFlags.remove(itemId);
  }

  Future<void> _finalizeCancel(
    String itemId, {
    File? partFileOverride,
  }) async {
    final partPath = partFileOverride?.path ?? _pendingMeta[itemId]?.partPath ?? _downloads[itemId]?.partPath;
    if (partPath != null && partPath.isNotEmpty) {
      final f = File(partPath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    _pendingMeta.remove(itemId);
    _cancelFlags.remove(itemId);
    _pauseFlags.remove(itemId);
    _markAsNotDownloaded(itemId);
    await _removePendingMeta(itemId);
  }

  void _markAsNotDownloaded(String itemId) {
    final info = _downloads[itemId];
    if (info != null) {
      info.status = ItemDownloadStatus.notDownloaded;
      info.progress = 0;
      info.receivedBytes = 0;
      info.totalBytes = 0;
      info.bytesPerSecond = 0;
      info.localPath = null;
      info.partPath = null;
      info.error = null;
    }
  }

  // ══ إيقاف مؤقت ══
  void pauseDownload(String itemId) {
    final info = _downloads[itemId];
    if (info == null) return;
    if (info.status != ItemDownloadStatus.downloading &&
        info.status != ItemDownloadStatus.queued) {
      return;
    }

    _pauseFlags[itemId] = true;
    _cancelFlags[itemId] = false;

    if (_activeTaskId != itemId) {
      // في الانتظار فقط: أخرجه من الطابور وأبقه متوقفاً مؤقتاً
      _queue.removeWhere((t) => t.itemId == itemId);
      _queuedOrActive.remove(itemId);
      info.status = ItemDownloadStatus.paused;
      info.bytesPerSecond = 0;
      final meta = _pendingMeta[itemId];
      if (meta != null) {
        final updated = meta.copyWith(
          status: 'paused',
          receivedBytes: info.receivedBytes,
          totalBytes: info.totalBytes,
          clearError: true,
        );
        _pendingMeta[itemId] = updated;
        unawaited(_savePendingMeta(updated));
      }
      _pauseFlags.remove(itemId);
      _notifyWithSync();
      return;
    }

    // جارٍ التحميل الآن: أغلق العميل ليُحفظ ملف .part فوراً
    _activeClients.remove(itemId)?.close();
  }

  // ══ إلغاء التحميل (يحذف ملف .part فوراً) ══
  void cancelDownload(String itemId) {
    _cancelFlags[itemId] = true;
    _pauseFlags[itemId] = false;
    _activeClients.remove(itemId)?.close();

    if (_activeTaskId != itemId) {
      _queue.removeWhere((task) => task.itemId == itemId);
      _queuedOrActive.remove(itemId);
      unawaited(_finalizeCancel(itemId).then((_) => _notifyWithSync()));
      _notifyWithSync();
    }
  }

  void pauseAll({Set<String>? onlyIds}) {
    final targets = _downloads.entries
        .where((e) =>
            (onlyIds == null || onlyIds.contains(e.key)) &&
            (e.value.status == ItemDownloadStatus.downloading ||
                e.value.status == ItemDownloadStatus.queued))
        .map((e) => e.key)
        .toList();
    // Pause queued items first, then active item.
    for (final id in targets) {
      if (id != _activeTaskId) pauseDownload(id);
    }
    if (_activeTaskId != null && targets.contains(_activeTaskId)) {
      pauseDownload(_activeTaskId!);
    }
  }

  void resumeAll({Set<String>? onlyIds}) {
    final targets = _downloads.entries
        .where((e) =>
            (onlyIds == null || onlyIds.contains(e.key)) &&
            (e.value.status == ItemDownloadStatus.paused ||
                e.value.status == ItemDownloadStatus.error))
        .map((e) => e.key)
        .toList();
    for (final id in targets) {
      unawaited(resumeDownload(id));
    }
  }

  void cancelAll({Set<String>? onlyIds}) {
    final targets = _downloads.entries
        .where((e) =>
            (onlyIds == null || onlyIds.contains(e.key)) &&
            (e.value.status == ItemDownloadStatus.downloading ||
                e.value.status == ItemDownloadStatus.queued ||
                e.value.status == ItemDownloadStatus.paused ||
                e.value.status == ItemDownloadStatus.error))
        .map((e) => e.key)
        .toList();
    for (final id in targets) {
      if (id != _activeTaskId) cancelDownload(id);
    }
    if (_activeTaskId != null && targets.contains(_activeTaskId)) {
      cancelDownload(_activeTaskId!);
    }
  }

  Future<bool> verifyDownload(String itemId) async {
    final path = _downloads[itemId]?.localPath;
    if (path == null) return false;
    final file = File(path);
    final exists = await file.exists();
    final size = exists ? await file.length() : 0;
    return exists && size >= _minValidAudioBytes;
  }

  // ══ حذف التحميل ══
  Future<void> deleteDownload(String itemId) async {
    try {
      cancelDownload(itemId);
      final path = _downloads[itemId]?.localPath;
      final savedUrl = _itemUrls.remove(itemId);
      if (path != null) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      final partPath = _pendingMeta[itemId]?.partPath ?? _downloads[itemId]?.partPath;
      if (partPath != null) {
        final pFile = File(partPath);
        if (await pFile.exists()) await pFile.delete();
      }
      _pendingMeta.remove(itemId);
      _downloads.remove(itemId);
      await _removePendingMeta(itemId);
      await _removeDownload(itemId);

      final match = _matchStationSurah(savedUrl);
      if (match != null) {
        RadioDownloadService().unregisterExternalSurah(
          match.station.id,
          match.surahNumber,
          deletedPath: path,
        );
      }

      _notifyWithSync();
    } catch (e) {
      debugPrint('❌ خطأ حذف: $e');
    }
  }

  /// حذف جميع التحميلات مع خيار استثناء السور المتزامنة مع RadioDownloadService
  Future<void> deleteAllDownloads({bool excludeSurahMirrored = false}) async {
    final idsToDelete = <String>[];
    for (final entry in _downloads.entries) {
      final url = _itemUrls[entry.key] ?? entry.value.url ?? _pendingMeta[entry.key]?.url;
      if (excludeSurahMirrored && isSurahMirroredUrl(url)) continue;
      if (entry.value.status == ItemDownloadStatus.downloaded ||
          entry.value.status == ItemDownloadStatus.downloading ||
          entry.value.status == ItemDownloadStatus.queued ||
          entry.value.status == ItemDownloadStatus.paused ||
          entry.value.status == ItemDownloadStatus.error) {
        idsToDelete.add(entry.key);
      }
    }
    for (final id in idsToDelete) {
      await deleteDownload(id);
    }
  }

  // ══ حجم الملف ══
  Future<String> getFileSize(String itemId) async {
    try {
      final path = _downloads[itemId]?.localPath;
      if (path == null) return '0 MB';
      final file = File(path);
      if (!await file.exists()) return '0 MB';
      final bytes = await file.length();
      return DownloadProgressInfo.formatBytes(bytes);
    } catch (_) {
      return '0 MB';
    }
  }

  // ══ ID العنصر (ثابت عبر الجلسات باستخدام SHA-256) ══
  static String itemIdFromRecitationItem(RecitationItem item) => _itemId(item);

  static String _itemId(RecitationItem item) {
    final bytes = utf8.encode('${item.title}_${item.audioUrl ?? ''}');
    return sha256.convert(bytes).toString().substring(0, 16);
  }

  // ══ مجلد التحميل (Scoped Storage داخل التطبيق دائماً) ══
  Future<Directory> _getItemDir() async {
    if (_baseDirOverride != null) {
      final dir = Directory('${_baseDirOverride!.path}/items_offline');
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/items_offline');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  // ══ تنظيف ملفات .tmp القديمة فقط (لا تحذف .part أبداً!) ══
  Future<void> _cleanupLegacyTmpFiles() async {
    try {
      final dir = await _getItemDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('⚠️ cleanupLegacyTmpFiles: $e');
    }
  }

  // ══ حفظ واسترجاع ══
  Future<void> _loadSavedDownloads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getStringList('item_downloads_keys') ?? [];
      final validKeys = <String>[];
      var pruned = false;

      for (final key in keys) {
        final path = prefs.getString('item_path_$key');
        final savedUrl = prefs.getString('item_url_$key');
        final savedTitle = prefs.getString('item_title_$key');
        final savedSubtitle = prefs.getString('item_subtitle_$key');

        if (path != null) {
          final file = File(path);
          if (await file.exists()) {
            final size = await file.length();
            if (size >= _minValidAudioBytes) {
              validKeys.add(key);
              _downloads[key] = DownloadableItemInfo(
                itemId: key,
                status: ItemDownloadStatus.downloaded,
                progress: 1.0,
                receivedBytes: size,
                totalBytes: size,
                localPath: path,
                title: savedTitle,
                subtitle: savedSubtitle,
                url: savedUrl,
              );
              if (savedUrl != null && savedUrl.isNotEmpty) {
                _itemUrls[key] = savedUrl;
                _notifyRadioOnSurahDownloaded(savedUrl, path);
              }
              if (savedTitle != null && savedTitle.isNotEmpty) {
                _itemTitles[key] = savedTitle;
              }
              if (savedSubtitle != null && savedSubtitle.isNotEmpty) {
                _itemSubtitles[key] = savedSubtitle;
              }
              continue;
            }
          }
          pruned = true;
          await prefs.remove('item_path_$key');
          await prefs.remove('item_url_$key');
          await prefs.remove('item_title_$key');
          await prefs.remove('item_subtitle_$key');
        } else {
          pruned = true;
        }
      }

      if (pruned) {
        await prefs.setStringList('item_downloads_keys', validKeys);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('❌ خطأ تحميل البيانات المحفوظة: $e');
    }
  }

  Future<void> _loadPendingDownloads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pendingKeys = prefs.getStringList(_pendingKeysPref) ?? [];
      final validPendingKeys = <String>[];
      var pruned = false;

      for (final key in pendingKeys) {
        if (_downloads[key]?.status == ItemDownloadStatus.downloaded) {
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
        _itemUrls[key] = restored.url;
        _itemTitles[key] = restored.title;
        _itemSubtitles[key] = restored.subtitle;
        _downloads[key] = DownloadableItemInfo(
          itemId: key,
          status: ItemDownloadStatus.paused,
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
      notifyListeners();
    } catch (e) {
      debugPrint('❌ خطأ استعادة التحميلات المتوقفة: $e');
    }
  }

  Future<String> getDownloadDirectory() async {
    final dir = await _getItemDir();
    return dir.path;
  }

  Future<String> getPublicDownloadPath(String fileName) async {
    final dir = await _getItemDir();
    return '${dir.path}/$fileName';
  }

  Future<void> _saveDownload(
    String itemId,
    String path, {
    String? audioUrl,
    String? title,
    String? subtitle,
  }) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = _currentDownloadedKeys();
      if (!keys.contains(itemId) &&
          _downloads[itemId]?.status == ItemDownloadStatus.downloaded) {
        keys.add(itemId);
      }
      await prefs.setString('item_path_$itemId', path);
      if (audioUrl != null && audioUrl.isNotEmpty) {
        await prefs.setString('item_url_$itemId', audioUrl);
      }
      if (title != null && title.isNotEmpty) {
        await prefs.setString('item_title_$itemId', title);
      }
      if (subtitle != null && subtitle.isNotEmpty) {
        await prefs.setString('item_subtitle_$itemId', subtitle);
      }
      await prefs.setStringList('item_downloads_keys', keys);
    });
  }

  Future<void> _removeDownload(String itemId) {
    _itemTitles.remove(itemId);
    _itemSubtitles.remove(itemId);
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = _currentDownloadedKeys();
      await prefs.setStringList('item_downloads_keys', keys);
      await prefs.remove('item_path_$itemId');
      await prefs.remove('item_url_$itemId');
      await prefs.remove('item_title_$itemId');
      await prefs.remove('item_subtitle_$itemId');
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

  Future<void> _removePendingMeta(String itemId) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final keys = List<String>.from(prefs.getStringList(_pendingKeysPref) ?? []);
      if (keys.remove(itemId)) {
        await prefs.setStringList(_pendingKeysPref, keys);
      }
      await prefs.remove('$_pendingMetaPrefix$itemId');
    });
  }

  List<
    ({
      String itemId,
      String localPath,
      String title,
      String subtitle,
      String? audioUrl,
    })
  >
  get downloadedItems {
    final items =
        <
          ({
            String itemId,
            String localPath,
            String title,
            String subtitle,
            String? audioUrl,
          })
        >[];
    for (final entry in _downloads.entries) {
      final info = entry.value;
      if (info.status != ItemDownloadStatus.downloaded ||
          info.localPath == null) {
        continue;
      }
      final url = _itemUrls[entry.key];
      final rawFile =
          info.localPath!.split(Platform.pathSeparator).last.split('/').last;
      final fallbackTitle = rawFile
          .replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '')
          .replaceAll('_', ' ')
          .trim();
      items.add((
        itemId: entry.key,
        localPath: info.localPath!,
        title:
            _itemTitles[entry.key] ??
            info.title ??
            (fallbackTitle.isNotEmpty ? fallbackTitle : entry.key),
        subtitle: _itemSubtitles[entry.key] ?? info.subtitle ?? '',
        audioUrl: url,
      ));
    }
    return items;
  }

  void notifyBatchChanged() => _notifyWithSync();

  void _syncNotification() {
    DownloadNotificationService().updateSource(_notificationSource, activeTasks);
  }

  void _notifyWithSync() {
    _syncNotification();
    notifyListeners();
  }

  // ══ مزامنة السور مع RadioDownloadService دون استدعاء دائري ══
  ({IslamicRadioStation station, int surahNumber})? _matchStationSurah(
    String? url,
  ) {
    if (url == null || url.isEmpty) return null;
    for (final station in RadioStationsData.all) {
      for (final base in [station.streamBaseUrl, station.downloadBaseUrl]) {
        if (base == null || base.isEmpty) continue;
        final prefix = base.endsWith('/') ? base : '$base/';
        if (url.startsWith(prefix)) {
          final rest = url.substring(prefix.length);
          if (rest.endsWith('.mp3') && !rest.contains('/')) {
            final numStr = rest.substring(0, rest.length - 4);
            final surahNum = int.tryParse(numStr);
            if (surahNum != null && surahNum >= 1 && surahNum <= 114) {
              return (station: station, surahNumber: surahNum);
            }
          }
        }
      }
    }
    return null;
  }

  void _notifyRadioOnSurahDownloaded(String? url, String path) {
    final match = _matchStationSurah(url);
    if (match != null) {
      RadioDownloadService().registerExternalSurah(
        match.station.id,
        match.surahNumber,
        path,
      );
    }
  }

  bool mirrorSurahFromRadioDownload(
    IslamicRadioStation station,
    int surahNumber,
    String path, {
    bool notify = true,
  }) {
    final streamUrl = station.surahStreamUrl(surahNumber);
    final dlUrl = station.surahUrl(surahNumber);
    final primaryUrl = streamUrl ?? dlUrl;
    if (primaryUrl == null || primaryUrl.isEmpty) return false;

    String surahName;
    try {
      surahName = QuranData.surahByNumber(surahNumber).name;
    } catch (_) {
      return false;
    }

    final item = RecitationItem(
      title: surahName,
      subtitle: station.name,
      emoji: station.iconEmoji,
      audioUrl: primaryUrl,
      imageUrl: station.imageUrl,
    );
    final itemId = _itemId(item);

    final existingStatus = _downloads[itemId]?.status;
    if (existingStatus == ItemDownloadStatus.downloading ||
        existingStatus == ItemDownloadStatus.queued) {
      return false;
    }

    final existing = _downloads[itemId];
    if (existing?.status == ItemDownloadStatus.downloaded &&
        existing?.localPath == path) {
      return false;
    }

    _downloads[itemId] = DownloadableItemInfo(
      itemId: itemId,
      status: ItemDownloadStatus.downloaded,
      progress: 1.0,
      localPath: path,
      title: surahName,
      subtitle: station.name,
      url: primaryUrl,
    );
    _itemUrls[itemId] = primaryUrl;
    _itemTitles[itemId] = surahName;
    _itemSubtitles[itemId] = station.name;
    unawaited(
      _saveDownload(
        itemId,
        path,
        audioUrl: primaryUrl,
        title: surahName,
        subtitle: station.name,
      ),
    );
    if (notify) notifyListeners();
    return true;
  }

  bool unmirrorSurahFromRadioDownload(
    IslamicRadioStation station,
    int surahNumber, {
    bool notify = true,
  }) {
    String surahName;
    try {
      surahName = QuranData.surahByNumber(surahNumber).name;
    } catch (_) {
      return false;
    }

    var changed = false;
    for (final url in {
      station.surahStreamUrl(surahNumber),
      station.surahUrl(surahNumber),
    }) {
      if (url == null || url.isEmpty) continue;
      final item = RecitationItem(
        title: surahName,
        subtitle: station.name,
        emoji: station.iconEmoji,
        audioUrl: url,
        imageUrl: station.imageUrl,
      );
      final itemId = _itemId(item);
      if (_downloads.remove(itemId) != null) {
        _itemUrls.remove(itemId);
        unawaited(_removeDownload(itemId));
        changed = true;
      }
    }
    if (changed && notify) notifyListeners();
    return changed;
  }

  /// تحميل سورة لقارئ معين مع تنظيم المجلدات
  Future<void> downloadSurah({
    required IslamicRadioStation station,
    required int surahNumber,
    required String surahName,
  }) async {
    final audioUrl = station.surahStreamUrl(surahNumber);
    if (audioUrl == null || audioUrl.isEmpty) return;

    final item = RecitationItem(
      title: surahName,
      subtitle: station.name,
      emoji: station.iconEmoji,
      audioUrl: audioUrl,
      imageUrl: station.imageUrl,
    );

    await downloadItem(
      item,
      customDir: station.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
      customFileName: surahName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
    );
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
    _itemUrls.clear();
    _itemTitles.clear();
    _itemSubtitles.clear();
    _pendingMeta.clear();
    _cancelFlags.clear();
    _pauseFlags.clear();
    _baseDirOverride = baseDirOverride;
    _prefsChain = Future<void>.value();
    DownloadNotificationService().updateSource(_notificationSource, const []);
  }
}

class _QueuedDownloadTask {
  final RecitationItem item;
  final String itemId;
  final String? customDir;
  final String? customFileName;

  _QueuedDownloadTask({
    required this.item,
    required this.itemId,
    this.customDir,
    this.customFileName,
  });
}
