import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativeAdhanBridge {
  static const MethodChannel _channel = MethodChannel('adhan_native_bridge');

  static final ValueNotifier<Map<String, dynamic>> playbackState =
      ValueNotifier<Map<String, dynamic>>(const <String, dynamic>{
        'isPlaying': false,
        'prayerName': '',
        'playbackType': 'adhan',
      });
  static bool _handlerInitialized = false;

  static void initPlaybackListener() {
    if (!_handlerInitialized) {
      _handlerInitialized = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onAdhanPlaybackStateChanged') {
          final args = call.arguments;
          if (args is Map) {
            playbackState.value = <String, dynamic>{
              'isPlaying': args['isPlaying'] == true,
              'prayerName': (args['prayerName'] as String?) ?? '',
              'playbackType': (args['playbackType'] as String?) ?? 'adhan',
            };
          }
        }
      });
    }
    refreshPlaybackState();
  }

  static Future<void> refreshPlaybackState() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getAdhanPlaybackState',
      );
      if (raw != null) {
        playbackState.value = <String, dynamic>{
          'isPlaying': raw['isPlaying'] == true,
          'prayerName': (raw['prayerName'] as String?) ?? '',
          'playbackType': (raw['playbackType'] as String?) ?? 'adhan',
        };
      }
    } catch (_) {}
  }

  static Future<bool> stopNativeAdhan() async {
    try {
      final stopped =
          (await _channel.invokeMethod<bool>('stopNativeAdhan')) ?? true;
      playbackState.value = const <String, dynamic>{
        'isPlaying': false,
        'prayerName': '',
        'playbackType': 'adhan',
      };
      return stopped;
    } catch (_) {
      return false;
    }
  }

  // ========== الأذان ==========
  static Future<void> scheduleAdhan({
    required DateTime time,
    required String prayerName,
    required int requestCode,
    required String soundName,
    String? localPath,
  }) async {
    await _channel.invokeMethod('scheduleNativeAdhan', {
      'triggerAt': time.millisecondsSinceEpoch,
      'prayerName': prayerName,
      'requestCode': requestCode,
      'soundName': soundName,
      'localPath': localPath,
    });
  }

  static Future<void> cancelAdhan(int requestCode) async {
    await _channel.invokeMethod('cancelNativeAdhan', {
      'requestCode': requestCode,
    });
  }

  // ========== التنبيه القبلي ==========
  static Future<void> scheduleReminder({
    required DateTime time,
    required String prayerName,
    required int requestCode,
    String soundName = 'hayalaaslah',
    String? localPath,
  }) async {
    await _channel.invokeMethod('scheduleNativeReminder', {
      'triggerAt': time.millisecondsSinceEpoch,
      'prayerName': prayerName,
      'requestCode': requestCode,
      'soundName': soundName,
      'localPath': localPath,
    });
  }

  static Future<void> cancelReminder(int requestCode) async {
    await _channel.invokeMethod('cancelNativeReminder', {
      'requestCode': requestCode,
    });
  }

  // ========== الإقامة ==========
  static Future<void> scheduleIqama({
    required DateTime time,
    required String prayerName,
    required int requestCode,
    required String soundName,
    String? localPath,
  }) async {
    await _channel.invokeMethod('scheduleNativeIqama', {
      'triggerAt': time.millisecondsSinceEpoch,
      'prayerName': prayerName,
      'requestCode': requestCode,
      'soundName': soundName,
      'localPath': localPath,
    });
  }

  static Future<void> cancelIqama(int requestCode) async {
    await _channel.invokeMethod('cancelNativeIqama', {
      'requestCode': requestCode,
    });
  }

  // ========== الصلاة على النبي ==========
  static Future<void> scheduleSalawatReminder({
    required DateTime startTime,
    required Duration interval,
    int requestCode = 7007,
    String message = 'اللهم صل وسلم على نبينا محمد ﷺ',
    String soundName = 'saly',
    String? localPath,
  }) async {
    await _channel.invokeMethod('scheduleSalawatReminder', {
      'triggerAt': startTime.millisecondsSinceEpoch,
      'intervalMillis': interval.inMilliseconds,
      'requestCode': requestCode,
      'message': message,
      'soundName': soundName,
      'localPath': localPath,
    });
  }

  static Future<void> cancelSalawatReminder({int requestCode = 7007}) async {
    await _channel.invokeMethod('cancelSalawatReminder', {
      'requestCode': requestCode,
    });
  }

  // ✅ حفظ جدول الصلوات
  static Future<bool> savePrayerSchedule({
    required List<Map<String, dynamic>> schedule,
  }) async {
    return (await _channel.invokeMethod<bool>('savePrayerSchedule', {
          'schedule': schedule,
        })) ??
        false;
  }

  // ✅ جديد: إلغاء جميع المنبهات
  static Future<void> cancelAllAlarms() async {
    await _channel.invokeMethod('cancelAllAlarms');
  }

  /// إعادة جدولة الجدول المحفوظ فقط، دون إنشاء مسار جدولة موازٍ من الشاشة.
  static Future<bool> rescheduleSavedPrayerSchedule() async {
    return (await _channel.invokeMethod<bool>(
          'rescheduleSavedPrayerSchedule',
        )) ??
        false;
  }

  static Future<Map<String, dynamic>> getAdhanDiagnosticInfo() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getAdhanDiagnosticInfo',
      );
      return raw ?? <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<bool> scheduleTestAdhan({
    int delaySeconds = 10,
    String prayerName = 'اختبار الأذان',
    String soundName = 'makkah',
    String? localPath,
  }) async {
    try {
      return (await _channel.invokeMethod<bool>('scheduleTestAdhan', {
            'delaySeconds': delaySeconds,
            'prayerName': prayerName,
            'soundName': soundName,
            'localPath': localPath,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openOemAutostartSettings() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'openOemAutostartSettings',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  // ✅ جديد: توليد requestCode موحد بين Flutter و Kotlin
  static int generateRequestCode(int dayIndex, int prayerIndex, int type) {
    return 10000 + (type * 1000) + (dayIndex * 5) + prayerIndex;
  }

  static const Map<String, int> prayerIndices = {
    'Fajr': 0,
    'Dhuhr': 1,
    'Asr': 2,
    'Maghrib': 3,
    'Isha': 4,
  };
}
