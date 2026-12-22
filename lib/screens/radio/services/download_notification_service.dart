// lib/screens/radio/services/download_notification_service.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../prayer/more/services/adahn_notification.dart';
import '../models/download_progress_info.dart';

/// Displays a single consolidated, silent Android progress notification for
/// all active downloads (audio, surahs, videos), and replaces it with a
/// completion notification when all active downloads finish.
///
/// Safe no-op in unit tests and non-Android platforms.
class DownloadNotificationService {
  static final DownloadNotificationService _instance =
      DownloadNotificationService._internal();
  factory DownloadNotificationService() => _instance;
  DownloadNotificationService._internal();

  // v2 uses Importance.defaultImportance (silent, no vibration) so Android/One UI
  // displays full progress text (%, MB, speed) instead of collapsing it.
  static const String channelId = 'radio_downloads_progress_v2';
  static const String channelName = 'تحميلات التلاوات والإذاعات';
  static const String channelDescription =
      'عرض تقدم تحميل السور والتلاوات والمقاطع المرئية';
  static const String openDownloadsPayload = 'open_downloads_hub';
  static const int ongoingNotificationId = 9401;
  static const int completedNotificationId = 9402;
  static const Duration _updateThrottle = Duration(seconds: 1);

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  VoidCallback? onOpenDownloadsTap;

  bool _initialized = false;
  bool _permissionRequestInFlight = false;
  bool _wasShowingOngoing = false;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastActiveCount = 0;

  final Map<String, List<DownloadProgressInfo>> _sourceTasks = {};
  final Set<String> _completedIdsThisBatch = {};
  String? _lastCompletedTitle;

  bool get _isAndroid {
    try {
      return !kIsWeb && Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  void handleNotificationPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    if (payload == openDownloadsPayload) {
      onOpenDownloadsTap?.call();
      return;
    }
    // Preserve AdahnNotification tap handling for non-download JSON payloads.
    final adahnHandler = AdahnNotification.instance.onNotificationTap;
    if (adahnHandler != null) {
      try {
        final data = jsonDecode(payload);
        if (data is Map) {
          adahnHandler(Map<String, dynamic>.from(data));
        }
      } catch (_) {}
    }
  }

  Future<bool> _ensureInitialized() async {
    if (!_isAndroid) return false;
    if (_initialized) return true;

    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(
        const InitializationSettings(android: androidInit),
        onDidReceiveNotificationResponse: (response) {
          handleNotificationPayload(response.payload);
        },
      );

      final androidPlugin =
          _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >();
      if (androidPlugin != null) {
        const channel = AndroidNotificationChannel(
          channelId,
          channelName,
          description: channelDescription,
          importance: Importance.defaultImportance,
          playSound: false,
          enableVibration: false,
          showBadge: false,
        );
        await androidPlugin.createNotificationChannel(channel);
      }
      _initialized = true;
      return true;
    } catch (e) {
      debugPrint('⚠️ DownloadNotificationService init skipped: $e');
      return false;
    }
  }

  /// Requests notification permission politely whenever a download starts and
  /// permission has not yet been granted (per user requirement).
  /// Never throws and never blocks the download regardless of user response.
  Future<void> ensurePermissionOnStart() async {
    if (!_isAndroid) return;
    if (_permissionRequestInFlight) return;
    _permissionRequestInFlight = true;
    try {
      final granted = await Permission.notification.isGranted;
      if (granted) return;
      await Permission.notification.request();
    } catch (e) {
      debugPrint('⚠️ Notification permission request skipped: $e');
    } finally {
      _permissionRequestInFlight = false;
    }
  }

  /// Called by each download service whenever its active/queued/paused/error
  /// list changes.
  void updateSource(String source, List<DownloadProgressInfo> tasks) {
    if (tasks.isEmpty) {
      _sourceTasks.remove(source);
    } else {
      _sourceTasks[source] = List<DownloadProgressInfo>.from(tasks);
    }
    unawaited(_syncNotification());
  }

  /// Records a completed item so a single summary notification is shown once
  /// the entire active batch finishes.
  void recordCompleted(String source, String itemId, {String? title}) {
    _completedIdsThisBatch.add('$source:$itemId');
    if (title != null && title.isNotEmpty) {
      _lastCompletedTitle = title;
    }
    unawaited(_syncNotification(force: true));
  }

  List<DownloadProgressInfo> _activeDownloadingOrQueued() {
    final active = <DownloadProgressInfo>[];
    for (final list in _sourceTasks.values) {
      for (final task in list) {
        if (task.isDownloading || task.isQueued) {
          active.add(task);
        }
      }
    }
    return active;
  }

