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
import '../../models/radio_station.dart';
import '../../services/radio_download_service.dart';
import '../models/downloadable_item.dart';

class _ItemDownloadCancelledException implements Exception {
  const _ItemDownloadCancelledException();
}

class ItemDownloadService extends ChangeNotifier {
  static final ItemDownloadService _instance =
      ItemDownloadService._internal();
  factory ItemDownloadService() => _instance;
  ItemDownloadService._internal();

  static const int _minValidAudioBytes = 1000;

  final Queue<_QueuedDownloadTask> _queue = Queue<_QueuedDownloadTask>();
  final Set<String> _queuedOrActive = {};
  bool _isProcessingQueue = false;
  String? _activeTaskId;

  // خريطة حالات التحميل - المفتاح هو id العنصر
  final Map<String, DownloadableItemInfo> _downloads = {};
  final Map<String, String> _itemUrls = {};
  final Map<String, String> _itemTitles = {};
  final Map<String, String> _itemSubtitles = {};
  final Map<String, bool> _cancelFlags = {};
  final Map<String, http.Client> _activeClients = {};
  Future<void> _prefsChain = Future<void>.value();

  Future<void> _enqueuePrefs(Future<void> Function() action) {
    final next = _prefsChain.then((_) => action());
    _prefsChain = next.catchError((Object e) {
      debugPrint('⚠️ ItemDownload prefs chain error: $e');
    });
    return next;
  }

  List<String> _currentDownloadedKeys() => _downloads.entries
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

  // ══ تهيئة ══
  Future<void> init() async {
    await _loadSavedDownloads();
  }

  /// تحميل مع مجلد واسم مخصص
  Future<void> downloadItem(
    RecitationItem item, {
    String? customDir,
    String? customFileName,
  }) async {
    final itemId = _itemId(item);

    if (item.audioUrl == null || item.audioUrl!.isEmpty) return;

    // ✅ إذا كان في الطابور أو جاري التحميل
    if (_queuedOrActive.contains(itemId)) return;

    _cancelFlags[itemId] = false;
    _queuedOrActive.add(itemId);

    _downloads[itemId] = DownloadableItemInfo(
      itemId: itemId,
      status: ItemDownloadStatus.downloading,
      progress: 0,
    );

    _queue.add(
      _QueuedDownloadTask(
        item: item,
        itemId: itemId,
        customDir: customDir,
        customFileName: customFileName,
      ),
    );

    notifyListeners();
    _processQueue();
  }

