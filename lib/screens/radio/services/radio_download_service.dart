// lib/screens/radio/services/radio_download_service.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/quran_data.dart';
import '../data/radio_data.dart';
import '../models/download_progress_info.dart';
import '../models/radio_station.dart';
import 'download_notification_service.dart';
import '../widgets_recitations_screen/services/item_download_service.dart';

enum DownloadStatus { notDownloaded, downloading, downloaded, error }

class SurahDownloadState {
  final int surahNumber;
  bool isDownloaded;
  bool isDownloading;

  SurahDownloadState({
    required this.surahNumber,
    this.isDownloaded = false,
    this.isDownloading = false,
  });
}

class StationDownloadInfo {
  final int stationId;
  DownloadStatus status;
  int downloadedCount;
  int totalToDownload;
  double progress;
  int receivedBytes;
  int totalBytes;
  double bytesPerSecond;
  String? currentSurahName;
  String? error;
  bool isCancelled;
  // السور المحملة فعلياً
  Set<int> downloadedSurahs;

  StationDownloadInfo({
    required this.stationId,
    this.status = DownloadStatus.notDownloaded,
    this.downloadedCount = 0,
    this.totalToDownload = 0,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0.0,
    this.currentSurahName,
    this.error,
    this.isCancelled = false,
    Set<int>? downloadedSurahs,
  }) : downloadedSurahs = downloadedSurahs ?? {};

  bool get hasDownloads => downloadedSurahs.isNotEmpty;
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}

class RadioDownloadService extends ChangeNotifier {
  static final RadioDownloadService _instance =
      RadioDownloadService._internal();
  factory RadioDownloadService() => _instance;
  RadioDownloadService._internal();

  static const int _minValidAudioBytes = 1000;

  final Map<int, StationDownloadInfo> _downloadInfo = {};
  final Map<int, bool> _cancelFlags = {};
  final Map<int, http.Client> _activeClients = {};
  final Set<int> _activeStationDownloads = {};
  final Map<int, Set<int>> _nativeSurahNumbers = {};
  final Map<int, Map<int, String>> _nativeSurahPaths = {};
  final Map<int, Map<int, String>> _externalSurahPaths = {};
  Future<void> _prefsChain = Future<void>.value();

  Future<void> _enqueuePrefs(Future<void> Function() action) {
    final next = _prefsChain.then((_) => action());
    _prefsChain = next.catchError((Object e) {
      debugPrint('⚠️ RadioDownload prefs chain error: $e');
    });
    return next;
  }

  List<DownloadProgressInfo> get activeTasks {
    final list = <DownloadProgressInfo>[];
    for (final entry in _downloadInfo.entries) {
      final info = entry.value;
      if (info.status != DownloadStatus.downloading) continue;
      final station = RadioStationsData.byId(entry.key);
      final title =
          info.currentSurahName != null && info.currentSurahName!.isNotEmpty
              ? '${station?.name ?? ''} • ${info.currentSurahName}'
              : (station?.name ?? 'إذاعة ${entry.key}');
      list.add(
        DownloadProgressInfo(
          id: 'radio_${entry.key}',
          title: title,
          subtitle: '${info.downloadedCount} / ${info.totalToDownload} سورة',
          kind: DownloadMediaKind.surah,
          url: station?.downloadBaseUrl ?? '',
          status: UnifiedDownloadStatus.downloading,
          receivedBytes: info.receivedBytes,
          totalBytes: info.totalBytes,
          bytesPerSecond: info.bytesPerSecond,
        ),
      );
    }
    return list;
  }

  void _syncNotification() {
    DownloadNotificationService().updateSource('radio', activeTasks);
  }

  StationDownloadInfo? getInfo(int stationId) => _downloadInfo[stationId];

  DownloadStatus getStatus(int stationId) =>
      _downloadInfo[stationId]?.status ?? DownloadStatus.notDownloaded;

  double getProgress(int stationId) =>
      _downloadInfo[stationId]?.progress ?? 0;

