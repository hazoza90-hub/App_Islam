// lib/screens/radio/models/download_progress_info.dart

import 'dart:async';
import 'dart:io';

import 'recitation_models.dart';

/// Unified status for all download types (surahs, recitations, videos).
enum UnifiedDownloadStatus {
  notDownloaded,
  queued,
  downloading,
  paused,
  downloaded,
  error,
}

/// Logical media category for grouping & notification copy.
enum DownloadMediaKind {
  surah,
  recitation,
  video,
}

/// Immutable snapshot describing the state and metrics of a single download.
class DownloadProgressInfo {
  final String id;
  final String title;
  final String subtitle;
  final DownloadMediaKind kind;
  final String url;
  final UnifiedDownloadStatus status;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String? localPath;
  final String? partPath;
  final String? error;

  const DownloadProgressInfo({
    required this.id,
    required this.title,
    this.subtitle = '',
    required this.kind,
    required this.url,
    this.status = UnifiedDownloadStatus.notDownloaded,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0.0,
    this.localPath,
    this.partPath,
    this.error,
  });

  bool get hasKnownTotal => totalBytes > 0;

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  int get percent => (progress * 100).round().clamp(0, 100);

  int get remainingBytes =>
      totalBytes > receivedBytes ? totalBytes - receivedBytes : 0;

  int? get estimatedRemainingSeconds {
    if (status != UnifiedDownloadStatus.downloading) return null;
    if (bytesPerSecond <= 1.0 || totalBytes <= receivedBytes) return null;
    return ((totalBytes - receivedBytes) / bytesPerSecond).ceil();
  }

  bool get isDownloading => status == UnifiedDownloadStatus.downloading;
  bool get isQueued => status == UnifiedDownloadStatus.queued;
  bool get isPaused => status == UnifiedDownloadStatus.paused;
  bool get isDownloaded => status == UnifiedDownloadStatus.downloaded;
  bool get isError => status == UnifiedDownloadStatus.error;

  /// True for items that should appear in "جارٍ التحميل الآن".
  bool get isTrackedActive =>
      status == UnifiedDownloadStatus.downloading ||
      status == UnifiedDownloadStatus.queued ||
      status == UnifiedDownloadStatus.paused ||
      status == UnifiedDownloadStatus.error;

  DownloadProgressInfo copyWith({
    String? id,
    String? title,
    String? subtitle,
    DownloadMediaKind? kind,
    String? url,
    UnifiedDownloadStatus? status,
    int? receivedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? localPath,
    String? partPath,
    String? error,
    bool clearError = false,
  }) {
    return DownloadProgressInfo(
      id: id ?? this.id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      kind: kind ?? this.kind,
      url: url ?? this.url,
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      localPath: localPath ?? this.localPath,
      partPath: partPath ?? this.partPath,
      error: clearError ? null : (error ?? this.error),
    );
  }

