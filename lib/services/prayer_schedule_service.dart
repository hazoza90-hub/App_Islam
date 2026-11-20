import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/prayer/core/prayer_time_core.dart';
import '../screens/prayer/more/data/iqama_catalog.dart';
import '../screens/prayer/more/data/muezzin_catalog.dart';
import '../screens/prayer/more/services/adahn_audio_services.dart';
import '../screens/prayer/more/services/muazzin_store.dart';
import '../screens/prayer/prayer_times_screen/widgets/prayer_models.dart';
import 'native_adhan_bridge.dart';

/// Shared 14-day adhan schedule builder/refresher.
///
/// Kept free of Flutter widgets/BuildContext so the controller and the home
/// screen can trigger a rebuild without depending on the prayer screen.
class PrayerScheduleService {
  static const _scheduleSavedAtKey = 'prayer_schedule_saved_at';
  static const _cacheKey = 'prayer_times_cache_v2';
  static const _staleAfter = Duration(days: 3);

  /// Rebuilds and saves the 14-day schedule only when it is actually needed.
  ///
  /// The native side flags `prayer_schedule_needs_update`; we additionally
  /// keep a Dart-side marker so a schedule older than 3 days is refreshed even
  /// without a native signal.
  static Future<void> ensureFreshSchedule() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('adhan_enabled') ?? false)) return;

    final needsUpdate = prefs.getBool('prayer_schedule_needs_update') ?? false;
    final fullSaved = prefs.getBool('full_schedule_saved') ?? false;
    final savedAt = prefs.getInt(_scheduleSavedAtKey);
    final stale =
        savedAt == null ||
        DateTime.now().millisecondsSinceEpoch - savedAt >=
            _staleAfter.inMilliseconds;
    if (!needsUpdate && fullSaved && !stale) return;

    try {
      final schedule = await build14DaySchedule();
      if (schedule.isEmpty) {
        await prefs.setBool('full_schedule_saved', false);
        debugPrint('⚠️ Schedule calculation failed, will retry later');
        return;
      }
      await NativeAdhanBridge.savePrayerSchedule(schedule: schedule);
      await prefs.setBool('full_schedule_saved', true);
      await prefs.remove('prayer_schedule_needs_update');
      await prefs.setInt(
        _scheduleSavedAtKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      debugPrint('✅ Full ${schedule.length}-day schedule saved!');
    } catch (e) {
      await prefs.setBool('full_schedule_saved', false);
      debugPrint('❌ Prayer schedule refresh error: $e');
    }
  }

  /// Builds the next 14 days from the aladhan calendar API with an offline
  /// fallback, reading all inputs directly from SharedPreferences.
  static Future<List<Map<String, dynamic>>> build14DaySchedule() async {
    final prefs = await SharedPreferences.getInstance();
    final lat = prefs.getDouble('last_lat');
    final long = prefs.getDouble('last_long');
    if (lat == null || long == null) {
      debugPrint('❌ No location available');
      return [];
    }
    final method =
        prefs.getString('calc_method_manual') ??
        prefs.getString('calc_method') ??
        'umm_al_qura';
    final timeZoneId = _readTimeZoneId(prefs);

    final defaultMuezzin = await MuezzinStore.getDefault();
    final effective = <String, MuezzinInfo>{};
    for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      effective[key] = await MuezzinStore.getEffectiveForPrayer(key);
    }
    final customizations = await _loadCustomizations(prefs);

    final methodId = PrayerMethodCatalog.apiId(method);
    final List<Map<String, dynamic>> schedule = [];
    final dateFormat = DateFormat('yyyy-MM-dd');
    final now = PrayerClock.nowAt(timeZoneId);
    const maxDays = 14;
    for (int monthOffset = 0; monthOffset < 2; monthOffset++) {
      final targetDate = DateTime(now.year, now.month + monthOffset, 1);
      try {
        final url = Uri.https(
          'api.aladhan.com',
          '/v1/calendar/${targetDate.year}/${targetDate.month}',
          {
            'latitude': '$lat',
            'longitude': '$long',
            'method': '$methodId',
            'school': '0',
            if (timeZoneId.trim().isNotEmpty) 'timezonestring': timeZoneId.trim(),
          },
        );
        final response = await http
            .get(url)
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final days = data['data'] as List;
          for (final dayData in days) {
            final timings = Map<String, String>.from(dayData['timings']);
            final dateStr = dayData['date']['gregorian']['date'] as String;
            final parts = dateStr.split('-');
            final date = DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
            if (date.isBefore(DateTime(now.year, now.month, now.day))) continue;
            final lastAllowedDate = DateTime(
              now.year,
              now.month,
              now.day + maxDays - 1,
            );
            if (date.isAfter(lastAllowedDate)) continue;
            schedule.add({
              'date': dateFormat.format(date),
              'fajr': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Fajr']!,
                prayerKey: 'Fajr',
                config: customizations['Fajr']!,
                muezzin: _effectiveForKey(
                  'Fajr',
                  defaultMuezzin,
                  effective,
                ),
                timeZoneId: timeZoneId,
              ),
              'sunrise': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Sunrise']!,
                prayerKey: 'Sunrise',
                config: customizations['Sunrise']!,
                muezzin: _effectiveForKey(
                  'Sunrise',
                  defaultMuezzin,
                  effective,
                ),
                timeZoneId: timeZoneId,
              ),
              'dhuhr': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Dhuhr']!,
                prayerKey: 'Dhuhr',
                config: customizations['Dhuhr']!,
                muezzin: _effectiveForKey(
                  'Dhuhr',
                  defaultMuezzin,
                  effective,
                ),
                timeZoneId: timeZoneId,
              ),
              'asr': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Asr']!,
                prayerKey: 'Asr',
                config: customizations['Asr']!,
                muezzin: _effectiveForKey('Asr', defaultMuezzin, effective),
                timeZoneId: timeZoneId,
              ),
              'maghrib': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Maghrib']!,
                prayerKey: 'Maghrib',
                config: customizations['Maghrib']!,
                muezzin: _effectiveForKey(
                  'Maghrib',
                  defaultMuezzin,
                  effective,
                ),
                timeZoneId: timeZoneId,
              ),
              'isha': await _buildPrayerCustomization(
                date: date,
                timeStr: timings['Isha']!,
                prayerKey: 'Isha',
                config: customizations['Isha']!,
                muezzin: _effectiveForKey('Isha', defaultMuezzin, effective),
                timeZoneId: timeZoneId,
              ),
            });
          }
        }
      } catch (e) {
        debugPrint('❌ Error fetching month ${targetDate.month}: $e');
      }
      if (schedule.length >= maxDays) break;
    }

    // Keep alarms available without a paid service and during API outages.
    // API results remain preferred; only missing dates are calculated locally.
    final scheduledDates = schedule.map((day) => day['date'] as String).toSet();
    for (var dayOffset = 0; dayOffset < maxDays; dayOffset++) {
      final date = DateTime(now.year, now.month, now.day + dayOffset);
      final dateKey = dateFormat.format(date);
      if (scheduledDates.contains(dateKey)) continue;
      try {
        final timings = PrayerMethodCatalog.calculateDay(
          latitude: lat,
          longitude: long,
          day: date,
          method: method,
          timeZoneId: timeZoneId,
        );
        schedule.add({
          'date': dateKey,
          'fajr': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Fajr']!,
            prayerKey: 'Fajr',
            config: customizations['Fajr']!,
            muezzin: _effectiveForKey('Fajr', defaultMuezzin, effective),
            timeZoneId: timeZoneId,
          ),
          'sunrise': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Sunrise']!,
            prayerKey: 'Sunrise',
            config: customizations['Sunrise']!,
            muezzin: _effectiveForKey(
              'Sunrise',
              defaultMuezzin,
              effective,
            ),
            timeZoneId: timeZoneId,
          ),
          'dhuhr': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Dhuhr']!,
            prayerKey: 'Dhuhr',
            config: customizations['Dhuhr']!,
            muezzin: _effectiveForKey('Dhuhr', defaultMuezzin, effective),
            timeZoneId: timeZoneId,
          ),
          'asr': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Asr']!,
            prayerKey: 'Asr',
            config: customizations['Asr']!,
            muezzin: _effectiveForKey('Asr', defaultMuezzin, effective),
            timeZoneId: timeZoneId,
          ),
          'maghrib': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Maghrib']!,
            prayerKey: 'Maghrib',
            config: customizations['Maghrib']!,
            muezzin: _effectiveForKey('Maghrib', defaultMuezzin, effective),
            timeZoneId: timeZoneId,
          ),
          'isha': await _buildPrayerCustomization(
            date: date,
            timeStr: timings['Isha']!,
            prayerKey: 'Isha',
            config: customizations['Isha']!,
            muezzin: _effectiveForKey('Isha', defaultMuezzin, effective),
            timeZoneId: timeZoneId,
          ),
        });
      } catch (e) {
        debugPrint('❌ Local schedule calculation failed for $dateKey: $e');
      }
    }
    schedule.sort(
      (a, b) => (a['date'] as String).compareTo(b['date'] as String),
    );
    final trimmed = schedule.take(maxDays).toList();
    debugPrint('📅 Calculated ${trimmed.length} days');
    return trimmed;
  }

  static String _readTimeZoneId(SharedPreferences prefs) {
    final raw = prefs.getString(_cacheKey);
    if (raw == null) return '';
    try {
      final data = json.decode(raw);
      if (data is Map) return data['timeZoneId']?.toString() ?? '';
    } catch (_) {
      return '';
    }
    return '';
  }

  static Future<Map<String, PrayerCustomization>> _loadCustomizations(
    SharedPreferences prefs,
  ) async {
    final customizations = <String, PrayerCustomization>{};
    for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      customizations[key] = PrayerCustomization(
        adhanEnabled: prefs.getBool('prayer_${key}_adhan_enabled') ?? true,
        reminderEnabled:
            prefs.getBool('prayer_${key}_reminder_enabled') ?? false,
        reminderOffset: prefs.getInt('prayer_${key}_reminder_offset') ?? 10,
        reminderSound:
            prefs.getString('prayer_${key}_reminder_sound') ?? 'hayalaaslah',
        iqamaEnabled: prefs.getBool('prayer_${key}_iqama_enabled') ?? false,
        iqamaDelay: prefs.getInt('prayer_${key}_iqama_delay') ?? 10,
        iqamaSound: prefs.getString('prayer_${key}_iqama_sound') ?? 'iqama1',
      );
    }
    return customizations;
  }

  static MuezzinInfo _effectiveForKey(
    String key,
    MuezzinInfo defaultMuezzin,
    Map<String, MuezzinInfo> effective,
  ) {
    if (key == 'Sunrise') {
      return defaultMuezzin;
    }
    return effective[key] ?? defaultMuezzin;
  }

  static Future<Map<String, dynamic>> _buildPrayerCustomization({
    required DateTime date,
    required String timeStr,
    required String prayerKey,
    required PrayerCustomization config,
    required MuezzinInfo muezzin,
    required String timeZoneId,
  }) async {
    final muezzinLocalPath =
        muezzin.isBuiltIn
            ? null
            : await AdhanAudioService.instance.getLocalPath(muezzin.id);
    return {
      'time': _parseToMillis(date, timeStr, timeZoneId),
      'muezzinSound':
          muezzin.localSoundName.isNotEmpty ? muezzin.localSoundName : 'makkah',
      'muezzinLocalPath': muezzinLocalPath,
      'reminderEnabled': config.reminderEnabled,
      'reminderOffset': config.reminderOffset,
      'reminderSound': config.reminderSound,
      'reminderLocalPath': await _getReminderLocalPath(
        prayerKey,
        config.reminderSound,
      ),
      'iqamaEnabled': config.iqamaEnabled,
      'iqamaDelay': config.iqamaDelay,
      'iqamaSound': config.iqamaSound,
      'iqamaLocalPath': await _getIqamaLocalPath(prayerKey, config.iqamaSound),
    };
  }

  static int _parseToMillis(DateTime date, String timeStr, String timeZoneId) {
    return PrayerClock.wallTime(
      date: date,
      time: timeStr,
      timeZoneId: timeZoneId,
    ).millisecondsSinceEpoch;
  }

  static String _reminderSoundUrl(String soundName) {
    return 'https://raw.githubusercontent.com/hozifa460/islamic-audios/main/tazkeer_salat/$soundName.mp3';
  }

  static String _iqamaSoundUrl(String soundId) {
    final sound = iqamaCatalog.firstWhere(
      (s) => s.id == soundId,
      orElse: () => iqamaCatalog.first,
    );
    return sound.url;
  }

  static Future<String?> _downloadReminderSoundIfNeeded(
    String soundName,
  ) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final soundsDir = Directory('${dir.path}/prayer_reminder_sounds');
      if (!await soundsDir.exists()) {
        await soundsDir.create(recursive: true);
      }
      final filePath = '${soundsDir.path}/$soundName.mp3';
      final file = File(filePath);
      if (await file.exists()) return file.path;
      final url = _reminderSoundUrl(soundName);
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        await file.writeAsBytes(response.bodyBytes);
        return file.path;
      }
    } catch (e) {
      debugPrint('Reminder sound download error: $e');
    }
    return null;
  }

  static Future<String?> _downloadIqamaSoundIfNeeded(String soundId) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final soundsDir = Directory('${dir.path}/iqama_sounds');
      if (!await soundsDir.exists()) {
        await soundsDir.create(recursive: true);
      }
      final filePath = '${soundsDir.path}/$soundId.mp3';
      final file = File(filePath);
      if (await file.exists()) return file.path;
      final url = _iqamaSoundUrl(soundId);
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        await file.writeAsBytes(response.bodyBytes);
        return file.path;
      }
    } catch (e) {
      debugPrint('Iqama download error: $e');
    }
    return null;
  }

  static Future<String?> _getReminderLocalPath(
    String prayerKey,
    String soundName,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final savedPathKey = 'prayer_${prayerKey}_reminder_local_path';
    final savedPath = prefs.getString(savedPathKey);
    if (savedPath != null && File(savedPath).existsSync()) return savedPath;
    final downloadedPath = await _downloadReminderSoundIfNeeded(soundName);
    if (downloadedPath != null) {
      await prefs.setString(savedPathKey, downloadedPath);
      return downloadedPath;
    }
    return null;
  }

  static Future<String?> _getIqamaLocalPath(
    String prayerKey,
    String soundId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final savedPathKey = 'prayer_${prayerKey}_iqama_local_path';
    final savedPath = prefs.getString(savedPathKey);
    if (savedPath != null && File(savedPath).existsSync()) return savedPath;
    final downloadedPath = await _downloadIqamaSoundIfNeeded(soundId);
    if (downloadedPath != null) {
      await prefs.setString(savedPathKey, downloadedPath);
      return downloadedPath;
    }
    return null;
  }
}
