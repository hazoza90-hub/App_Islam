// lib/screens/radio/widgets_recitations_screen/models/downloadable_item.dart

enum ItemDownloadStatus {
  notDownloaded,
  queued,
  downloading,
  paused,
  downloaded,
  error,
}

class DownloadableItemInfo {
  final String itemId;
  ItemDownloadStatus status;
  double progress;
  int receivedBytes;
  int totalBytes;
  double bytesPerSecond;
  int downloadedCount;
  int totalCount;
  String? localPath;
  String? partPath;
  String? title;
  String? subtitle;
  String? url;
  String? error;

  DownloadableItemInfo({
    required this.itemId,
    this.status = ItemDownloadStatus.notDownloaded,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0.0,
    this.downloadedCount = 0,
    this.totalCount = 1,
    this.localPath,
    this.partPath,
    this.title,
    this.subtitle,
    this.url,
    this.error,
  });

  bool get isDownloaded => status == ItemDownloadStatus.downloaded;
  bool get isDownloading => status == ItemDownloadStatus.downloading;
  bool get isQueued => status == ItemDownloadStatus.queued;
  bool get isPaused => status == ItemDownloadStatus.paused;
  bool get isError => status == ItemDownloadStatus.error;
  bool get hasKnownTotal => totalBytes > 0;
  int get remainingBytes =>
      totalBytes > receivedBytes ? totalBytes - receivedBytes : 0;

  int? get estimatedRemainingSeconds {
    if (status != ItemDownloadStatus.downloading) return null;
    if (bytesPerSecond <= 1.0 || totalBytes <= receivedBytes) return null;
    return ((totalBytes - receivedBytes) / bytesPerSecond).ceil();
  }
}