  // ══════════════════════════════════════════════════════
  // Formatting helpers
  // ══════════════════════════════════════════════════════

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 KB';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes < mb) {
      return '${(bytes / kb).toStringAsFixed(bytes < 10 * kb ? 1 : 0)} KB';
    }
    if (bytes < gb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    return '${(bytes / gb).toStringAsFixed(2)} GB';
  }

  static String formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    if (bytesPerSecond < mb) {
      return '${(bytesPerSecond / kb).toStringAsFixed(0)} KB/s';
    }
    return '${(bytesPerSecond / mb).toStringAsFixed(1)} MB/s';
  }

  static String formatEta(int? seconds) {
    if (seconds == null || seconds <= 0) return '';
    if (seconds < 60) {
      return '~$seconds ث';
    }
    final mins = seconds ~/ 60;
    final remSecs = seconds % 60;
    if (mins < 60) {
      return remSecs > 0 ? '~$mins د $remSecs ث' : '~$mins د';
    }
    final hours = mins ~/ 60;
    final remMins = mins % 60;
    return remMins > 0 ? '~$hours س $remMins د' : '~$hours س';
  }

  /// Short Arabic status label.
  static String statusLabel(UnifiedDownloadStatus status) {
    switch (status) {
      case UnifiedDownloadStatus.notDownloaded:
        return 'غير محمّل';
      case UnifiedDownloadStatus.queued:
        return 'في الانتظار';
      case UnifiedDownloadStatus.downloading:
        return 'جارٍ التحميل';
      case UnifiedDownloadStatus.paused:
        return 'متوقف مؤقتاً';
      case UnifiedDownloadStatus.downloaded:
        return 'تم التحميل';
      case UnifiedDownloadStatus.error:
        return 'فشل التحميل';
    }
  }

  /// Converts a raw exception into a concise user-friendly Arabic message.
  static String friendlyErrorMessage(Object error) {
    if (error is SocketException) {
      return 'انقطع الاتصال بالإنترنت. يمكنك استئناف التحميل لاحقاً';
    }
    if (error is TimeoutException) {
      return 'انتهت مهلة الاتصال بالخادم. حاول الاستئناف مجدداً';
    }
    if (error is HandshakeException) {
      return 'تعذر إنشاء اتصال آمن بالخادم';
    }
    final raw = error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('socketexception') ||
        lower.contains('network is unreachable') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection reset') ||
        lower.contains('connection aborted') ||
        lower.contains('connection closed')) {
      return 'انقطع الاتصال بالإنترنت. يمكنك استئناف التحميل لاحقاً';
    }
    if (lower.contains('timeoutexception') || lower.contains('timed out')) {
      return 'انتهت مهلة الاتصال بالخادم. حاول الاستئناف مجدداً';
    }
    if (lower.contains('404')) {
      return 'الملف غير متاح على الخادم (404)';
    }
    if (lower.contains('403')) {
      return 'تم رفض الوصول إلى الملف (403)';
    }
    if (lower.contains('416')) {
      return 'تعذر استئناف النطاق؛ أعد المحاولة للبدء من جديد';
    }
    if (lower.contains('500') || lower.contains('502') || lower.contains('503')) {
      return 'الخادم غير متاح مؤقتاً. حاول لاحقاً';
    }
    if (lower.contains('غير صالح') || lower.contains('غير مكتمل')) {
      return 'الملف المحمّل غير مكتمل. اضغط إعادة المحاولة';
    }
    if (lower.contains('no space') || lower.contains('enospc')) {
      return 'لا توجد مساحة تخزين كافية على الجهاز';
    }
    return 'تعذر إكمال التحميل. تحقق من الاتصال وحاول مجدداً';
  }

  /// Parses the total byte size from an HTTP `Content-Range` header.
  /// Examples:
  /// - `bytes 100-999/1000` -> `1000`
  /// - `bytes */1000` -> `1000`
  /// - `bytes 0-99/*` -> `0`
  static int parseTotalBytesFromContentRange(String? headerValue) {
    if (headerValue == null || headerValue.isEmpty) return 0;
    final slash = headerValue.lastIndexOf('/');
    if (slash < 0 || slash >= headerValue.length - 1) return 0;
    final totalPart = headerValue.substring(slash + 1).trim();
    if (totalPart == '*') return 0;
    return int.tryParse(totalPart) ?? 0;
  }

  /// Returns true when a URL points to an `.mp4` file (ignoring query/fragment).
  static bool isMp4Url(String? url) {
    if (url == null || url.trim().isEmpty) return false;
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    final path = (uri?.path ?? trimmed).toLowerCase();
    return path.endsWith('.mp4') || path.endsWith('.m4v');
  }

  /// Determines whether an item's audio and video represent a single shared
  /// non-YouTube MP4 file that should be downloaded once via VideoDownloadService.
  static bool isSharedMp4Media({
    required String? audioUrl,
    required String? videoUrl,
    required VideoSource? videoSource,
  }) {
    if (videoSource == VideoSource.youtube) return false;
    final a = audioUrl?.trim() ?? '';
    final v = videoUrl?.trim() ?? '';
    if (a.isNotEmpty && v.isNotEmpty) {
      final isVHttp = v.startsWith('http://') || v.startsWith('https://');
      if (isVHttp) {
        if (a == v) return true;
        final ua = Uri.tryParse(a);
        final uv = Uri.tryParse(v);
        if (ua != null && uv != null && ua.toString() == uv.toString()) {
          return true;
        }
      }
    }
    if (isMp4Url(a) && (a.startsWith('http://') || a.startsWith('https://'))) {
      return true;
    }
    return false;
  }
}

