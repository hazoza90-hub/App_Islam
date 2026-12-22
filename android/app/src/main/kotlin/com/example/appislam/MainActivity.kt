package com.example.appislam

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.KeyEvent
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : AudioServiceActivity() {
    private val CHANNEL = "adhan_native_bridge"
    private var speechPlugin: NativeSpeechPlugin? = null
    private var nativeExoVideoPlugin: NativeExoVideoPlugin? = null
    private var adhanChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val speechChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "native_speech")
        speechPlugin = NativeSpeechPlugin(this, speechChannel)
        nativeExoVideoPlugin = NativeExoVideoPlugin(this, flutterEngine)
        NativeAudioCacheProxy.attach(this, flutterEngine)

        createAllNotificationChannels()
        DailyRescheduleManager.scheduleDailyReschedule(this)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        adhanChannel = channel
        AdhanPlaybackService.onPlaybackStateChanged = { playing, prayerName, playbackType ->
            runOnUiThread {
                adhanChannel?.invokeMethod(
                    "onAdhanPlaybackStateChanged",
                    mapOf(
                        "isPlaying" to playing,
                        "prayerName" to prayerName,
                        "playbackType" to playbackType
                    )
                )
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleNativeAdhan" -> {
                    val triggerAt = (call.argument<Number>("triggerAt") ?: 0).toLong()
                    val prayerName = call.argument<String>("prayerName") ?: "الصلاة"
                    val requestCode = (call.argument<Number>("requestCode") ?: 999).toInt()
                    val soundName = call.argument<String>("soundName") ?: "makkah"
                    val localPath = call.argument<String>("localPath")
                    val success = AlarmScheduler.scheduleAdhan(
                        this,
                        triggerAt,
                        prayerName,
                        requestCode,
                        soundName,
                        localPath,
                        false
                    )
                    result.success(success)
                }
                "cancelNativeAdhan" -> {
                    val requestCode = call.argument<Int>("requestCode") ?: 999
                    AlarmScheduler.cancelAdhan(this, requestCode)
                    result.success(true)
                }
                "scheduleNativeIqama" -> {
                    val triggerAt = (call.argument<Number>("triggerAt") ?: 0).toLong()
                    val prayerName = call.argument<String>("prayerName") ?: "الصلاة"
                    val requestCode = (call.argument<Number>("requestCode") ?: 999).toInt()
                    val soundName = call.argument<String>("soundName") ?: "iqama1"
                    val localPath = call.argument<String>("localPath")
                    val success = AlarmScheduler.scheduleIqama(
                        this,
                        triggerAt,
                        prayerName,
                        requestCode,
                        soundName,
                        localPath
                    )
                    result.success(success)
                }
                "cancelNativeIqama" -> {
                    val requestCode = call.argument<Int>("requestCode") ?: 999
                    AlarmScheduler.cancelIqama(this, requestCode)
                    result.success(true)
                }
                "scheduleNativeReminder" -> {
                    val triggerAt = (call.argument<Number>("triggerAt") ?: 0).toLong()
                    val prayerName = call.argument<String>("prayerName") ?: "الصلاة"
                    val requestCode = (call.argument<Number>("requestCode") ?: 999).toInt()
                    val soundName = call.argument<String>("soundName") ?: "hayalaaslah"
                    val localPath = call.argument<String>("localPath")
                    val success = AlarmScheduler.scheduleReminder(
                        this,
                        triggerAt,
                        prayerName,
                        requestCode,
                        soundName,
                        localPath
                    )
                    result.success(success)
                }
                "cancelNativeReminder" -> {
                    val requestCode = call.argument<Int>("requestCode") ?: 999
                    AlarmScheduler.cancelReminder(this, requestCode)
                    result.success(true)
                }
                "cancelAllAlarms" -> {
                    NativePrayerScheduler.cancelAll(this)
                    result.success(true)
                }
                "rescheduleSavedPrayerSchedule" -> {
                    val scheduled = NativePrayerScheduler.scheduleAll(this)
                    result.success(scheduled)
                }
                "savePrayerSchedule" -> {
                    try {
                        @Suppress("UNCHECKED_CAST")
                        val scheduleList = call.argument<List<Map<String, Any>>>("schedule")
                        if (scheduleList != null) {
                            val schedule = scheduleList.map { dayMap ->
                                DayPrayerTimesWithCustomization(
                                    date = dayMap["date"] as String,
                                    fajr = parsePrayerCustomization(dayMap["fajr"] as Map<String, Any>),
                                    sunrise = parsePrayerCustomization(dayMap["sunrise"] as Map<String, Any>),
                                    dhuhr = parsePrayerCustomization(dayMap["dhuhr"] as Map<String, Any>),
                                    asr = parsePrayerCustomization(dayMap["asr"] as Map<String, Any>),
                                    maghrib = parsePrayerCustomization(dayMap["maghrib"] as Map<String, Any>),
                                    isha = parsePrayerCustomization(dayMap["isha"] as Map<String, Any>)
                                )
                            }
                            PrayerTimesScheduleStorage.saveSchedule(this, schedule)
                            val scheduled = NativePrayerScheduler.scheduleAll(this)
                            result.success(scheduled)
                        } else {
                            result.error("INVALID_SCHEDULE", "Schedule is null", null)
                        }
                    } catch (e: Exception) {
                        result.error("PARSE_ERROR", e.message, e.stackTraceToString())
                    }
                }
                "scheduleSalawatReminder" -> {
                    val triggerAt = (call.argument<Number>("triggerAt") ?: 0).toLong()
                    val intervalMillis = (call.argument<Number>("intervalMillis") ?: 600000).toLong()
                    val requestCode = (call.argument<Number>("requestCode") ?: 7007).toInt()
                    val message = call.argument<String>("message") ?: "اللهم صل وسلم على نبينا محمد ﷺ"
                    val soundName = call.argument<String>("soundName") ?: "saly"
                    val localPath = call.argument<String>("localPath")
                    AlarmScheduler.scheduleSalawat(
                        this,
                        triggerAt,
                        intervalMillis,
                        requestCode,
                        message,
                        soundName,
                        localPath
                    )
                    result.success(true)
                }
                "cancelSalawatReminder" -> {
                    val requestCode = call.argument<Int>("requestCode") ?: 7007
                    AlarmScheduler.cancelSalawat(this, requestCode)
                    result.success(true)
                }
                "getAdhanDiagnosticInfo" -> {
                    result.success(buildAdhanDiagnosticInfo())
                }
                "scheduleTestAdhan" -> {
                    val delaySeconds = (call.argument<Number>("delaySeconds") ?: 10).toLong().coerceAtLeast(1L)
                    val prayerName = call.argument<String>("prayerName") ?: "اختبار الأذان"
                    val soundName = call.argument<String>("soundName")?.takeIf { it.isNotBlank() } ?: "makkah"
                    val localPath = call.argument<String>("localPath")
                    val triggerAt = System.currentTimeMillis() + (delaySeconds * 1000L)
                    val scheduled = AlarmScheduler.scheduleAdhan(
                        context = this,
                        triggerAtMillis = triggerAt,
                        prayerName = prayerName,
                        requestCode = 99999,
                        soundName = soundName,
                        localPath = localPath,
                        isReminder = false
                    )
                    if (scheduled) {
                        AdhanPlaybackService.recordNativeEvent(
                            this,
                            "Scheduled test adhan in ${delaySeconds}s ($prayerName)"
                        )
                    } else {
                        AdhanPlaybackService.recordNativeEvent(
                            this,
                            "Failed scheduling test adhan (exact alarm permission missing)"
                        )
                    }
                    result.success(scheduled)
                }
                "openOemAutostartSettings" -> {
                    result.success(openOemAutostartSettings())
                }
                "stopNativeAdhan" -> {
                    AdhanPlaybackService.stop(this)
                    result.success(true)
                }
                "getAdhanPlaybackState" -> {
                    result.success(AdhanPlaybackService.currentPlaybackInfo())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun buildAdhanDiagnosticInfo(): Map<String, Any> {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val canScheduleExactAlarms = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            alarmManager.canScheduleExactAlarms()
        } else {
            true
        }
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val systemNextAlarmMillis = try {
            alarmManager.nextAlarmClock?.triggerTime ?: 0L
        } catch (_: Exception) {
            0L
        }
        return mapOf(
            "canScheduleExactAlarms" to canScheduleExactAlarms,
            "scheduledAlarmsCount" to prefs.getInt("flutter.scheduled_alarms_count", 0),
            "nextScheduledAdhanMillis" to prefs.getLong("flutter.next_scheduled_adhan_millis", 0L),
            "systemNextAlarmMillis" to systemNextAlarmMillis,
            "lastNativeEvent" to (prefs.getString("flutter.last_adhan_native_event", "") ?: ""),
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun openOemAutostartSettings(): Boolean {
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase(Locale.ROOT)
        val appLabel = try {
            applicationInfo.loadLabel(packageManager).toString()
        } catch (_: Exception) {
            packageName
        }

        val candidates = mutableListOf<Intent>()
        when {
            manufacturer.contains("xiaomi") || manufacturer.contains("redmi") || manufacturer.contains("poco") -> {
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.miui.powerkeeper",
                        "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"
                    )
                    putExtra("package_name", packageName)
                    putExtra("package_label", appLabel)
                }
            }
            manufacturer.contains("oppo") || manufacturer.contains("realme") || manufacturer.contains("oneplus") -> {
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.permission.startup.StartupAppListActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.oplus.battery",
                        "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.oneplus.security",
                        "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"
                    )
                }
            }
            manufacturer.contains("vivo") || manufacturer.contains("iqoo") -> {
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.vivo.permissionmanager",
                        "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"
                    )
                }
            }
            manufacturer.contains("huawei") || manufacturer.contains("honor") -> {
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.optimize.process.ProtectActivity"
                    )
                }
            }
            manufacturer.contains("samsung") -> {
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.samsung.android.lool",
                        "com.samsung.android.sm.battery.ui.BatteryActivity"
                    )
                }
                candidates += Intent().apply {
                    component = ComponentName(
                        "com.samsung.android.sm",
                        "com.samsung.android.sm.ui.battery.BatteryActivity"
                    )
                }
            }
        }

        for (intent in candidates) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                return true
            } catch (_: Exception) {}
        }

        return try {
            val detailsIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(detailsIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun parsePrayerCustomization(map: Map<String, Any>): PrayerCustomizationData {
        return PrayerCustomizationData(
            time = (map["time"] as Number).toLong(),
            adhanEnabled = (map["adhanEnabled"] as? Boolean) ?: true,
            muezzinSound = (map["muezzinSound"] as? String) ?: "makkah",
            muezzinLocalPath = map["muezzinLocalPath"] as? String,
            reminderEnabled = (map["reminderEnabled"] as? Boolean) ?: false,
            reminderOffset = (map["reminderOffset"] as? Number)?.toInt() ?: 10,
            reminderSound = (map["reminderSound"] as? String) ?: "hayalaaslah",
            reminderLocalPath = map["reminderLocalPath"] as? String,
            iqamaEnabled = (map["iqamaEnabled"] as? Boolean) ?: false,
            iqamaDelay = (map["iqamaDelay"] as? Number)?.toInt() ?: 10,
            iqamaSound = (map["iqamaSound"] as? String) ?: "iqama1",
            iqamaLocalPath = map["iqamaLocalPath"] as? String
        )
    }

    private fun createAllNotificationChannels() {
        AdhanPlaybackService.ensureNotificationChannels(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val salawatChannel = NotificationChannel(
                "salawat_channel",
                "الصلاة على النبي ﷺ",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "تنبيهات التذكير بالصلاة على النبي ﷺ"
            }
            manager.createNotificationChannel(salawatChannel)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (speechPlugin?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if ((keyCode == KeyEvent.KEYCODE_VOLUME_DOWN || keyCode == KeyEvent.KEYCODE_VOLUME_UP) &&
            AdhanPlaybackService.isCurrentlyPlaying()
        ) {
            AdhanPlaybackService.recordNativeEvent(this, "Stopped via MainActivity volume key")
            AdhanPlaybackService.stop(this)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onDestroy() {
        AdhanPlaybackService.onPlaybackStateChanged = null
        adhanChannel = null
        speechPlugin?.dispose()
        nativeExoVideoPlugin?.disposeAll()
        nativeExoVideoPlugin = null
        NativeAudioCacheProxy.detach()
        super.onDestroy()
    }
}
