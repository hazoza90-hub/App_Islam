import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/prayer/core/prayer_time_core.dart';
import '../screens/prayer/more/data/adhan_audio_config.dart';
import '../screens/prayer/more/data/iqama_catalog.dart';
import '../screens/prayer/more/data/muezzin_catalog.dart';
import '../screens/prayer/more/services/adahn_audio_services.dart';
import '../screens/prayer/more/services/muazzin_store.dart';
import '../screens/prayer/prayer_times_screen/widgets/prayer_models.dart';
import 'native_adhan_bridge.dart';

class _ResolvedPrayerAudio {
  final String muezzinSound;
  final String? muezzinLocalPath;
  final String? reminderLocalPath;
  final String? iqamaLocalPath;

  const _ResolvedPrayerAudio({
    required this.muezzinSound,
    required this.muezzinLocalPath,
    required this.reminderLocalPath,
    required this.iqamaLocalPath,
  });

  static const empty = _ResolvedPrayerAudio(
    muezzinSound: 'makkah',
    muezzinLocalPath: null,
    reminderLocalPath: null,
    iqamaLocalPath: null,
  );
}

/// Shared 14-day adhan schedule builder/refresher.
///
/// Kept free of Flutter widgets/BuildContext so the controller and the home
/// screen can trigger a rebuild without depending on the prayer screen.
class PrayerScheduleService {
  static const _scheduleSavedAtKey = 'prayer_schedule_saved_at';
  static const _cacheKey = 'prayer_times_cache_v2';
  static const _staleAfter = Duration(days: 3);
  static const _minValidAudioBytes = 1024;
  static const _builtInReminderSounds = {'hayalaaslah', 'prayfajr'};
  static const _builtInIqamaSounds = {'iqama1'};
  static const _prayerKeys = ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha'];
  static const _sunriseConfig = PrayerCustomization(
    adhanEnabled: false,
    reminderEnabled: false,
    reminderOffset: 0,
    reminderSound: 'hayalaaslah',
    iqamaEnabled: false,
    iqamaDelay: 0,
    iqamaSound: 'iqama1',
  );

  static Future<bool>? _rebuildFuture;
  static bool _pendingForcedRebuild = false;

  /// Rebuilds and saves the 14-day schedule only when it is actually needed.
  static Future<bool> ensureFreshSchedule() {
    return rebuildAndSaveSchedule(force: false);
  }

  /// Single source of truth for rebuilding and saving the 14-day native schedule.
  static Future<bool> rebuildAndSaveSchedule({bool force = false}) {
    final pending = _rebuildFuture;
    if (pending != null) {
      if (force) {
        _pendingForcedRebuild = true;
      }
      return pending;
    }
    final future = _runRebuildLoop(initialForce: force);
    _rebuildFuture = future;
    future.whenComplete(() {
      if (identical(_rebuildFuture, future)) {
        _rebuildFuture = null;
      }
    });
    return future;
  }

  static Future<bool> _runRebuildLoop({required bool initialForce}) async {
    var result = await _rebuildAndSaveInternal(force: initialForce);
    while (_pendingForcedRebuild) {
      _pendingForcedRebuild = false;
      result = await _rebuildAndSaveInternal(force: true);
    }
    return result;
  }