/// Exponential moving average (EMA) throughput estimator.
class DownloadSpeedEstimator {
  static const double _alpha = 0.25;

  double _emaBytesPerSec = 0.0;
  int _lastSampleBytes = 0;
  DateTime _lastSampleTime;

  DownloadSpeedEstimator({
    int initialBytes = 0,
    DateTime? startTime,
  })  : _lastSampleBytes = initialBytes,
        _lastSampleTime = startTime ?? DateTime.now();

  double get bytesPerSecond => _emaBytesPerSec;

  /// Updates the estimate with the current cumulative [receivedBytes].
  /// Returns the smoothed bytes/sec.
  double update(int receivedBytes, {DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    final elapsedMs = currentTime.difference(_lastSampleTime).inMilliseconds;
    if (elapsedMs < 150) return _emaBytesPerSec;

    final deltaBytes = receivedBytes - _lastSampleBytes;
    if (deltaBytes >= 0) {
      final instant = deltaBytes / (elapsedMs / 1000.0);
      if (_emaBytesPerSec <= 0.0) {
        _emaBytesPerSec = instant;
      } else {
        _emaBytesPerSec = (_alpha * instant) + ((1 - _alpha) * _emaBytesPerSec);
      }
    }
    _lastSampleBytes = receivedBytes;
    _lastSampleTime = currentTime;
    return _emaBytesPerSec;
  }

  void reset({int initialBytes = 0, DateTime? startTime}) {
    _emaBytesPerSec = 0.0;
    _lastSampleBytes = initialBytes;
    _lastSampleTime = startTime ?? DateTime.now();
  }
}

/// Serializes persistent metadata for paused/error/queued downloads.
class PendingDownloadMeta {
  final String id;
  final String url;
  final String title;
  final String subtitle;
  final String partPath;
  final String finalPath;
  final int receivedBytes;
  final int totalBytes;
  final String? customDir;
  final String? customFileName;
  final String status; // 'queued' | 'downloading' | 'paused' | 'error'
  final String? error;

  const PendingDownloadMeta({
    required this.id,
    required this.url,
    required this.title,
    this.subtitle = '',
    required this.partPath,
    required this.finalPath,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.customDir,
    this.customFileName,
    this.status = 'paused',
    this.error,
  });

  PendingDownloadMeta copyWith({
    String? url,
    String? title,
    String? subtitle,
    String? partPath,
    String? finalPath,
    int? receivedBytes,
    int? totalBytes,
    String? customDir,
    String? customFileName,
    String? status,
    String? error,
    bool clearError = false,
  }) {
    return PendingDownloadMeta(
      id: id,
      url: url ?? this.url,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      partPath: partPath ?? this.partPath,
      finalPath: finalPath ?? this.finalPath,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      customDir: customDir ?? this.customDir,
      customFileName: customFileName ?? this.customFileName,
      status: status ?? this.status,
      error: clearError ? null : (error ?? this.error),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        'subtitle': subtitle,
        'partPath': partPath,
        'finalPath': finalPath,
        'receivedBytes': receivedBytes,
        'totalBytes': totalBytes,
        if (customDir != null) 'customDir': customDir,
        if (customFileName != null) 'customFileName': customFileName,
        'status': status,
        if (error != null) 'error': error,
      };

  static PendingDownloadMeta? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString();
    final url = json['url']?.toString();
    final title = json['title']?.toString();
    final partPath = json['partPath']?.toString();
    final finalPath = json['finalPath']?.toString();
    if (id == null ||
        id.isEmpty ||
        url == null ||
        url.isEmpty ||
        partPath == null ||
        partPath.isEmpty ||
        finalPath == null ||
        finalPath.isEmpty) {
      return null;
    }
    return PendingDownloadMeta(
      id: id,
      url: url,
      title: title ?? id,
      subtitle: json['subtitle']?.toString() ?? '',
      partPath: partPath,
      finalPath: finalPath,
      receivedBytes: (json['receivedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      customDir: json['customDir']?.toString(),
      customFileName: json['customFileName']?.toString(),
      status: json['status']?.toString() ?? 'paused',
      error: json['error']?.toString(),
    );
  }
}
