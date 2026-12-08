import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';

class AdhanAudioService {
  static final AdhanAudioService instance = AdhanAudioService._();
  AdhanAudioService._();

  static const int _minValidAudioBytes = 1024;

  Future<Directory> _dir() async => getApplicationDocumentsDirectory();

  String _fileName(String id) => 'adhan_$id.mp3';

  Future<String?> getLocalPath(String id) async {
    try {
      final d = await _dir();
      final file = File('${d.path}/${_fileName(id)}');
      if (!await file.exists()) return null;
      if (await file.length() <= _minValidAudioBytes) {
        debugPrint('⚠️ Corrupt/empty audio file deleted: ${file.path}');
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }
      return file.path;
    } catch (e) {
      debugPrint('❌ Error getting local path for $id: $e');
      return null;
    }
  }

  Future<bool> isDownloaded(String id) async {
    return (await getLocalPath(id)) != null;
  }

  Future<String?> download({
    required String id,
    required String url,
    void Function(double progress)? onProgress,
  }) async {
    File? tempFile;
    try {
      final d = await _dir();
      final filePath = '${d.path}/${_fileName(id)}';
      final tempPath = '$filePath.tmp';
      tempFile = File(tempPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }

      debugPrint('⬇️ Downloading: $url');
      debugPrint('📁 Saving to: $filePath');

      final dio = Dio();
      await dio.download(
        url,
        tempPath,
        onReceiveProgress: (received, total) {
          if (total > 0 && onProgress != null) {
            onProgress(received / total);
          }
        },
      );

      if (!await tempFile.exists() ||
          await tempFile.length() <= _minValidAudioBytes) {
        debugPrint('❌ Downloaded file invalid or too small for $id');
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        return null;
      }

      final finalFile = File(filePath);
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await tempFile.rename(filePath);

      debugPrint('✅ Download complete: $id');
      return filePath;
    } catch (e) {
      debugPrint('❌ Download error for $id: $e');
      try {
        if (tempFile != null && await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      return null;
    }
  }

  /// ✅ جديد: دالة مختصرة للتحميل والحفظ
  Future<String?> downloadAndSave(String id, String url) async {
    final existing = await getLocalPath(id);
    if (existing != null) {
      debugPrint('✅ Already downloaded: $id');
      return existing;
    }
    return download(id: id, url: url);
  }

  Future<void> deleteDownloaded(String id) async {
    try {
      final d = await _dir();
      final file = File('${d.path}/${_fileName(id)}');
      if (await file.exists()) {
        await file.delete();
        debugPrint('🗑️ Deleted: $id');
      }
    } catch (e) {
      debugPrint('❌ Error deleting $id: $e');
    }
  }

  /// ✅ جديد: حذف جميع ملفات الأذان
  Future<void> deleteAllDownloaded() async {
    try {
      final d = await _dir();
      final files = d.listSync();
      for (final file in files) {
        if (file.path.contains('adhan_') && file.path.endsWith('.mp3')) {
          await File(file.path).delete();
        }
      }
    } catch (e) {
      debugPrint('❌ Error deleting all: $e');
    }
  }
}
