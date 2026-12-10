import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

import '../../../languages/app_localizations.dart';
import '../../../services/native_adhan_bridge.dart';
import '../../../services/prayer_schedule_service.dart';
import 'widgets/radio_widget.dart';
import '../features/prayer_os/presentation/screens/prayer_os_screen.dart';
import '../more/controllers/prayer_times_controller.dart';
import '../more/data/adhan_audio_config.dart';
import '../more/data/iqama_catalog.dart';
import '../more/data/muezzin_catalog.dart';
import '../more/services/adahn_audio_services.dart';
import '../more/services/muazzin_store.dart';
import '../core/prayer_time_core.dart';

import '../adhan_player_screen/adhan_player_screen.dart';
import '../muzzin_settings/muzzin_settings.dart';

import 'widgets/prayer_models.dart';
import 'widgets/prayer_app_bar.dart';
import 'widgets/next_prayer_card.dart';
import 'widgets/prayer_schedule_header.dart';
import 'widgets/prayer_row_card.dart';
import 'widgets/prayer_settings_card.dart';
import 'widgets/prayer_diagnostic_dialog.dart';
import 'widgets/muezzin_picker_sheet.dart';
import 'widgets/prayer_customize_sheet.dart';
import 'widgets/adhan_setup_sheet.dart';

enum _AdhanSetupAction {
  fixLocation,
  fixNotification,
  fixExactAlarm,
  fixBattery,
  openAutostart,
  activateNow,
  later,
}

class PrayerTimesScreen extends StatefulWidget {
  final Color primaryColor;
  final Map<String, String>? prayerTimes;
  final String? cityName;
  final Future<void> Function()? onRefreshLocation;
  final Future<Map<String, String>?> Function(String methodKey)?
  onApplyCalculationMethod;
  final Future<void> Function(int offset)? onReminderOffsetChanged;

  const PrayerTimesScreen({
    super.key,
    required this.primaryColor,
    this.prayerTimes,
    this.cityName,
    this.onRefreshLocation,
    this.onApplyCalculationMethod,
    this.onReminderOffsetChanged,
  });

  @override
  State<PrayerTimesScreen> createState() => _PrayerTimesScreenState();
}