  static Future<bool> _rebuildAndSaveInternal({required bool force}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('adhan_enabled') ?? false)) return false;

    if (!force) {
      final needsUpdate = prefs.getBool('prayer_schedule_needs_update') ?? false;
      final fullSaved = prefs.getBool('full_schedule_saved') ?? false;
      final savedAt = prefs.getInt(_scheduleSavedAtKey);
      final stale =
          savedAt == null ||
          DateTime.now().millisecondsSinceEpoch - savedAt >=
              _staleAfter.inMilliseconds;
      if (!needsUpdate && fullSaved && !stale) return true;
    }

    try {
      final schedule = await build14DaySchedule();
      if (schedule.isEmpty) {
        await prefs.setBool('full_schedule_saved', false);
        debugPrint('⚠️ Schedule calculation failed, will retry later');
        return false;
      }
      final scheduled = await NativeAdhanBridge.savePrayerSchedule(
        schedule: schedule,
      );
      if (!scheduled) {
        await prefs.setBool('full_schedule_saved', false);
        await prefs.setBool('prayer_schedule_needs_update', true);
        debugPrint('⚠️ Native scheduler did not schedule alarms (permission or empty future)');
        return false;
      }
      await prefs.setBool('full_schedule_saved', true);
      await prefs.remove('prayer_schedule_needs_update');
      await prefs.setInt(
        _scheduleSavedAtKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      debugPrint('✅ Full ${schedule.length}-day schedule saved!');
      return true;
    } catch (e) {
      await prefs.setBool('full_schedule_saved', false);
      await prefs.setBool('prayer_schedule_needs_update', true);
      debugPrint('❌ Prayer schedule refresh error: $e');
      return false;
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
    final madhabKey =
        prefs.getString(PrayerMethodCatalog.madhabPrefKey) ?? 'shafi';
    final madhab = PrayerMethodCatalog.parseMadhab(madhabKey);
    final school = PrayerMethodCatalog.apiSchool(madhabKey);
    final timeZoneId = _readTimeZoneId(prefs);

    final defaultMuezzin = await MuezzinStore.getDefault();
    final effective = <String, MuezzinInfo>{};
    for (final key in _prayerKeys) {
      effective[key] = await MuezzinStore.getEffectiveForPrayer(key);
    }
    final customizations = await _loadCustomizations(prefs);

    // Pre-resolve audio paths ONCE per prayer (5 times total), not inside 14-day loops.
    final resolvedAudio = <String, _ResolvedPrayerAudio>{};
    final resolvedMuezzinPaths = <String, String?>{};
    for (final key in _prayerKeys) {
      final config = customizations[key]!;
      final muezzin = effective[key] ?? defaultMuezzin;
      String? muezzinLocalPath;
      if (config.adhanEnabled && !muezzin.isBuiltIn) {
        if (!resolvedMuezzinPaths.containsKey(muezzin.id)) {
          resolvedMuezzinPaths[muezzin.id] = await AdhanAudioService.instance
              .downloadAndSave(muezzin.id, muezzin.url);
        }
        muezzinLocalPath = resolvedMuezzinPaths[muezzin.id];
      }
      resolvedAudio[key] = _ResolvedPrayerAudio(
        muezzinSound:
            muezzin.localSoundName.isNotEmpty
                ? muezzin.localSoundName
                : 'makkah',
        muezzinLocalPath: muezzinLocalPath,
        reminderLocalPath: await _getReminderLocalPath(
          prefs,
          key,
          config.reminderSound,
          config.reminderEnabled,
        ),
        iqamaLocalPath: await _getIqamaLocalPath(
          prefs,
          key,
          config.iqamaSound,
          config.iqamaEnabled,
        ),
      );
    }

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
            'school': '$school',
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
            schedule.add(
              _buildDayEntry(
                dateKey: dateFormat.format(date),
                date: date,
                timings: timings,
                customizations: customizations,
                resolvedAudio: resolvedAudio,
                timeZoneId: timeZoneId,
              ),
            );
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
          madhab: madhab,
        );
        schedule.add(
          _buildDayEntry(
            dateKey: dateKey,
            date: date,
            timings: timings,
            customizations: customizations,
            resolvedAudio: resolvedAudio,
            timeZoneId: timeZoneId,
          ),
        );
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

  static Map<String, dynamic> _buildDayEntry({
    required String dateKey,
    required DateTime date,
    required Map<String, String> timings,
    required Map<String, PrayerCustomization> customizations,
    required Map<String, _ResolvedPrayerAudio> resolvedAudio,
    required String timeZoneId,
  }) {
    return {
      'date': dateKey,
      'fajr': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Fajr']!,
        config: customizations['Fajr']!,
        audio: resolvedAudio['Fajr']!,
        timeZoneId: timeZoneId,
      ),
      'sunrise': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Sunrise']!,
        config: _sunriseConfig,
        audio: _ResolvedPrayerAudio.empty,
        timeZoneId: timeZoneId,
      ),
      'dhuhr': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Dhuhr']!,
        config: customizations['Dhuhr']!,
        audio: resolvedAudio['Dhuhr']!,
        timeZoneId: timeZoneId,
      ),
      'asr': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Asr']!,
        config: customizations['Asr']!,
        audio: resolvedAudio['Asr']!,
        timeZoneId: timeZoneId,
      ),
      'maghrib': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Maghrib']!,
        config: customizations['Maghrib']!,
        audio: resolvedAudio['Maghrib']!,
        timeZoneId: timeZoneId,
      ),
      'isha': _buildPrayerCustomization(
        date: date,
        timeStr: timings['Isha']!,
        config: customizations['Isha']!,
        audio: resolvedAudio['Isha']!,
        timeZoneId: timeZoneId,
      ),
    };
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
    for (final key in _prayerKeys) {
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

  static Map<String, dynamic> _buildPrayerCustomization({
    required DateTime date,
    required String timeStr,
    required PrayerCustomization config,
    required _ResolvedPrayerAudio audio,
    required String timeZoneId,
  }) {
    return {
      'time': _parseToMillis(date, timeStr, timeZoneId),
      'adhanEnabled': config.adhanEnabled,
      'muezzinSound': audio.muezzinSound,
      'muezzinLocalPath': audio.muezzinLocalPath,
      'reminderEnabled': config.reminderEnabled,
      'reminderOffset': config.reminderOffset,
      'reminderSound': config.reminderSound,
      'reminderLocalPath': audio.reminderLocalPath,
      'iqamaEnabled': config.iqamaEnabled,
      'iqamaDelay': config.iqamaDelay,
      'iqamaSound': config.iqamaSound,
      'iqamaLocalPath': audio.iqamaLocalPath,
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
    return '$reminderAudioBaseUrl/$soundName.mp3';
  }

  static String _iqamaSoundUrl(String soundId) {
    final sound = iqamaCatalog.firstWhere(
      (s) => s.id == soundId,
      orElse: () => iqamaCatalog.first,
    );
    return sound.url;
  }

  static Future<String?> _downloadAudioFileAtomic({
    required String subDir,
    required String fileName,
    required String url,
    required String logLabel,
  }) async {
    File? tempFile;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final soundsDir = Directory('${dir.path}/$subDir');
      if (!await soundsDir.exists()) {
        await soundsDir.create(recursive: true);
      }
      final filePath = '${soundsDir.path}/$fileName';
      final file = File(filePath);
      if (await file.exists()) {
        if (await file.length() > _minValidAudioBytes) {
          return file.path;
        }
        try {
          await file.delete();
        } catch (_) {}
      }
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 &&
          response.bodyBytes.length > _minValidAudioBytes) {
        tempFile = File('$filePath.tmp');
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        await tempFile.writeAsBytes(response.bodyBytes, flush: true);
        if (await file.exists()) {
          await file.delete();
        }
        await tempFile.rename(filePath);
        return filePath;
      }
    } catch (e) {
      debugPrint('$logLabel download error: $e');
      try {
        if (tempFile != null && await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<String?> _downloadReminderSoundIfNeeded(
    String soundName,
  ) async {
    return _downloadAudioFileAtomic(
      subDir: 'prayer_reminder_sounds',
      fileName: '$soundName.mp3',
      url: _reminderSoundUrl(soundName),
      logLabel: 'Reminder sound',
    );
  }

  static Future<String?> _downloadIqamaSoundIfNeeded(String soundId) async {
    return _downloadAudioFileAtomic(
      subDir: 'iqama_sounds',
      fileName: '$soundId.mp3',
      url: _iqamaSoundUrl(soundId),
      logLabel: 'Iqama',
    );
  }

  static Future<String?> _getReminderLocalPath(
    SharedPreferences prefs,
    String prayerKey,
    String soundName,
    bool enabled,
  ) async {
    if (!enabled) return null;
    final savedPathKey = 'prayer_${prayerKey}_reminder_local_path';
    if (_builtInReminderSounds.contains(soundName)) {
      await prefs.remove(savedPathKey);
      return null;
    }
    final expectedFileName = '$soundName.mp3';
    final savedPath = prefs.getString(savedPathKey);
    if (savedPath != null) {
      final savedFile = File(savedPath);
      if (p.basename(savedPath) == expectedFileName &&
          savedFile.existsSync() &&
          savedFile.lengthSync() > _minValidAudioBytes) {
        return savedPath;
      }
      if (savedFile.existsSync() &&
          savedFile.lengthSync() <= _minValidAudioBytes) {
        try {
          savedFile.deleteSync();
        } catch (_) {}
      }
      await prefs.remove(savedPathKey);
    }
    final downloadedPath = await _downloadReminderSoundIfNeeded(soundName);
    if (downloadedPath != null) {
      await prefs.setString(savedPathKey, downloadedPath);
      return downloadedPath;
    }
    return null;
  }

  static Future<String?> _getIqamaLocalPath(
    SharedPreferences prefs,
    String prayerKey,
    String soundId,
    bool enabled,
  ) async {
    if (!enabled) return null;
    final savedPathKey = 'prayer_${prayerKey}_iqama_local_path';
    if (_builtInIqamaSounds.contains(soundId)) {
      await prefs.remove(savedPathKey);
      return null;
    }
    final expectedFileName = '$soundId.mp3';
    final savedPath = prefs.getString(savedPathKey);
    if (savedPath != null) {
      final savedFile = File(savedPath);
      if (p.basename(savedPath) == expectedFileName &&
          savedFile.existsSync() &&
          savedFile.lengthSync() > _minValidAudioBytes) {
        return savedPath;
      }
      if (savedFile.existsSync() &&
          savedFile.lengthSync() <= _minValidAudioBytes) {
        try {
          savedFile.deleteSync();
        } catch (_) {}
      }
      await prefs.remove(savedPathKey);
    }
    final downloadedPath = await _downloadIqamaSoundIfNeeded(soundId);
    if (downloadedPath != null) {
      await prefs.setString(savedPathKey, downloadedPath);
      return downloadedPath;
    }
    return null;
  }
}