  bool isSurahDownloaded(int stationId, int surahNumber) =>
      _downloadInfo[stationId]?.downloadedSurahs.contains(surahNumber) ?? false;

  Set<int> getDownloadedSurahs(int stationId) =>
      _downloadInfo[stationId]?.downloadedSurahs ?? {};

  Map<int, Set<int>> get allDownloadedSurahsByStation {
    final result = <int, Set<int>>{};
    for (final entry in _downloadInfo.entries) {
      if (entry.value.downloadedSurahs.isNotEmpty) {
        result[entry.key] = Set<int>.from(entry.value.downloadedSurahs);
      }
    }
    return result;
  }

  int get totalDownloadedSurahsCount => _downloadInfo.values.fold<int>(
    0,
    (sum, info) => sum + info.downloadedSurahs.length,
  );

  // ══ تهيئة ══
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final downloaded = prefs.getStringList('downloaded_stations') ?? [];
    final itemService = ItemDownloadService();
    var anyMirrored = false;

    for (final idStr in downloaded) {
      final id = int.tryParse(idStr);
      if (id == null) continue;

      final dir = await _getStationDir(id);
      final nativeSurahs = <int>{};
      final nativePaths = <int, String>{};
      final station = RadioStationsData.byId(id);

      if (await dir.exists()) {
        final entities = await dir.list().toList();
        for (final file in entities.whereType<File>()) {
          if (file.path.endsWith('.tmp')) {
            try {
              await file.delete();
            } catch (_) {}
            continue;
          }
          if (file.path.endsWith('.part')) {
            // Never delete .part files during init()
            continue;
          }
          if (!file.path.endsWith('.mp3')) continue;
          final size = await file.length();
          if (size < _minValidAudioBytes) continue;

          final name = file.path
              .split(Platform.pathSeparator)
              .last
              .split('/')
              .last
              .replaceAll('.mp3', '');
          final num = int.tryParse(name);
          if (num != null) {
            nativeSurahs.add(num);
            nativePaths[num] = file.path;
            if (station != null) {
              if (itemService.mirrorSurahFromRadioDownload(
                station,
                num,
                file.path,
                notify: false,
              )) {
                anyMirrored = true;
              }
            }
          }
        }
      }

      if (nativeSurahs.isNotEmpty) {
        _nativeSurahNumbers[id] = nativeSurahs;
        _nativeSurahPaths[id] = nativePaths;
      }

      final combined = <int>{
        ...nativeSurahs,
        ...(_externalSurahPaths[id]?.keys ?? const <int>[]),
      };

      if (combined.isNotEmpty) {
        _downloadInfo[id] = StationDownloadInfo(
          stationId: id,
          status: DownloadStatus.downloaded,
          downloadedCount: combined.length,
          downloadedSurahs: combined,
          progress: 1.0,
        );
      }
    }
    if (anyMirrored) {
      itemService.notifyBatchChanged();
    }
    notifyListeners();
  }

  // ══ توحيد السور المحملة من ItemDownloadService ══
  void registerExternalSurah(int stationId, int surahNumber, String path) {
    final extMap = _externalSurahPaths.putIfAbsent(stationId, () => {});
    if (extMap[surahNumber] == path &&
        (_downloadInfo[stationId]?.downloadedSurahs.contains(surahNumber) ??
            false)) {
      return;
    }
    extMap[surahNumber] = path;

    final info = _downloadInfo.putIfAbsent(
      stationId,
      () => StationDownloadInfo(stationId: stationId),
    );
    info.downloadedSurahs.add(surahNumber);
    if (info.status != DownloadStatus.downloading) {
      info.status = DownloadStatus.downloaded;
      info.downloadedCount = info.downloadedSurahs.length;
      info.progress = 1.0;
    }

    unawaited(_saveDownloadedStation(stationId));
    notifyListeners();
  }

  void unregisterExternalSurah(
    int stationId,
    int surahNumber, {
    String? deletedPath,
  }) {
    _externalSurahPaths[stationId]?.remove(surahNumber);
    if (_externalSurahPaths[stationId]?.isEmpty ?? false) {
      _externalSurahPaths.remove(stationId);
    }

    final nativePath = _nativeSurahPaths[stationId]?[surahNumber];
    final surahFileSuffix = '${surahNumber.toString().padLeft(3, '0')}.mp3';
    final deletedMatchesNative =
        deletedPath != null &&
        ((nativePath != null && deletedPath == nativePath) ||
            (deletedPath.contains('radio_offline') &&
                deletedPath.endsWith(surahFileSuffix)));
    final nativeMissingOnDisk =
        nativePath != null && !File(nativePath).existsSync();

    if (deletedMatchesNative || nativeMissingOnDisk) {
      _nativeSurahPaths[stationId]?.remove(surahNumber);
      if (_nativeSurahPaths[stationId]?.isEmpty ?? false) {
        _nativeSurahPaths.remove(stationId);
      }
      _nativeSurahNumbers[stationId]?.remove(surahNumber);
      if (_nativeSurahNumbers[stationId]?.isEmpty ?? false) {
        _nativeSurahNumbers.remove(stationId);
      }
    }

    final hasNative =
        _nativeSurahNumbers[stationId]?.contains(surahNumber) ?? false;
    final info = _downloadInfo[stationId];
    if (!hasNative && info != null) {
      info.downloadedSurahs.remove(surahNumber);
      if (info.downloadedSurahs.isEmpty &&
          info.status != DownloadStatus.downloading) {
        info.status = DownloadStatus.notDownloaded;
        info.downloadedCount = 0;
        info.progress = 0;
        unawaited(_removeDownloadedStation(stationId));
      } else if (info.status != DownloadStatus.downloading) {
        info.downloadedCount = info.downloadedSurahs.length;
      }
    }
    notifyListeners();
  }

  // ══ تحميل سور محددة (Streaming ذري بـ .tmp وإلغاء فوري) ══
  Future<void> downloadSurahs({
    required IslamicRadioStation station,
    required List<int> surahNumbers,
  }) async {
    if (station.downloadBaseUrl == null) return;
    if (_activeStationDownloads.contains(station.id)) return;

    // السور التي تحتاج تحميل فعلي (غير موجودة)
    final existing = Set<int>.from(getDownloadedSurahs(station.id));
    final toDownload =
        surahNumbers.where((n) => !existing.contains(n)).toList();

    if (toDownload.isEmpty) return;

    _activeStationDownloads.add(station.id);
    _cancelFlags[station.id] = false;

    final info = _downloadInfo.putIfAbsent(
      station.id,
      () => StationDownloadInfo(
        stationId: station.id,
        downloadedSurahs: existing,
      ),
    );

    info.status = DownloadStatus.downloading;
    info.totalToDownload = toDownload.length;
    info.downloadedCount = 0;
    info.progress = 0;
    info.error = null;
    notifyListeners();

    try {
      final dir = await _getStationDir(station.id);
      if (!await dir.exists()) await dir.create(recursive: true);

      int done = 0;
      double lastNotifiedProgress = 0;
      var lastNotifyTime = DateTime.now();
      final itemService = ItemDownloadService();

      for (final surahNum in toDownload) {
        if (_cancelFlags[station.id] == true) {
          info.status =
              info.downloadedSurahs.isNotEmpty
                  ? DownloadStatus.downloaded
                  : DownloadStatus.notDownloaded;
          notifyListeners();
          return;
        }

        final url = station.surahUrl(surahNum);
        if (url == null) continue;

        final fileName = '${surahNum.toString().padLeft(3, '0')}.mp3';
        final file = File('${dir.path}/$fileName');
        final tmpFile = File('${file.path}.tmp');

        if (await file.exists() && await file.length() >= _minValidAudioBytes) {
          _nativeSurahNumbers.putIfAbsent(station.id, () => {}).add(surahNum);
          _nativeSurahPaths.putIfAbsent(station.id, () => {})[surahNum] =
              file.path;
          info.downloadedSurahs.add(surahNum);
          done++;
          info.downloadedCount = done;
          info.progress = done / toDownload.length;
          itemService.mirrorSurahFromRadioDownload(station, surahNum, file.path);
          notifyListeners();
          continue;
        }

        final client = http.Client();
        _activeClients[station.id] = client;
        IOSink? sink;
        var succeeded = false;

        try {
          try {
            final surahModel = QuranData.surahByNumber(surahNum);
            info.currentSurahName = surahModel.name;
          } catch (_) {}
          final request = http.Request('GET', Uri.parse(url))
            ..headers.addAll({'User-Agent': 'Mozilla/5.0', 'Accept': '*/*'});
          final response = await client
              .send(request)
              .timeout(const Duration(seconds: 30));

          if (response.statusCode != 200) {
            throw Exception('HTTP ${response.statusCode}');
          }

          final totalBytes = response.contentLength ?? 0;
          var receivedBytes = 0;
          final estimator = DownloadSpeedEstimator();
          info.receivedBytes = 0;
          info.totalBytes = totalBytes;
          info.bytesPerSecond = 0;
          sink = tmpFile.openWrite();

          await for (final chunk in response.stream) {
            if (_cancelFlags[station.id] == true) {
              throw const _DownloadCancelledException();
            }

            receivedBytes += chunk.length;
            sink.add(chunk);
            final speed = estimator.update(receivedBytes);

            final surahFraction =
                totalBytes > 0
                    ? (receivedBytes / totalBytes).clamp(0.0, 1.0)
                    : 0.0;
            final overallProgress =
                ((done + surahFraction) / toDownload.length).clamp(0.0, 1.0);

            final now = DateTime.now();
            if ((overallProgress - lastNotifiedProgress).abs() >= 0.02 ||
                now.difference(lastNotifyTime).inMilliseconds >= 250) {
              info.progress = overallProgress;
              info.receivedBytes = receivedBytes;
              info.totalBytes = totalBytes;
              info.bytesPerSecond = speed;
              lastNotifiedProgress = overallProgress;
              lastNotifyTime = now;
              _syncNotification();
              notifyListeners();
            }
          }

          if (_cancelFlags[station.id] == true) {
            throw const _DownloadCancelledException();
          }

          await sink.flush();
          await sink.close();
          sink = null;

          final savedSize = await tmpFile.length();
          if (savedSize < _minValidAudioBytes ||
              (totalBytes > 0 && receivedBytes < totalBytes)) {
            throw Exception('الملف المحمّل غير مكتمل');
          }

          if (await file.exists()) {
            await file.delete();
          }
          await tmpFile.rename(file.path);

          _nativeSurahNumbers.putIfAbsent(station.id, () => {}).add(surahNum);
          _nativeSurahPaths.putIfAbsent(station.id, () => {})[surahNum] =
              file.path;
          info.downloadedSurahs.add(surahNum);
          done++;
          succeeded = true;

          await _saveDownloadedStation(station.id);
          itemService.mirrorSurahFromRadioDownload(station, surahNum, file.path);
        } on _DownloadCancelledException {
          debugPrint('🛑 تم إلغاء تحميل السورة $surahNum');
        } catch (e) {
          debugPrint('❌ سورة $surahNum: $e');
        } finally {
          try {
            await sink?.close();
          } catch (_) {}
          if (identical(_activeClients[station.id], client)) {
            _activeClients.remove(station.id);
          }
          client.close();
          if (!succeeded && await tmpFile.exists()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
        }

        if (_cancelFlags[station.id] == true) {
          info.status =
              info.downloadedSurahs.isNotEmpty
                  ? DownloadStatus.downloaded
                  : DownloadStatus.notDownloaded;
          info.downloadedCount = done;
          info.progress =
              info.downloadedSurahs.isNotEmpty ? 1.0 : 0.0;
          notifyListeners();
          return;
        }

        info.downloadedCount = done;
        info.progress = done / toDownload.length;
        lastNotifiedProgress = info.progress;
        lastNotifyTime = DateTime.now();
        notifyListeners();

        await Future.delayed(const Duration(milliseconds: 120));
      }

      info.status =
          info.downloadedSurahs.isNotEmpty
              ? DownloadStatus.downloaded
              : DownloadStatus.error;

      if (info.downloadedSurahs.isNotEmpty) {
        await _saveDownloadedStation(station.id);
      }
    } catch (e) {
      info.status = DownloadStatus.error;
      info.error = e.toString();
    } finally {
      _activeClients.remove(station.id)?.close();
      _activeStationDownloads.remove(station.id);
      info.currentSurahName = null;
      info.bytesPerSecond = 0;
      _syncNotification();
    }

    notifyListeners();
  }

  // ══ تحميل جزء كامل ══
  Future<void> downloadJuz({
    required IslamicRadioStation station,
    required int juzNumber,
  }) async {
    final surahsInJuz = QuranData.surahsByJuz(juzNumber);
    final surahNumbers = surahsInJuz.map((s) => s.number).toList();
    await downloadSurahs(station: station, surahNumbers: surahNumbers);
  }

  // ══ تحميل سورة واحدة ══
  Future<void> downloadSingleSurah({
    required IslamicRadioStation station,
    required int surahNumber,
  }) async {
    await downloadSurahs(station: station, surahNumbers: [surahNumber]);
  }

  // ══ حذف سورة واحدة ══
  Future<void> deleteSurah(int stationId, int surahNumber) async {
    try {
      final dir = await _getStationDir(stationId);
      final fileName = '${surahNumber.toString().padLeft(3, '0')}.mp3';
      final file = File('${dir.path}/$fileName');
      if (await file.exists()) await file.delete();

      final extPath = _externalSurahPaths[stationId]?.remove(surahNumber);
      if (extPath != null) {
        final extFile = File(extPath);
        if (await extFile.exists()) await extFile.delete();
      }
      if (_externalSurahPaths[stationId]?.isEmpty ?? false) {
        _externalSurahPaths.remove(stationId);
      }

      _nativeSurahNumbers[stationId]?.remove(surahNumber);
      _nativeSurahPaths[stationId]?.remove(surahNumber);
      _downloadInfo[stationId]?.downloadedSurahs.remove(surahNumber);

      final station = RadioStationsData.byId(stationId);
      if (station != null) {
        ItemDownloadService().unmirrorSurahFromRadioDownload(
          station,
          surahNumber,
        );
      }

      if (_downloadInfo[stationId]?.downloadedSurahs.isEmpty == true) {
        _downloadInfo[stationId]!.status = DownloadStatus.notDownloaded;
        _downloadInfo[stationId]!.downloadedCount = 0;
        _downloadInfo[stationId]!.progress = 0;
        await _removeDownloadedStation(stationId);
      } else if (_downloadInfo[stationId] != null) {
        _downloadInfo[stationId]!.downloadedCount =
            _downloadInfo[stationId]!.downloadedSurahs.length;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('❌ حذف سورة: $e');
    }
  }

  // ══ حذف كل التحميلات ══
  Future<void> deleteAllDownloads(int stationId) async {
    try {
      cancelDownload(stationId);

      final existingSurahs = Set<int>.from(getDownloadedSurahs(stationId));
      final dir = await _getStationDir(stationId);
      if (await dir.exists()) await dir.delete(recursive: true);

      final extMap = _externalSurahPaths.remove(stationId);
      if (extMap != null) {
        for (final extPath in extMap.values) {
          final extFile = File(extPath);
          if (await extFile.exists()) await extFile.delete();
        }
      }

      _nativeSurahNumbers.remove(stationId);
      _nativeSurahPaths.remove(stationId);
      _downloadInfo.remove(stationId);
      await _removeDownloadedStation(stationId);

      final station = RadioStationsData.byId(stationId);
      if (station != null) {
        final itemService = ItemDownloadService();
        var anyUnmirrored = false;
        for (final surahNum in existingSurahs) {
          if (itemService.unmirrorSurahFromRadioDownload(
            station,
            surahNum,
            notify: false,
          )) {
            anyUnmirrored = true;
          }
        }
        if (anyUnmirrored) {
          itemService.notifyBatchChanged();
        }
      }

      notifyListeners();
    } catch (e) {
      debugPrint('❌ حذف كل التحميلات: $e');
    }
  }

  /// حذف جميع السور المحمّلة لجميع القراء
  Future<void> deleteAllStationsDownloads() async {
    final stationIds = <int>{
      ..._downloadInfo.keys,
      ..._nativeSurahNumbers.keys,
      ..._externalSurahPaths.keys,
    };
    for (final id in stationIds) {
      await deleteAllDownloads(id);
    }
  }

  void cancelDownload(int stationId) {
    _cancelFlags[stationId] = true;
    _activeClients.remove(stationId)?.close();
    _syncNotification();
  }

  // ══ الملفات المحملة ══
  Future<List<String>> getDownloadedPaths(int stationId) async {
    try {
      final bySurah = <int, String>{};

      final extMap = _externalSurahPaths[stationId];
      if (extMap != null) {
        for (final entry in extMap.entries) {
          final file = File(entry.value);
          if (await file.exists() &&
              await file.length() >= _minValidAudioBytes) {
            bySurah[entry.key] = file.path;
          }
        }
      }

      final dir = await _getStationDir(stationId);
      if (await dir.exists()) {
        final files =
            dir
                .listSync()
                .whereType<File>()
                .where((f) => f.path.endsWith('.mp3'))
                .toList();
        for (final f in files) {
          if (await f.length() < _minValidAudioBytes) continue;
          final name = f.path
              .split(Platform.pathSeparator)
              .last
              .split('/')
              .last
              .replaceAll('.mp3', '');
          final num = int.tryParse(name);
          if (num != null) {
            bySurah[num] = f.path;
          }
        }
      }

      final sortedKeys = bySurah.keys.toList()..sort();
      return sortedKeys.map((k) => bySurah[k]!).toList();
    } catch (_) {
      return [];
    }
  }

  Future<String?> getSurahPath(int stationId, int surahNumber) async {
    final dir = await _getStationDir(stationId);
    final fileName = '${surahNumber.toString().padLeft(3, '0')}.mp3';
    final file = File('${dir.path}/$fileName');
    if (await file.exists() && await file.length() >= _minValidAudioBytes) {
      return file.path;
    }
    final extPath = _externalSurahPaths[stationId]?[surahNumber];
    if (extPath != null) {
      final extFile = File(extPath);
      if (await extFile.exists() &&
          await extFile.length() >= _minValidAudioBytes) {
        return extFile.path;
      }
    }
    return null;
  }

  // ══ حجم التخزين ══
  Future<String> getStorageSize(int stationId) async {
    try {
      final paths = await getDownloadedPaths(stationId);
      if (paths.isEmpty) return '0 MB';
      int total = 0;
      for (final p in paths) {
        final file = File(p);
        if (await file.exists()) {
          total += await file.length();
        }
      }
      if (total < 1024 * 1024) {
        return '${(total / 1024).toStringAsFixed(1)} KB';
      }
      return '${(total / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return '0 MB';
    }
  }

  Future<Directory> _getStationDir(int stationId) async {
    final base = await getApplicationDocumentsDirectory();
    return Directory('${base.path}/radio_offline/$stationId');
  }

  Future<void> _saveDownloadedStation(int stationId) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final list = List<String>.from(
        prefs.getStringList('downloaded_stations') ?? [],
      );
      if (!list.contains(stationId.toString())) {
        list.add(stationId.toString());
        await prefs.setStringList('downloaded_stations', list);
      }
    });
  }

  Future<void> _removeDownloadedStation(int stationId) {
    return _enqueuePrefs(() async {
      final prefs = await SharedPreferences.getInstance();
      final list = List<String>.from(
        prefs.getStringList('downloaded_stations') ?? [],
      );
      list.remove(stationId.toString());
      await prefs.setStringList('downloaded_stations', list);
    });
  }
}