class _PrayerTimesScreenState extends State<PrayerTimesScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final Color _gold = const Color(0xFFE6B325);
  Map<String, String> _livePrayerTimes = {};
  Future<Map<String, String>?> Function(String methodKey)?
  onApplyCalculationMethod;
  final Map<String, PrayerCustomization> _prayerCustomizations = {};

  bool _autoReminderEnabled = false;
  bool _autoIqamaEnabled = false;
  bool _loading = true;
  bool _adhanEnabled = false;
  bool _pendingEnableAdhanAfterSettings = false;
  bool _pendingDiagnosticRefreshAfterSettings = false;
  bool _reopenSetupSheetOnReturn = false;
  bool _isSetupSheetOpen = false;
  bool _autoPromptedRevokedThisSession = false;
  AdhanSetupStatus? _setupStatus;
  final AudioPlayer _previewPlayer = AudioPlayer();

  MuezzinInfo? _defaultMuezzin;
  final Map<String, MuezzinInfo> _effective = {};

  late List<PrayerRow> _rows;
  int _currentIndex = -1;
  int _nextIndex = -1;
  Map<String, String> _tomorrowPrayerTimes = {};
  String _timeZoneId = '';
  String _prayerDate = '';
  bool _hasResolvedLocation = false;
  PrayerTimesController? _boundController;
  String _lastControllerSignature = '';
  bool _syncInProgress = false;

  final ValueNotifier<String> _remainingNotifier = ValueNotifier<String>(
    '--:--',
  );
  Timer? _tick;

  // Lifecycle

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    onApplyCalculationMethod = widget.onApplyCalculationMethod;
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundController?.removeListener(_onControllerChanged);
    _tick?.cancel();
    _remainingNotifier.dispose();
    _previewPlayer.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<PrayerTimesController>();
    if (!identical(_boundController, controller)) {
      _boundController?.removeListener(_onControllerChanged);
      _boundController = controller;
      _boundController!.addListener(_onControllerChanged);
    }
    // إعادة بناء الصفوف عند تغيير لغة التطبيق
    if (!_loading && _rows.isNotEmpty) {
      setState(() {
        _buildPrayerRows();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _handleAppResumed();
      _refreshPrayerData();
    }
  }

  Future<void> _handleAppResumed() async {
    var status = await _refreshAdhanSetupStatus();
    if (!mounted) return;

    if (_pendingEnableAdhanAfterSettings) {
      _pendingEnableAdhanAfterSettings = false;
      final shouldReopen = _reopenSetupSheetOnReturn;
      _reopenSetupSheetOnReturn = false;

      if (!status.hasLocation) {
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        final perm = await Geolocator.checkPermission();
        if (serviceEnabled &&
            (perm == LocationPermission.always ||
                perm == LocationPermission.whileInUse)) {
          if (!mounted) return;
          await context
              .read<PrayerTimesController>()
              .refreshLocationAndPrayerTimes(forceLocation: true);
          if (!mounted) return;
          _syncFromController();
          status = await _refreshAdhanSetupStatus();
        }
      }

      if (!mounted) return;
      await _continueSetupFlow(status, reopenIfIncomplete: shouldReopen);
      return;
    }

    if (_pendingDiagnosticRefreshAfterSettings) {
      _pendingDiagnosticRefreshAfterSettings = false;
      if (_adhanEnabled &&
          status.hasLocation &&
          status.hasNotification &&
          status.hasExactAlarm) {
        await _rescheduleConfiguredPrayers();
        await _refreshAdhanSetupStatus();
      }
      return;
    }

    await _maybeAutoOpenSetupSheet(status);
  }

  void _onControllerChanged() {
    if (!mounted || _loading || _syncInProgress || _boundController == null) {
      return;
    }
    final controller = _boundController!;
    final signature =
        '${controller.prayerDate}|${controller.timeZoneId}|'
        '${controller.calculationMethod}|${controller.madhab}|'
        '${controller.prayerTimes.entries.join(';')}|'
        '${controller.tomorrowPrayerTimes.entries.join(';')}';
    if (signature == _lastControllerSignature) return;
    _lastControllerSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncFromController();
    });
  }

  Future<void> _refreshPrayerData() async {
    if (_syncInProgress || !mounted) return;
    _syncInProgress = true;
    try {
      await context
          .read<PrayerTimesController>()
          .refreshLocationAndPrayerTimes();
      if (mounted) _syncFromController();
    } finally {
      _syncInProgress = false;
    }
  }

  void _syncFromController() {
    final controller = context.read<PrayerTimesController>();
    _hasResolvedLocation =
        controller.hasLocation && controller.prayerTimes.isNotEmpty;
    if (controller.prayerTimes.isEmpty) {
      _livePrayerTimes = {};
      _tomorrowPrayerTimes = {};
      _timeZoneId = controller.timeZoneId;
      _prayerDate = controller.prayerDate;
      _buildPrayerRows();
      if (mounted) setState(() {});
      return;
    }
    _livePrayerTimes =
        controller.hasLocation
            ? Map<String, String>.from(controller.prayerTimes)
            : {};
    _tomorrowPrayerTimes = Map<String, String>.from(
      controller.tomorrowPrayerTimes,
    );
    _timeZoneId = controller.timeZoneId;
    _prayerDate = controller.prayerDate;
    _buildPrayerRows();
    if (mounted) setState(() {});
  }

  // Business logic

  String _iqamaSoundUrl(String soundId) {
    final sound = iqamaCatalog.firstWhere(
      (s) => s.id == soundId,
      orElse: () => iqamaCatalog.first,
    );
    return sound.url;
  }

  Future<void> _previewIqamaSound(String soundId) async {
    try {
      await _previewPlayer.stop();
      if (soundId == 'iqama1') {
        await _previewPlayer.setAsset('assets/audio/iqama1.mp3');
      } else {
        try {
          await _previewPlayer.setUrl(_iqamaSoundUrl(soundId));
        } catch (_) {
          await _previewPlayer.setAsset('assets/audio/iqama1.mp3');
        }
      }
      await _previewPlayer.play();
    } catch (e) {
      debugPrint('Preview iqama error: $e');
    }
  }

  String _reminderSoundUrl(String soundName) {
    return '$reminderAudioBaseUrl/$soundName.mp3';
  }

  Future<void> _previewReminderSound(String soundName) async {
    try {
      await _previewPlayer.stop();
      if (soundName == 'hayalaaslah' || soundName == 'prayfajr') {
        await _previewPlayer.setAsset('assets/audio/$soundName.mp3');
      } else {
        try {
          await _previewPlayer.setUrl(_reminderSoundUrl(soundName));
        } catch (_) {
          await _previewPlayer.setAsset('assets/audio/hayalaaslah.mp3');
        }
      }
      await _previewPlayer.play();
    } catch (e) {
      debugPrint('Preview sound error for $soundName: $e');
    }
  }

  Future<void> _saveCustomizationQuick(
    String key,
    PrayerCustomization config,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('prayer_${key}_adhan_enabled', config.adhanEnabled);
    await prefs.setBool(
      'prayer_${key}_reminder_enabled',
      config.reminderEnabled,
    );
    await prefs.setInt('prayer_${key}_reminder_offset', config.reminderOffset);
    await prefs.setString('prayer_${key}_reminder_sound', config.reminderSound);
    await prefs.setBool('prayer_${key}_iqama_enabled', config.iqamaEnabled);
    await prefs.setInt('prayer_${key}_iqama_delay', config.iqamaDelay);
    await prefs.setString('prayer_${key}_iqama_sound', config.iqamaSound);
    _prayerCustomizations[key] = config;
    debugPrint('✅ Quick save: $key');
  }

  bool _isPrayerUsingDefaultMuezzin(String prayerKey) {
    final effective = _effectiveForKey(prayerKey);
    final defaultM = _defaultMuezzin ?? muezzinCatalog.first.items.first;
    return effective.id == defaultM.id;
  }

  /// تهيئة الشاشة ومزامنة المواقيت والجدولة
  Future<void> _bootstrap() async {
    final prayerController = context.read<PrayerTimesController>();
    await prayerController.initialize();
    if (!mounted) return;

    await _loadDefaultAndEffective();
    if (!mounted) return;
    await _loadPrayerCustomizations();
    if (!mounted) return;

    _syncFromController();
    await _loadAdhanEnabled();
    if (!mounted) return;
    final setupStatus = await _refreshAdhanSetupStatus();
    if (!mounted) return;

    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final currentDate = PrayerClock.dateKey(DateTime.now(), _timeZoneId);
      if (_prayerDate.isNotEmpty && currentDate != _prayerDate) {
        _refreshPrayerData();
        return;
      }
      final prevCurrent = _currentIndex;
      final prevNext = _nextIndex;
      final prevTomorrow =
          _nextIndex >= 0 && _nextIndex < _rows.length
              ? _rows[_nextIndex].isTomorrow
              : false;

      _computeCurrentNext();
      _remainingNotifier.value = _fmtRemain(_remainingToNext());

      final nextTomorrow =
          _nextIndex >= 0 && _nextIndex < _rows.length
              ? _rows[_nextIndex].isTomorrow
              : false;
      if (_currentIndex != prevCurrent ||
          _nextIndex != prevNext ||
          nextTomorrow != prevTomorrow) {
        setState(() {});
      }
    });

    setState(() => _loading = false);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _maybeAutoOpenSetupSheet(setupStatus);
      }
    });

    if (_adhanEnabled) {
      final prefs = await SharedPreferences.getInstance();
      final hadNeedsUpdate =
          prefs.getBool('prayer_schedule_needs_update') ?? false;
      final saved = await PrayerScheduleService.ensureFreshSchedule();
      if (hadNeedsUpdate && saved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr.prayerTimesUpdatedAuto,
              style: GoogleFonts.cairo(),
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  Future<void> _fixReminderSoundPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    const validSounds = ['hayalaaslah', 'prayfajr'];
    for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      final saved = prefs.getString('prayer_${key}_reminder_sound');
      if (saved == null || !validSounds.contains(saved)) {
        await prefs.setString('prayer_${key}_reminder_sound', 'hayalaaslah');
        await prefs.remove('prayer_${key}_reminder_local_path');
      }
    }
  }

  PrayerCustomization _customizationFor(String key) {
    return _prayerCustomizations[key] ?? PrayerCustomization.defaults();
  }

  Future<void> _loadAdhanEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    _adhanEnabled = prefs.getBool('adhan_enabled') ?? false;
  }

  Future<void> _loadDefaultAndEffective() async {
    _defaultMuezzin = await MuezzinStore.getDefault();
    _effective.clear();
    for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      _effective[key] = await MuezzinStore.getEffectiveForPrayer(key);
    }
  }

  Future<bool> _ensureSelectedMuezzinsDownloaded() async {
    bool allReady = true;
    final seenIds = <String>{};
    for (final row in _rows) {
      if (row.noAdhan == true) continue;
      final m = _effectiveForKey(row.key);
      if (m.isBuiltIn) continue;
      if (!seenIds.add(m.id)) continue;
      final local = await AdhanAudioService.instance.getLocalPath(m.id);
      if (local == null || local.isEmpty) {
        debugPrint('⬇️ Downloading muezzin: ${m.name}...');
        try {
          final downloaded = await AdhanAudioService.instance.downloadAndSave(
            m.id,
            m.url,
          );
          if (downloaded != null && downloaded.isNotEmpty) {
            debugPrint('✅ Downloaded: ${m.name}');
          } else {
            debugPrint('❌ Failed to download: ${m.name}, will use fallback');
            allReady = false;
          }
        } catch (e) {
          debugPrint('❌ Download error for ${m.name}: $e');
          allReady = false;
        }
      }
    }
    if (!allReady && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr.muezzinSoundsNotDownloaded,
            style: GoogleFonts.cairo(),
          ),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 4),
        ),
      );
    }
    return allReady;
  }

  Future<AdhanSetupStatus> _refreshAdhanSetupStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final hasLocation =
        prefs.getDouble('last_lat') != null &&
        prefs.getDouble('last_long') != null;
    final hasNotification = await Permission.notification.isGranted;
    final hasExactAlarmPerm = await Permission.scheduleExactAlarm.isGranted;
    final ignoresBattery =
        await Permission.ignoreBatteryOptimizations.isGranted;
    final diagInfo = await NativeAdhanBridge.getAdhanDiagnosticInfo();
    final canScheduleExact =
        (diagInfo['canScheduleExactAlarms'] as bool?) ?? hasExactAlarmPerm;
    final manufacturer = (diagInfo['manufacturer'] as String?) ?? '';
    final oemConfirmed = prefs.getBool('oem_autostart_confirmed') ?? false;
    final status = AdhanSetupStatus(
      adhanEnabled: _adhanEnabled,
      hasLocation: hasLocation,
      hasNotification: hasNotification,
      hasExactAlarm: hasExactAlarmPerm && canScheduleExact,
      ignoresBattery: ignoresBattery,
      needsOemAutostart: AdhanSetupStatus.manufacturerNeedsAutostart(
        manufacturer,
      ),
      oemAutostartConfirmed: oemConfirmed,
      autoReminderEnabled: _autoReminderEnabled,
      autoIqamaEnabled: _autoIqamaEnabled,
    );
    if (mounted) {
      setState(() => _setupStatus = status);
    }
    return status;
  }

  Future<void> _maybeAutoOpenSetupSheet(AdhanSetupStatus status) async {
    if (_isSetupSheetOpen || !mounted) return;
    if (status.hasLocation &&
        status.hasNotification &&
        status.hasExactAlarm &&
        status.ignoresBattery) {
      _autoPromptedRevokedThisSession = false;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _isSetupSheetOpen) return;

    final alreadyShownFirstTime =
        prefs.getBool('adhan_setup_auto_shown_v1') ?? false;
    if (!alreadyShownFirstTime && !status.isFullyReady) {
      await prefs.setBool('adhan_setup_auto_shown_v1', true);
      if (!mounted) return;
      await _openAdhanSetupSheet(initialStatus: status);
      return;
    }

    if (status.adhanEnabled &&
        (!status.hasLocation ||
            !status.hasNotification ||
            !status.hasExactAlarm ||
            !status.ignoresBattery) &&
        !_autoPromptedRevokedThisSession) {
      _autoPromptedRevokedThisSession = true;
      await _openAdhanSetupSheet(initialStatus: status);
    }
  }

  Future<void> _continueSetupFlow(
    AdhanSetupStatus status, {
    required bool reopenIfIncomplete,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (status.hasLocation &&
        status.hasNotification &&
        status.hasExactAlarm) {
      if (status.missingStepsCount == 0) {
        _reopenSetupSheetOnReturn = false;
        _autoPromptedRevokedThisSession = false;
        final successMsg = context.tr.adhanEnabledSuccessfully;
        await _ensureSelectedMuezzinsDownloaded();
        if (!mounted) return;
        await _activateAdhanAndSchedule(prefs, successMessage: successMsg);
        await _refreshAdhanSetupStatus();
        return;
      }
      await _ensureSelectedMuezzinsDownloaded();
      if (!mounted) return;
      await _activateAdhanAndSchedule(prefs, showFeedback: false);
      final updated = await _refreshAdhanSetupStatus();
      if (!mounted) return;
      if (reopenIfIncomplete) {
        _reopenSetupSheetOnReturn = false;
        await _openAdhanSetupSheet(initialStatus: updated);
      }
      return;
    }
    if (reopenIfIncomplete && mounted) {
      _reopenSetupSheetOnReturn = false;
      await _openAdhanSetupSheet(initialStatus: status);
    }
  }

  Future<void> _openAdhanSetupSheet({AdhanSetupStatus? initialStatus}) async {
    if (_isSetupSheetOpen || !mounted) return;
    _isSetupSheetOpen = true;
    final status = initialStatus ?? await _refreshAdhanSetupStatus();
    if (!mounted) {
      _isSetupSheetOpen = false;
      return;
    }

    _AdhanSetupAction? action;
    try {
      action = await showModalBottomSheet<_AdhanSetupAction>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder:
            (sheetContext) => AdhanSetupSheet(
              status: status,
              gold: _gold,
              onFixLocation:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.fixLocation,
                  ),
              onFixNotification:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.fixNotification,
                  ),
              onFixExactAlarm:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.fixExactAlarm,
                  ),
              onFixBattery:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.fixBattery,
                  ),
              onOpenAutostart:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.openAutostart,
                  ),
              onToggleReminder: (value) async {
                await _toggleAutoReminder(value);
                await _refreshAdhanSetupStatus();
              },
              onToggleIqama: (value) async {
                await _toggleAutoIqama(value);
                await _refreshAdhanSetupStatus();
              },
              onActivateNow:
                  () => Navigator.pop(
                    sheetContext,
                    _AdhanSetupAction.activateNow,
                  ),
              onLater:
                  () => Navigator.pop(sheetContext, _AdhanSetupAction.later),
            ),
      );
    } finally {
      _isSetupSheetOpen = false;
    }

    if (!mounted) return;
    switch (action) {
      case null:
      case _AdhanSetupAction.later:
        _reopenSetupSheetOnReturn = false;
        _pendingEnableAdhanAfterSettings = false;
        _autoPromptedRevokedThisSession = true;
        return;

      case _AdhanSetupAction.activateNow:
        final prefs = await SharedPreferences.getInstance();
        if (!mounted) return;
        final successMsg = context.tr.adhanEnabledSuccessfully;
        await _ensureSelectedMuezzinsDownloaded();
        if (!mounted) return;
        await _activateAdhanAndSchedule(prefs, successMessage: successMsg);
        await _refreshAdhanSetupStatus();
        return;

      case _AdhanSetupAction.fixLocation:
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          _pendingEnableAdhanAfterSettings = true;
          _reopenSetupSheetOnReturn = true;
          await Geolocator.openLocationSettings();
          return;
        }
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.deniedForever) {
          _pendingEnableAdhanAfterSettings = true;
          _reopenSetupSheetOnReturn = true;
          await Geolocator.openAppSettings();
          return;
        }
        if (perm == LocationPermission.always ||
            perm == LocationPermission.whileInUse) {
          if (!mounted) return;
          await context
              .read<PrayerTimesController>()
              .refreshLocationAndPrayerTimes(forceLocation: true);
          if (!mounted) return;
          _syncFromController();
        }
        final updatedLoc = await _refreshAdhanSetupStatus();
        if (!mounted) return;
        await _continueSetupFlow(updatedLoc, reopenIfIncomplete: true);
        return;

      case _AdhanSetupAction.fixNotification:
        if (await Permission.notification.isPermanentlyDenied) {
          _pendingEnableAdhanAfterSettings = true;
          _reopenSetupSheetOnReturn = true;
          await openAppSettings();
          return;
        }
        await Permission.notification.request();
        if (await Permission.notification.isPermanentlyDenied) {
          _pendingEnableAdhanAfterSettings = true;
          _reopenSetupSheetOnReturn = true;
          await openAppSettings();
          return;
        }
        final updated = await _refreshAdhanSetupStatus();
        if (!mounted) return;
        await _continueSetupFlow(updated, reopenIfIncomplete: true);
        return;

      case _AdhanSetupAction.fixExactAlarm:
        _pendingEnableAdhanAfterSettings = true;
        _reopenSetupSheetOnReturn = true;
        await Permission.scheduleExactAlarm.request();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (!mounted || !_pendingEnableAdhanAfterSettings) return;
        if (await Permission.scheduleExactAlarm.isGranted) {
          _pendingEnableAdhanAfterSettings = false;
          _reopenSetupSheetOnReturn = false;
          final updated = await _refreshAdhanSetupStatus();
          if (!mounted) return;
          await _continueSetupFlow(updated, reopenIfIncomplete: true);
        }
        return;

      case _AdhanSetupAction.fixBattery:
        _pendingEnableAdhanAfterSettings = true;
        _reopenSetupSheetOnReturn = true;
        await Permission.ignoreBatteryOptimizations.request();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (mounted && _pendingEnableAdhanAfterSettings) {
          _pendingEnableAdhanAfterSettings = false;
          _reopenSetupSheetOnReturn = false;
          final updated = await _refreshAdhanSetupStatus();
          if (!mounted) return;
          await _continueSetupFlow(updated, reopenIfIncomplete: true);
        }
        return;

      case _AdhanSetupAction.openAutostart:
        _pendingEnableAdhanAfterSettings = true;
        _reopenSetupSheetOnReturn = true;
        final opened = await NativeAdhanBridge.openOemAutostartSettings();
        if (opened) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('oem_autostart_confirmed', true);
        } else {
          _pendingEnableAdhanAfterSettings = false;
          _reopenSetupSheetOnReturn = false;
        }
        return;
    }
  }

  Future<void> _loadPrayerCustomizations() async {
    await _fixReminderSoundPrefs();
    final prefs = await SharedPreferences.getInstance();
    for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      _prayerCustomizations[key] = PrayerCustomization(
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
      debugPrint(
        '📌 Loaded $key: adhan=${_prayerCustomizations[key]!.adhanEnabled}',
      );
    }
    _autoReminderEnabled = prefs.getBool('auto_reminder_enabled') ?? false;
    _autoIqamaEnabled = prefs.getBool('auto_iqama_enabled') ?? false;
  }

  Future<void> _toggleAutoReminder(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _autoReminderEnabled = value);
    await prefs.setBool('auto_reminder_enabled', value);
    if (value) {
      for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
        final current = _customizationFor(key);
        if (!current.reminderEnabled) {
          final updated = current.copyWith(
            reminderEnabled: true,
            reminderOffset: 10,
            reminderSound: 'hayalaaslah',
          );
          await _saveCustomizationQuick(key, updated);
        }
      }
      if (_adhanEnabled) {
        await _rescheduleConfiguredPrayers();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr.preReminderEnabled,
              style: GoogleFonts.cairo(),
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } else {
      for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
        final current = _customizationFor(key);
        final updated = current.copyWith(reminderEnabled: false);
        await _saveCustomizationQuick(key, updated);
      }
      if (_adhanEnabled) {
        await _rescheduleConfiguredPrayers();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr.preReminderDisabledAll,
              style: GoogleFonts.cairo(),
            ),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleAutoIqama(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _autoIqamaEnabled = value);
    await prefs.setBool('auto_iqama_enabled', value);
    if (value) {
      for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
        final current = _customizationFor(key);
        if (!current.iqamaEnabled) {
          final updated = current.copyWith(
            iqamaEnabled: true,
            iqamaDelay: 10,
            iqamaSound: iqamaCatalog.first.id,
          );
          await _saveCustomizationQuick(key, updated);
        }
      }
      if (_adhanEnabled) {
        await _rescheduleConfiguredPrayers();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr.iqamaEnabled, style: GoogleFonts.cairo()),
            backgroundColor: Colors.green,
          ),
        );
      }
    } else {
      for (final key in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
        final current = _customizationFor(key);
        final updated = current.copyWith(iqamaEnabled: false);
        await _saveCustomizationQuick(key, updated);
      }
      if (_adhanEnabled) {
        await _rescheduleConfiguredPrayers();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr.iqamaDisabledAll,
              style: GoogleFonts.cairo(),
            ),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
    if (mounted) setState(() {});
  }

  void _buildPrayerRows() {
    final times =
        _hasResolvedLocation ? _livePrayerTimes : const <String, String>{};
    final now = PrayerClock.nowAt(_timeZoneId);
    _rows = [
      PrayerRow(
        key: 'Fajr',
        name: context.tr.prayerFajr,
        time: times['Fajr'] ?? '—',
        icon: Icons.wb_twilight,
      ),
      PrayerRow(
        key: 'Sunrise',
        name: context.tr.prayerSunrise,
        time: times['Sunrise'] ?? '—',
        icon: Icons.wb_sunny_outlined,
        noAdhan: true,
      ),
      PrayerRow(
        key: 'Dhuhr',
        name: context.tr.prayerDhuhr,
        time: times['Dhuhr'] ?? '—',
        icon: Icons.sunny,
      ),
      PrayerRow(
        key: 'Asr',
        name: context.tr.prayerAsr,
        time: times['Asr'] ?? '—',
        icon: Icons.filter_drama,
      ),
      PrayerRow(
        key: 'Maghrib',
        name: context.tr.prayerMaghrib,
        time: times['Maghrib'] ?? '—',
        icon: Icons.nights_stay,
      ),
      PrayerRow(
        key: 'Isha',
        name: context.tr.prayerIsha,
        time: times['Isha'] ?? '—',
        icon: Icons.star_rounded,
      ),
    ];
    for (final r in _rows) {
      r.dateTime = r.time == '—' ? now : _parseTimeToday(r.time, now);
    }
    if (_hasResolvedLocation) {
      _computeCurrentNext();
    } else {
      _currentIndex = -1;
      _nextIndex = -1;
    }
    _remainingNotifier.value = _fmtRemain(_remainingToNext());
  }

  DateTime _parseTimeToday(String timeStr, DateTime now) {
    return PrayerClock.wallTime(
      date: now,
      time: timeStr,
      timeZoneId: _timeZoneId,
    );
  }

  void _computeCurrentNext() {
    final now = PrayerClock.nowAt(_timeZoneId);
    _currentIndex = -1;
    _nextIndex = -1;
    for (final r in _rows) {
      r.isPast = now.isAfter(r.dateTime);
      r.isCurrent = false;
      r.isNext = false;
      r.isTomorrow = false;
    }
    for (int i = 0; i < _rows.length; i++) {
      final t = _rows[i].dateTime;
      if (now.isBefore(t) || now.isAtSameMomentAs(t)) {
        _nextIndex = i;
        _rows[i].isNext = true;
        if (i > 0) {
          _currentIndex = i - 1;
          _rows[i - 1].isCurrent = true;
        }
        return;
      }
    }
    if (_rows.isNotEmpty) {
      _currentIndex = _rows.length - 1;
      _rows[_currentIndex].isCurrent = true;
      _nextIndex = 0;
      _rows[0].isNext = true;
      _rows[0].isTomorrow = true;
    }
  }

  Duration _remainingToNext() {
    if (_nextIndex < 0) return Duration.zero;
    final now = PrayerClock.nowAt(_timeZoneId);
    final nextRow = _rows[_nextIndex];
    var target = nextRow.dateTime;
    if (nextRow.isTomorrow == true || now.isAfter(target)) {
      final tomorrow = DateTime(
        now.year,
        now.month,
        now.day + 1,
      );
      final tomorrowTime = _tomorrowPrayerTimes[nextRow.key] ?? nextRow.time;
      target = PrayerClock.wallTime(
        date: tomorrow,
        time: tomorrowTime,
        timeZoneId: _timeZoneId,
      );
    }
    final d = target.difference(now);
    return d.isNegative ? Duration.zero : d;
  }

  String _fmtRemain(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  MuezzinInfo _effectiveForKey(String key) {
    if (key == 'Sunrise') {
      return _defaultMuezzin ?? muezzinCatalog.first.items.first;
    }
    return _effective[key] ??
        _defaultMuezzin ??
        muezzinCatalog.first.items.first;
  }

  Future<void> _runAdhanDiagnostic() async {
    final hasNotification = await Permission.notification.isGranted;
    final hasExactAlarm = await Permission.scheduleExactAlarm.isGranted;
    final ignoresBattery =
        await Permission.ignoreBatteryOptimizations.isGranted;
    final diagInfo = await NativeAdhanBridge.getAdhanDiagnosticInfo();
    final canScheduleExact =
        (diagInfo['canScheduleExactAlarms'] as bool?) ?? hasExactAlarm;
    final scheduledAlarmsCount =
        (diagInfo['scheduledAlarmsCount'] as num?)?.toInt() ?? 0;
    final nextScheduledAdhanMillis =
        (diagInfo['nextScheduledAdhanMillis'] as num?)?.toInt() ?? 0;
    final lastNativeEvent = (diagInfo['lastNativeEvent'] as String?) ?? '';
    if (!mounted) return;
    showDialog(
      context: context,
      builder:
          (ctx) => PrayerDiagnosticDialog(
            hasNotification: hasNotification,
            hasExactAlarm: hasExactAlarm && canScheduleExact,
            ignoresBattery: ignoresBattery,
            scheduledAlarmsCount: scheduledAlarmsCount,
            nextScheduledAdhanMillis: nextScheduledAdhanMillis,
            lastNativeEvent: lastNativeEvent,
            gold: _gold,
            onFixNotification: () {
              _pendingDiagnosticRefreshAfterSettings = true;
              Navigator.pop(ctx);
              openAppSettings();
            },
            onFixExactAlarm: () {
              _pendingDiagnosticRefreshAfterSettings = true;
              Navigator.pop(ctx);
              Permission.scheduleExactAlarm.request();
            },
            onFixBattery: () {
              _pendingDiagnosticRefreshAfterSettings = true;
              Navigator.pop(ctx);
              Permission.ignoreBatteryOptimizations.request();
            },
            onOpenAutostart: () async {
              _pendingDiagnosticRefreshAfterSettings = true;
              if (ctx.mounted) Navigator.pop(ctx);
              final opened = await NativeAdhanBridge.openOemAutostartSettings();
              if (opened) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('oem_autostart_confirmed', true);
                await _refreshAdhanSetupStatus();
              } else {
                _pendingDiagnosticRefreshAfterSettings = false;
              }
            },
            onTestAdhan: () async {
              final testPrayerName = ctx.tr.testAdhanPrayerName;
              Navigator.pop(ctx);
              final muezzin =
                  _defaultMuezzin ?? await MuezzinStore.getDefault();
              final localPath =
                  muezzin.isBuiltIn
                      ? null
                      : await AdhanAudioService.instance.getLocalPath(
                        muezzin.id,
                      );
              final soundName =
                  muezzin.localSoundName.isNotEmpty
                      ? muezzin.localSoundName
                      : 'makkah';
              final scheduled = await NativeAdhanBridge.scheduleTestAdhan(
                delaySeconds: 10,
                prayerName: testPrayerName,
                soundName: soundName,
                localPath: localPath,
              );
              if (!mounted) return;
              if (scheduled) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      context.tr.testAdhanScheduledSuccess,
                      style: GoogleFonts.cairo(fontSize: 13),
                    ),
                    backgroundColor: Colors.green.shade700,
                    duration: const Duration(seconds: 6),
                  ),
                );
              } else {
                _showErrorSnackBar(context.tr.testAdhanExactAlarmRequired);
              }
            },
          ),
    );
  }

  void _showAdhanSettings() async {
    final prefs = await SharedPreferences.getInstance();
    String currentMethod =
        prefs.getString('calc_method_manual') ??
        PrayerMethodCatalog.automaticKey;
    String currentMadhab =
        prefs.getString(PrayerMethodCatalog.madhabPrefKey) ?? 'shafi';
    if (!mounted) return;

    final prayerTimesController = context.read<PrayerTimesController>();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext bottomSheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final bg = isDark ? const Color(0xFF151B26) : Colors.white;
            final textColor = isDark ? Colors.white : const Color(0xFF1A1A1A);
            final subColor = isDark ? Colors.white54 : Colors.black54;
            final cardBg =
                isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.grey.shade50;
            final borderCol =
                isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.08);

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.85,
              ),
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: _gold.withValues(alpha: 0.2)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.1),
                    blurRadius: 20,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _gold.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(Icons.settings, color: _gold, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.tr.autoPrayerSettings,
                                  style: GoogleFonts.cairo(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: textColor,
                                  ),
                                ),
                                Text(
                                  context.tr.controlAdhanReminderIqama,
                                  style: GoogleFonts.cairo(
                                    fontSize: 12,
                                    color: subColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        physics: const BouncingScrollPhysics(),
                        child: Column(
                          children: [
                            PrayerSettingsCard(
                              isDark: isDark,
                              cardBg: cardBg,
                              borderCol: borderCol,
                              icon: Icons.mosque_rounded,
                              iconColor: _gold,
                              title: context.tr.autoAdhan,
                              subtitle: context.tr.playAdhanEveryPrayer,
                              textColor: textColor,
                              subColor: subColor,
                              trailing: Transform.scale(
                                scale: 0.85,
                                child: Switch(
                                  value: _adhanEnabled,
                                  activeThumbColor: _gold,
                                  onChanged: (bool value) {
                                    Navigator.pop(context);
                                    _toggleAdhan(value);
                                  },
                                ),
                              ),
                              statusText:
                                  _adhanEnabled
                                      ? context.tr.statusEnabled
                                      : context.tr.statusDisabled,
                              statusColor:
                                  _adhanEnabled ? Colors.green : Colors.grey,
                            ),
                            const SizedBox(height: 10),
                            PrayerSettingsCard(
                              isDark: isDark,
                              cardBg: cardBg,
                              borderCol: borderCol,
                              icon: Icons.notifications_active_rounded,
                              iconColor: Colors.blue,
                              title: context.tr.autoPreReminder,
                              subtitle: context.tr.alert10MinBefore,
                              textColor: textColor,
                              subColor: subColor,
                              trailing: Transform.scale(
                                scale: 0.85,
                                child: Switch(
                                  value: _autoReminderEnabled,
                                  activeThumbColor: Colors.blue,
                                  onChanged: (bool value) async {
                                    await _toggleAutoReminder(value);
                                    if (bottomSheetContext.mounted) {
                                      setModalState(() {});
                                    }
                                  },
                                ),
                              ),
                              statusText:
                                  _autoReminderEnabled
                                      ? context.tr.statusEnabled
                                      : context.tr.statusDisabled,
                              statusColor:
                                  _autoReminderEnabled
                                      ? Colors.blue
                                      : Colors.grey,
                            ),
                            const SizedBox(height: 10),
                            PrayerSettingsCard(
                              isDark: isDark,
                              cardBg: cardBg,
                              borderCol: borderCol,
                              icon: Icons.timer_rounded,
                              iconColor: Colors.purple,
                              title: context.tr.autoIqama,
                              subtitle: context.tr.playIqama10MinAfter,
                              textColor: textColor,
                              subColor: subColor,
                              trailing: Transform.scale(
                                scale: 0.85,
                                child: Switch(
                                  value: _autoIqamaEnabled,
                                  activeThumbColor: Colors.purple,
                                  onChanged: (bool value) async {
                                    await _toggleAutoIqama(value);
                                    if (bottomSheetContext.mounted) {
                                      setModalState(() {});
                                    }
                                  },
                                ),
                              ),
                              statusText:
                                  _autoIqamaEnabled
                                      ? context.tr.statusEnabled
                                      : context.tr.statusDisabled,
                              statusColor:
                                  _autoIqamaEnabled
                                      ? Colors.purple
                                      : Colors.grey,
                            ),
                            const SizedBox(height: 16),
                            Divider(color: borderCol, height: 1),
                            const SizedBox(height: 16),

                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: borderCol),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: _gold.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.calculate_rounded,
                                          color: _gold,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        context.tr.calculationMethod,
                                        style: GoogleFonts.cairo(
                                          color: textColor,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<String>(
                                    key: ValueKey<String>(currentMethod),
                                    isExpanded: true,
                                    dropdownColor: bg,
                                    initialValue: currentMethod,
                                    style: GoogleFonts.cairo(
                                      color: textColor,
                                      fontSize: 13,
                                    ),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor:
                                          isDark
                                              ? Colors.white.withValues(
                                                alpha: 0.04,
                                              )
                                              : Colors.white,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 10,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: _gold.withValues(alpha: 0.15),
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: _gold.withValues(alpha: 0.15),
                                        ),
                                      ),
                                    ),
                                    items: [
                                      DropdownMenuItem<String>(
                                        value: PrayerMethodCatalog.automaticKey,
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.my_location_rounded,
                                              color: _gold,
                                              size: 18,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                PrayerMethodCatalog.displayName(
                                                  PrayerMethodCatalog
                                                      .automaticKey,
                                                ),
                                                style: GoogleFonts.cairo(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      // الجزيرة العربية والخليج
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_gulf__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.mosque_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'الجزيرة العربية والخليج',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'umm_al_qura',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'أم القرى - السعودية واليمن',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'dubai',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'هيئة الشؤون الإسلامية - الإمارات',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'kuwait',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الأوقاف - الكويت',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'qatar',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'قطر',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'gulf',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'منطقة الخليج - عُمان والبحرين',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // شمال أفريقيا
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_africa__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.wb_sunny_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'شمال أفريقيا',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'egyptian',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'الهيئة المصرية - مصر والسودان وليبيا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'morocco',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الأوقاف - المغرب',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'algeria',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الشؤون الدينية - الجزائر',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'tunisia',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الشؤون الدينية - تونس',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // المشرق العربي
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_levant__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.star_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'المشرق العربي',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'jordan',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الأوقاف - الأردن وفلسطين',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'mwl',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'رابطة العالم الإسلامي - سوريا ولبنان والعراق',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // تركيا وإيران
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_turkey_iran__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.location_on_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'تركيا وإيران',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'turkey',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'الديانة التركية - Diyanet',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'tehran',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'معهد الجيوفيزياء - طهران',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // جنوب آسيا
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_south_asia__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.public_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'جنوب آسيا',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'karachi',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'جامعة كراتشي - باكستان والهند وأفغانستان',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // جنوب شرق آسيا
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_sea__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.travel_explore_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'جنوب شرق آسيا',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'jakim',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'JAKIM - ماليزيا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'kemenag',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'وزارة الشؤون الدينية - إندونيسيا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'singapore',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'MUIS - سنغافورة وبروناي',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // أوروبا
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_europe__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.euro_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'أوروبا',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'france',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'الاتحاد الإسلامي الفرنسي - فرنسا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'portugal',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'المجتمع الإسلامي - البرتغال',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'russia',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'الإدارة الدينية - روسيا وشرق أوروبا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // أمريكا وأوقيانوسيا
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_americas__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.language_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'أمريكا وأوقيانوسيا',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'isna',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'ISNA - أمريكا الشمالية وكندا',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),

                                      // عالمي
                                      DropdownMenuItem(
                                        enabled: false,
                                        value: '__header_global__',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                color: _gold.withValues(
                                                  alpha: 0.3,
                                                ),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.hub_rounded,
                                                color: _gold,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'عالمي',
                                                style: GoogleFonts.cairo(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: _gold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'moonsighting',
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          child: Text(
                                            'لجنة رؤية الهلال - دقة عالية',
                                            style: GoogleFonts.cairo(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                    onChanged: (String? newValue) async {
                                      if (newValue != null) {
                                        final messenger = ScaffoldMessenger.of(
                                          context,
                                        );
                                        final updatedMessage =
                                            context.tr.prayerTimesUpdated;
                                        final failedMessage =
                                            'تعذر تحديث المواقيت. تحقق من الموقع والاتصال ثم حاول مرة أخرى.';
                                        setModalState(
                                          () => currentMethod = newValue,
                                        );
                                        final newTimes =
                                            await prayerTimesController
                                                .applyCalculationMethod(
                                                  newValue,
                                                );
                                        if (!mounted || !context.mounted) {
                                          return;
                                        }

                                        if (newTimes != null) {
                                          final resolvedMethod =
                                              prayerTimesController
                                                  .calculationMethod;
                                          setState(() {
                                            _livePrayerTimes =
                                                Map<String, String>.from(
                                                  newTimes,
                                                );
                                            _buildPrayerRows();
                                          });
                                          setModalState(() {
                                            currentMethod =
                                                newValue ==
                                                        PrayerMethodCatalog
                                                            .automaticKey
                                                    ? PrayerMethodCatalog
                                                        .automaticKey
                                                    : resolvedMethod;
                                          });
                                          messenger.showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                updatedMessage,
                                                style: GoogleFonts.cairo(),
                                              ),
                                              backgroundColor: Colors.green,
                                            ),
                                          );
                                        } else if (context.mounted) {
                                          messenger.showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                failedMessage,
                                                style: GoogleFonts.cairo(),
                                              ),
                                              backgroundColor: Colors.orange,
                                            ),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Icons.info_outline_rounded,
                                        color: _gold,
                                        size: 17,
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          PrayerMethodCatalog.explanation(
                                            currentMethod,
                                          ),
                                          style: GoogleFonts.cairo(
                                            color: subColor,
                                            fontSize: 11.5,
                                            height: 1.45,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),

                            // المذهب الفقهي لصلاة العصر
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: borderCol),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: _gold.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Icon(
                                          Icons.balance_rounded,
                                          color: _gold,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        context.tr.madhabAsrTitle,
                                        style: GoogleFonts.cairo(
                                          color: textColor,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<String>(
                                    key: ValueKey<String>(currentMadhab),
                                    isExpanded: true,
                                    dropdownColor: bg,
                                    initialValue: currentMadhab,
                                    style: GoogleFonts.cairo(
                                      color: textColor,
                                      fontSize: 13,
                                    ),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor:
                                          isDark
                                              ? Colors.white.withValues(
                                                alpha: 0.04,
                                              )
                                              : Colors.white,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 10,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: _gold.withValues(alpha: 0.15),
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: _gold.withValues(alpha: 0.15),
                                        ),
                                      ),
                                    ),
                                    items: [
                                      DropdownMenuItem(
                                        value: 'shafi',
                                        child: Text(
                                          context.tr.madhabMajority,
                                          style: GoogleFonts.cairo(fontSize: 13),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'hanafi',
                                        child: Text(
                                          context.tr.madhabHanafi,
                                          style: GoogleFonts.cairo(fontSize: 13),
                                        ),
                                      ),
                                    ],
                                    onChanged: (String? newMadhab) async {
                                      if (newMadhab == null ||
                                          newMadhab == currentMadhab) {
                                        return;
                                      }
                                      final messenger = ScaffoldMessenger.of(
                                        context,
                                      );
                                      final updatedMessage =
                                          context.tr.prayerTimesUpdated;
                                      setModalState(
                                        () => currentMadhab = newMadhab,
                                      );
                                      final newTimes =
                                          await prayerTimesController
                                              .applyMadhab(newMadhab);
                                      if (!mounted || !context.mounted) return;
                                      if (newTimes != null) {
                                        setState(() {
                                          _livePrayerTimes =
                                              Map<String, String>.from(
                                                newTimes,
                                              );
                                          _buildPrayerRows();
                                        });
                                        messenger.showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              updatedMessage,
                                              style: GoogleFonts.cairo(),
                                            ),
                                            backgroundColor: Colors.green,
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            GestureDetector(
                              onTap: () {
                                Navigator.pop(bottomSheetContext);
                                _runAdhanDiagnostic();
                              },
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.blueAccent.withValues(
                                    alpha: isDark ? 0.08 : 0.05,
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: Colors.blueAccent.withValues(
                                      alpha: 0.2,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.blueAccent.withValues(
                                          alpha: 0.12,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.health_and_safety_rounded,
                                        color: Colors.blueAccent,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            context.tr.checkPhoneReadiness,
                                            style: GoogleFonts.cairo(
                                              color: Colors.blueAccent,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                          Text(
                                            context
                                                .tr
                                                .discoverWhyAdhanNotWorking,
                                            style: GoogleFonts.cairo(
                                              color: subColor,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      size: 16,
                                      color: Colors.blueAccent.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),

                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.orange.withValues(
                                  alpha: isDark ? 0.08 : 0.05,
                                ),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.orange.withValues(alpha: 0.2),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.info_outline_rounded,
                                    color: Colors.orange,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      context.tr.customizeEachPrayerNote,
                                      style: GoogleFonts.cairo(
                                        color: Colors.orange.withValues(
                                          alpha: 0.9,
                                        ),
                                        fontSize: 11.5,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openCustomizeForPrayer(PrayerRow row) async {
    if (row.noAdhan == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr.sunriseNoAdhan, style: GoogleFonts.cairo()),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    final PrayerCustomization config = _customizationFor(row.key);
    final tr = context.tr;
    MuezzinInfo? pendingMuezzin;
    bool resetToDefaultMuezzin = false;
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return PrayerCustomizeSheet(
          row: row,
          initialConfig: config,
          currentMuezzinName: tr.t(_effectiveForKey(row.key).name),
          gold: _gold,
          onChangeMuezzin: () async {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final currentId =
                resetToDefaultMuezzin
                    ? (_defaultMuezzin?.id ?? '')
                    : (pendingMuezzin?.id ?? _effectiveForKey(row.key).id);
            final selected = await showModalBottomSheet<MuezzinInfo?>(
              context: context,
              backgroundColor: Colors.transparent,
              isScrollControlled: true,
              builder:
                  (ctx) => MuezzinPickerSheet(
                    gold: _gold,
                    bg: isDark ? const Color(0xFF151B26) : Colors.white,
                    title: tr.customizeMuezzinFor(row.name),
                    currentId: currentId,
                  ),
            );
            if (selected == null) return null;
            if (selected.id == '__DEFAULT__') {
              resetToDefaultMuezzin = true;
              pendingMuezzin = null;
              final defMuezzin =
                  _defaultMuezzin ?? muezzinCatalog.first.items.first;
              return tr.t(defMuezzin.name);
            } else {
              resetToDefaultMuezzin = false;
              pendingMuezzin = selected;
              return tr.t(selected.name);
            }
          },
          onPreviewReminder: (soundName) => _previewReminderSound(soundName),
          onPreviewIqama: (soundId) => _previewIqamaSound(soundId),
          onSave: (newConfig) async {
            if (resetToDefaultMuezzin) {
              await MuezzinStore.clearCustomForPrayer(row.key);
            } else if (pendingMuezzin != null) {
              await MuezzinStore.setCustomForPrayer(row.key, pendingMuezzin!);
            }
            await _loadDefaultAndEffective();
            final effectiveMuezzin = _effectiveForKey(row.key);
            if (!effectiveMuezzin.isBuiltIn) {
              final localPath = await AdhanAudioService.instance.getLocalPath(
                effectiveMuezzin.id,
              );
              if (localPath == null || localPath.isEmpty) {
                final downloaded = await AdhanAudioService.instance
                    .downloadAndSave(effectiveMuezzin.id, effectiveMuezzin.url);
                if ((downloaded == null || downloaded.isEmpty) && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        context.tr.muezzinSoundsNotDownloaded,
                        style: GoogleFonts.cairo(),
                      ),
                      backgroundColor: Colors.orange,
                      duration: const Duration(seconds: 4),
                    ),
                  );
                }
              }
            }
            await _saveCustomizationQuick(row.key, newConfig);
            await _previewPlayer.stop();
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Row(
                    children: [
                      const Icon(Icons.check_circle, color: Colors.white),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.tr.customizationSavedFor(row.name),
                          style: GoogleFonts.cairo(),
                        ),
                      ),
                    ],
                  ),
                  backgroundColor: Colors.green,
                  duration: const Duration(seconds: 2),
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
            }
            if (mounted) setState(() {});
            if (_adhanEnabled) {
              await _rescheduleConfiguredPrayers();
            }
          },
          onResetDefault: () async {
            pendingMuezzin = null;
            resetToDefaultMuezzin = false;
            await MuezzinStore.clearCustomForPrayer(row.key);
            await _loadDefaultAndEffective();
            final defaultConfig = PrayerCustomization.defaults();
            await _saveCustomizationQuick(row.key, defaultConfig);
            await _previewPlayer.stop();
            if (mounted) setState(() {});
            if (_adhanEnabled) {
              await _rescheduleConfiguredPrayers();
            }
            return tr.t(_effectiveForKey(row.key).name);
          },
        );
      },
    );
    await _previewPlayer.stop();
  }

  Future<void> _openDefaultMuezzinSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => MuezzinSettingsScreen(primaryColor: widget.primaryColor),
      ),
    );
    await _loadDefaultAndEffective();
    if (mounted) setState(() {});
    if (_adhanEnabled) {
      await _ensureSelectedMuezzinsDownloaded();
      await _rescheduleConfiguredPrayers();
    }
  }

  Future<void> _toggleAdhan(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value) {
      final status = await _refreshAdhanSetupStatus();
      if (!mounted) return;
      if (status.hasNotification &&
          status.hasExactAlarm &&
          status.missingStepsCount == 0) {
        await _ensureSelectedMuezzinsDownloaded();
        if (!mounted) return;
        await _activateAdhanAndSchedule(prefs);
        await _refreshAdhanSetupStatus();
        return;
      }
      await _openAdhanSetupSheet(initialStatus: status);
    } else {
      if (mounted) setState(() => _adhanEnabled = false);
      await prefs.setBool('adhan_enabled', false);
      await NativeAdhanBridge.cancelAllAlarms();
      await _refreshAdhanSetupStatus();
      if (!mounted) return;
      _showErrorSnackBar(context.tr.autoAdhanDisabled, isOrange: true);
    }
  }

  Future<void> _activateAdhanAndSchedule(
    SharedPreferences prefs, {
    String? successMessage,
    bool showFeedback = true,
  }) async {
    if (mounted) setState(() => _adhanEnabled = true);
    await prefs.setBool('adhan_enabled', true);
    final scheduled = await _rescheduleConfiguredPrayers();
    if (!mounted || !showFeedback) return;
    if (scheduled) {
      if (successMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              successMessage,
              style: GoogleFonts.cairo(fontSize: 13),
            ),
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 4),
          ),
        );
      } else {
        _showSuccessMessage();
      }
    } else {
      _showErrorSnackBar(
        !_hasResolvedLocation
            ? context.tr.noValidLocationNotice
            : context.tr.conditionsNotMetForAdhan,
        isOrange: !_hasResolvedLocation,
      );
    }
  }

  Future<bool> _rescheduleConfiguredPrayers() async {
    if (!_adhanEnabled) return false;
    return PrayerScheduleService.rebuildAndSaveSchedule(force: true);
  }

  void _showSuccessMessage() {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr.adhanScheduledSuccessfully,
            style: GoogleFonts.cairo(),
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  void _showErrorSnackBar(String message, {bool isOrange = false}) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message, style: GoogleFonts.cairo()),
          backgroundColor: isOrange ? Colors.orange : Colors.red,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _playNextAdhanPreview() async {
    if (_nextIndex < 0) return;
    final row = _rows[_nextIndex];
    if (row.noAdhan == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr.sunriseNoAdhan, style: GoogleFonts.cairo()),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final m = _effectiveForKey(row.key);
    final local =
        m.isBuiltIn
            ? null
            : await AdhanAudioService.instance.getLocalPath(m.id);
    final assetPath =
        m.isBuiltIn && m.localSoundName.isNotEmpty
            ? 'assets/adahn/${m.localSoundName}.mp3'
            : null;
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => AdhanPlayerScreen(
              primaryColor: widget.primaryColor,
              prayerName: row.name,
              muezzinName: context.tr.t(m.name),
              url: m.url,
              localPath: local,
              assetPath: assetPath,
            ),
      ),
    );
  }


  // BUILD - Now uses extracted widgets

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gold = const Color(0xFFE6B325);
    final prayerController = context.watch<PrayerTimesController>();
    final cityName = prayerController.cityName;
    final bgColor = isDark ? const Color(0xFF101917) : const Color(0xFFF7F0E1);

    if (_loading) {
      return Scaffold(
        backgroundColor: bgColor,
        body: Center(child: CircularProgressIndicator(color: gold)),
      );
    }

    final nextRemain = _remainingNotifier.value;
    final nextRow = _nextIndex >= 0 ? _rows[_nextIndex] : null;
    final nextM = nextRow == null ? null : _effectiveForKey(nextRow.key);

    return Scaffold(
      backgroundColor: bgColor,
      extendBodyBehindAppBar: true,
      appBar: PrayerAppBar(
        cityName: cityName,
        adhanEnabled: _adhanEnabled,
        isDark: isDark,
        gold: gold,
        onRefreshLocation: () async {
          await context
              .read<PrayerTimesController>()
              .refreshLocationAndPrayerTimes(forceLocation: true);
          if (!mounted) return;
          _syncFromController();
        },
        onAdhanSettings: _showAdhanSettings,
        onMuezzinSettings: _openDefaultMuezzinSettings,
        onBack: () => Navigator.pop(context),
      ),
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 330,
            child: Container(
              decoration: const BoxDecoration(
                color: Color(0xFF10233F),
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(34),
                  bottomRight: Radius.circular(34),
                ),
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
              children: [
                const SizedBox(height: 62),

                if (!_hasResolvedLocation)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: gold.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: gold.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      context.tr.noValidLocationNotice,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.cairo(
                        color: isDark ? Colors.white : Colors.black87,
                        fontSize: 13,
                      ),
                    ),
                  ),

                if (!_hasResolvedLocation) const SizedBox(height: 16),

                // بطاقة الصلاة القادمة
                NextPrayerCard(
                  prayerName: nextRow?.name,
                  prayerTime: nextRow?.time,
                  muezzinName: nextM == null ? null : context.tr.t(nextM.name),
                  remainingTime: nextRemain,
                  remainingTimeListenable: _remainingNotifier,
                  isDark: isDark,
                  gold: gold,
                  onListenAdhan: _playNextAdhanPreview,
                ),

                if (_setupStatus != null && !_setupStatus!.isFullyReady) ...[
                  const SizedBox(height: 14),
                  AdhanSetupBanner(
                    status: _setupStatus!,
                    isDark: isDark,
                    gold: gold,
                    onTapSetup:
                        () => _openAdhanSetupSheet(initialStatus: _setupStatus),
                  ),
                ],

                const SizedBox(height: 18),

                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder:
                            (_) => PrayerOSScreen(primary: Color(0xFFE6B325)),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        const Expanded(child: Divider(thickness: 1)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            'PRAYER OS',
                            style: GoogleFonts.cairo(
                              color:
                                  isDark
                                      ? Colors.white70
                                      : const Color(0xFF24201C),
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        const Expanded(child: Divider(thickness: 1)),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),
                RadioMiniPlayer(gold: gold),
                const SizedBox(height: 22),

                // عنوان الجدول
                PrayerScheduleHeader(
                  nextPrayerName: nextRow?.name,
                  isDark: isDark,
                  gold: gold,
                ),

                const SizedBox(height: 12),

                // قائمة الصلوات
                ..._rows.map((row) {
                  final m = _effectiveForKey(row.key);
                  final isDefaultMuezzin = _isPrayerUsingDefaultMuezzin(
                    row.key,
                  );
                  final config = _customizationFor(row.key);

                  return PrayerRowCard(
                    row: row,
                    muezzinName: context.tr.t(m.name),
                    isDefaultMuezzin: isDefaultMuezzin,
                    config: config,
                    isDark: isDark,
                    gold: gold,
                    onTap: () => _openCustomizeForPrayer(row),
                  );
                }),

                const SizedBox(height: 80),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