  Future<void> _syncNotification({bool force = false}) async {
    if (!_isAndroid) return;

    final active = _activeDownloadingOrQueued();
    if (active.isEmpty) {
      if (_wasShowingOngoing) {
        _wasShowingOngoing = false;
        _lastActiveCount = 0;
        await _cancelOngoing();
      }
      if (_completedIdsThisBatch.isNotEmpty) {
        final count = _completedIdsThisBatch.length;
        final singleTitle = _lastCompletedTitle;
        _completedIdsThisBatch.clear();
        _lastCompletedTitle = null;
        await _showCompleted(count: count, singleTitle: singleTitle);
      }
      return;
    }

    final now = DateTime.now();
    final countChanged = active.length != _lastActiveCount;
    final transitionedToActive = !_wasShowingOngoing;
    if (!force &&
        !transitionedToActive &&
        !countChanged &&
        now.difference(_lastUpdate) < _updateThrottle) {
      return;
    }

    if (!await _ensureInitialized()) return;

    _lastUpdate = now;
    _lastActiveCount = active.length;
    _wasShowingOngoing = true;

    final downloading = active.where((t) => t.isDownloading).toList();
    final primary = downloading.isNotEmpty ? downloading.first : active.first;

    String title;
    String body;
    String? subText;
    bool indeterminate;
    int progressPct;

    if (active.length == 1) {
      final receivedStr = DownloadProgressInfo.formatBytes(primary.receivedBytes);
      final speedStr = DownloadProgressInfo.formatSpeed(primary.bytesPerSecond);
      final etaStr = DownloadProgressInfo.formatEta(
        primary.estimatedRemainingSeconds,
      );

      if (primary.isQueued) {
        title = primary.title;
        indeterminate = true;
        progressPct = 0;
        subText = 'في الانتظار';
        body = 'في قائمة الانتظار...';
      } else if (primary.hasKnownTotal) {
        indeterminate = false;
        progressPct = primary.percent;
        final totalStr = DownloadProgressInfo.formatBytes(primary.totalBytes);
        final remStr = DownloadProgressInfo.formatBytes(primary.remainingBytes);
        title = '$progressPct% • ${primary.title}';
        subText =
            speedStr.isNotEmpty ? '$progressPct% • $speedStr' : '$progressPct%';
        final parts = <String>[
          '$receivedStr / $totalStr',
          if (primary.remainingBytes > 0) 'متبقي $remStr',
          if (speedStr.isNotEmpty) speedStr,
          if (etaStr.isNotEmpty) etaStr,
        ];
        body = parts.join(' • ');
      } else {
        indeterminate = true;
        progressPct = 0;
        title = primary.title;
        subText = speedStr.isNotEmpty ? speedStr : receivedStr;
        final parts = <String>[
          'تم تحميل $receivedStr',
          if (speedStr.isNotEmpty) speedStr,
        ];
        body = parts.join(' • ');
      }
    } else {
      final totalSpeed = downloading.fold<double>(
        0.0,
        (sum, t) => sum + t.bytesPerSecond,
      );
      final speedStr = DownloadProgressInfo.formatSpeed(totalSpeed);

      if (primary.hasKnownTotal) {
        indeterminate = false;
        progressPct = primary.percent;
        final receivedStr = DownloadProgressInfo.formatBytes(
          primary.receivedBytes,
        );
        final totalStr = DownloadProgressInfo.formatBytes(primary.totalBytes);
        title = 'جارٍ تحميل ${active.length} ملفات ($progressPct%)';
        subText =
            speedStr.isNotEmpty ? '$progressPct% • $speedStr' : '$progressPct%';
        final parts = <String>[
          primary.title,
          '$receivedStr / $totalStr',
          if (speedStr.isNotEmpty) speedStr,
        ];
        body = parts.join(' • ');
      } else {
        indeterminate = true;
        progressPct = 0;
        title = 'جارٍ تحميل ${active.length} ملفات';
        subText = speedStr.isNotEmpty ? speedStr : null;
        final receivedTotal = downloading.fold<int>(
          0,
          (sum, t) => sum + t.receivedBytes,
        );
        final parts = <String>[
          if (receivedTotal > 0)
            'تم تحميل ${DownloadProgressInfo.formatBytes(receivedTotal)}',
          if (speedStr.isNotEmpty) speedStr,
        ];
        body = parts.isNotEmpty ? parts.join(' • ') : primary.title;
      }
    }

    try {
      final androidDetails = AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        playSound: false,
        enableVibration: false,
        onlyAlertOnce: true,
        ongoing: true,
        autoCancel: false,
        showProgress: true,
        maxProgress: 100,
        progress: progressPct,
        indeterminate: indeterminate,
        subText: subText,
        category: AndroidNotificationCategory.progress,
      );
      await _plugin.show(
        ongoingNotificationId,
        title,
        body,
        NotificationDetails(android: androidDetails),
        payload: openDownloadsPayload,
      );
    } catch (e) {
      debugPrint('⚠️ Download progress notification error: $e');
    }
  }

  Future<void> _showCompleted({
    required int count,
    String? singleTitle,
  }) async {
    if (!await _ensureInitialized()) return;
    try {
      final title = count == 1 ? 'اكتمل التحميل' : 'اكتمل تحميل $count ملفات';
      final body =
          count == 1
              ? (singleTitle != null && singleTitle.isNotEmpty
                  ? singleTitle
                  : 'تم حفظ الملف على الجهاز للاستماع بدون إنترنت')
              : 'تم حفظ الملفات على الجهاز للاستماع بدون إنترنت';

      const androidDetails = AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        playSound: false,
        enableVibration: false,
        ongoing: false,
        autoCancel: true,
      );
      await _plugin.show(
        completedNotificationId,
        title,
        body,
        const NotificationDetails(android: androidDetails),
        payload: openDownloadsPayload,
      );
    } catch (e) {
      debugPrint('⚠️ Download completed notification error: $e');
    }
  }

  Future<void> _cancelOngoing() async {
    if (!await _ensureInitialized()) return;
    try {
      await _plugin.cancel(ongoingNotificationId);
    } catch (e) {
      debugPrint('⚠️ Download cancel notification error: $e');
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _sourceTasks.clear();
    _completedIdsThisBatch.clear();
    _lastCompletedTitle = null;
    _wasShowingOngoing = false;
    _lastActiveCount = 0;
    _permissionRequestInFlight = false;
    _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  }
}