  Future<void> _processQueue() async {
    if (_isProcessingQueue) return;
    _isProcessingQueue = true;

    while (_queue.isNotEmpty) {
      final task = _queue.removeFirst();
      _activeTaskId = task.itemId;

      if (_cancelFlags[task.itemId] == true) {
        _markAsNotDownloaded(task.itemId);
        _queuedOrActive.remove(task.itemId);
        continue;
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
  }

  Future<void> _performDownload(_QueuedDownloadTask task) async {
    final item = task.item;
    final itemId = task.itemId;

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
      final tmpFile = File('${file.path}.tmp');

      // ✅ إذا الملف موجود سابقاً
      if (await file.exists()) {
        final existingSize = await file.length();
        if (existingSize >= _minValidAudioBytes) {
          _downloads[itemId] = DownloadableItemInfo(
            itemId: itemId,
            status: ItemDownloadStatus.downloaded,
            progress: 1.0,
            localPath: file.path,
          );
          if (item.audioUrl != null) {
            _itemUrls[itemId] = item.audioUrl!;
          }
          await _saveDownload(itemId, file.path, audioUrl: item.audioUrl);
          _notifyRadioOnSurahDownloaded(item.audioUrl, file.path);
          notifyListeners();
          return;
        }
      }

      final request = http.Request('GET', Uri.parse(item.audioUrl!));
      request.headers.addAll({
        'User-Agent': 'Mozilla/5.0',
        'Accept': '*/*',
      });

      final client = http.Client();
      _activeClients[itemId] = client;
      IOSink? sink;
      var completedSuccessfully = false;

      try {
        final response = await client
            .send(request)
            .timeout(const Duration(minutes: 30));

        if (response.statusCode != 200) {
          throw Exception('فشل التحميل: ${response.statusCode}');
        }

        final totalBytes = response.contentLength ?? 0;
        int receivedBytes = 0;
        double lastNotifiedProgress = 0;
        var lastNotifyTime = DateTime.now();

        sink = tmpFile.openWrite();

        await for (final chunk in response.stream) {
          if (_cancelFlags[itemId] == true) {
            throw const _ItemDownloadCancelledException();
          }

          receivedBytes += chunk.length;
          sink.add(chunk);

          if (totalBytes > 0) {
            final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
            final now = DateTime.now();
            if ((progress - lastNotifiedProgress).abs() >= 0.02 ||
                now.difference(lastNotifyTime).inMilliseconds >= 200) {
              _downloads[itemId]?.progress = progress;
              lastNotifiedProgress = progress;
              lastNotifyTime = now;
              notifyListeners();
            }
          }
        }

        if (_cancelFlags[itemId] == true) {
          throw const _ItemDownloadCancelledException();
        }

        await sink.flush();
        await sink.close();
        sink = null;

        final savedSize = await tmpFile.length();
        if (savedSize < _minValidAudioBytes ||
            (totalBytes > 0 && receivedBytes < totalBytes)) {
          throw Exception('الملف المحمّل غير صالح');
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
        if (identical(_activeClients[itemId], client)) {
          _activeClients.remove(itemId);
        }
        client.close();
        if (!completedSuccessfully && await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
      }

      _downloads[itemId] = DownloadableItemInfo(
        itemId: itemId,
        status: ItemDownloadStatus.downloaded,
        progress: 1.0,
        localPath: file.path,
      );
      if (item.audioUrl != null) {
        _itemUrls[itemId] = item.audioUrl!;
      }
      _itemTitles[itemId] = item.title;
      _itemSubtitles[itemId] = item.subtitle;

      await _saveDownload(
        itemId,
        file.path,
        audioUrl: item.audioUrl,
        title: item.title,
        subtitle: item.subtitle,
      );
      _notifyRadioOnSurahDownloaded(item.audioUrl, file.path);
      notifyListeners();
    } on _ItemDownloadCancelledException {
      _markAsNotDownloaded(itemId);
      notifyListeners();
    } catch (e) {
      if (_cancelFlags[itemId] == true) {
        _markAsNotDownloaded(itemId);
      } else {
        _downloads[itemId]?.status = ItemDownloadStatus.error;
        _downloads[itemId]?.error = e.toString();
      }
      notifyListeners();
    }
  }

  void _markAsNotDownloaded(String itemId) {
    _downloads[itemId]?.status = ItemDownloadStatus.notDownloaded;
    _downloads[itemId]?.progress = 0;
    _downloads[itemId]?.localPath = null;
    _downloads[itemId]?.error = null;
  }

  Future<bool> verifyDownload(String itemId) async {
    final path = _downloads[itemId]?.localPath;
    if (path == null) {
      debugPrint('❌ verify: لا يوجد مسار لـ $itemId');
      return false;
    }

    final file = File(path);
    final exists = await file.exists();
    final size = exists ? await file.length() : 0;

    debugPrint('🔍 verify: $itemId');
    debugPrint('   path: $path');
    debugPrint('   exists: $exists');
    debugPrint('   size: $size bytes');

    return exists && size >= _minValidAudioBytes;
  }

  // ══ إلغاء التحميل ══
  void cancelDownload(String itemId) {
    _cancelFlags[itemId] = true;
    _activeClients.remove(itemId)?.close();

    // ✅ إذا لم يبدأ بعد، أخرجه من الطابور فوراً
    if (_activeTaskId != itemId) {
      _queue.removeWhere((task) => task.itemId == itemId);
      _queuedOrActive.remove(itemId);
      _markAsNotDownloaded(itemId);
      notifyListeners();
    }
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
      _downloads.remove(itemId);
      await _removeDownload(itemId);

      final match = _matchStationSurah(savedUrl);
      if (match != null) {
        RadioDownloadService().unregisterExternalSurah(
          match.station.id,
          match.surahNumber,
          deletedPath: path,
        );
      }

      notifyListeners();
    } catch (e) {
      debugPrint('❌ خطأ حذف: $e');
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
      if (bytes < 1024 * 1024) {
        return '${(bytes / 1024).toStringAsFixed(1)} KB';
      }
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return '0 MB';
    }
  }

  // ══ ID العنصر (ثابت عبر الجلسات باستخدام SHA-256) ══
  static String itemIdFromRecitationItem(RecitationItem item) =>
      _itemId(item);

  static String _itemId(RecitationItem item) {
    final bytes = utf8.encode('${item.title}_${item.audioUrl ?? ''}');
    return sha256.convert(bytes).toString().substring(0, 16);
  }

  // ══ مجلد التحميل (Scoped Storage داخل التطبيق دائماً) ══
  Future<Directory> _getItemDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/items_offline');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  // ══ حفظ واسترجاع ══
  Future<void> _loadSavedDownloads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getStringList('item_downloads_keys') ?? [];
      final validKeys = <String>[];
      var pruned = false;

      debugPrint('📂 تحميل ${keys.length} عناصر محفوظة...');

      for (final key in keys) {
        final path = prefs.getString('item_path_$key');
        final savedUrl = prefs.getString('item_url_$key');
        final savedTitle = prefs.getString('item_title_$key');
        final savedSubtitle = prefs.getString('item_subtitle_$key');

        if (path != null) {
          final file = File(path);
          if (await file.exists() && await file.length() >= _minValidAudioBytes) {
            validKeys.add(key);
            _downloads[key] = DownloadableItemInfo(
              itemId: key,
              status: ItemDownloadStatus.downloaded,
              progress: 1.0,
              localPath: path,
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
          } else {
            pruned = true;
            await prefs.remove('item_path_$key');
            await prefs.remove('item_url_$key');
            await prefs.remove('item_title_$key');
            await prefs.remove('item_subtitle_$key');
          }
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

  bool isSurahMirroredUrl(String? url) => _matchStationSurah(url) != null;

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
      final rawFile = info.localPath!.split(Platform.pathSeparator).last.split('/').last;
      final fallbackTitle = rawFile
          .replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '')
          .replaceAll('_', ' ')
          .trim();
      items.add((
        itemId: entry.key,
        localPath: info.localPath!,
        title: _itemTitles[entry.key] ?? (fallbackTitle.isNotEmpty ? fallbackTitle : entry.key),
        subtitle: _itemSubtitles[entry.key] ?? '',
        audioUrl: url,
      ));
    }
    return items;
  }

  void notifyBatchChanged() => notifyListeners();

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

    if (_downloads[itemId]?.status == ItemDownloadStatus.downloading) {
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
    );
    _itemUrls[itemId] = primaryUrl;
    unawaited(_saveDownload(itemId, path, audioUrl: primaryUrl));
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

    // إنشاء RecitationItem للتوافق مع النظام الموجود
    final item = RecitationItem(
      title: surahName,
      subtitle: station.name,
      emoji: station.iconEmoji,
      audioUrl: audioUrl,
      imageUrl: station.imageUrl,
    );

    // استخدام نفس منطق التحميل الموجود
    await downloadItem(
      item,
      customDir: station.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
      customFileName: surahName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
    );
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