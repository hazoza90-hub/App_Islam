package com.example.appislam

import android.content.Context
import android.util.Log

object NativePrayerScheduler {
    private const val TAG = "NativePrayerScheduler"
    private const val BASE_REQUEST_CODE = 10000
    private const val MAX_SCHEDULE_DAYS = 14

    fun generateRequestCode(dayIndex: Int, prayerIndex: Int, type: Int): Int {
        return BASE_REQUEST_CODE + (dayIndex * 5) + prayerIndex + (type * 1000)
    }

    private fun hasUpcomingEvent(customization: PrayerCustomizationData, now: Long): Boolean {
        if (customization.adhanEnabled && customization.time > now) return true
        if (customization.reminderEnabled && customization.reminderOffset > 0) {
            val reminderTime = customization.time - (customization.reminderOffset * 60_000L)
            if (reminderTime > now) return true
        }
        if (customization.iqamaEnabled && customization.iqamaDelay > 0) {
            val iqamaTime = customization.time + (customization.iqamaDelay * 60_000L)
            if (iqamaTime > now) return true
        }
        return false
    }

    fun scheduleAll(context: Context): Boolean {
        val schedule = PrayerTimesScheduleStorage.loadSchedule(context)
        if (schedule.isEmpty()) {
            Log.w(TAG, "No prayer schedule found. Open app to generate.")
            setNeedsUpdateFlag(context)
            return false
        }

        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val adhanEnabled = prefs.getBoolean("flutter.adhan_enabled", false)
        if (!adhanEnabled) {
            Log.d(TAG, "Adhan disabled, cancelling existing alarms and skipping")
            cancelAll(context)
            return false
        }

        val now = System.currentTimeMillis()
        val futureDays = schedule.filter { day ->
            hasUpcomingEvent(day.fajr, now) ||
                hasUpcomingEvent(day.dhuhr, now) ||
                hasUpcomingEvent(day.asr, now) ||
                hasUpcomingEvent(day.maghrib, now) ||
                hasUpcomingEvent(day.isha, now)
        }.take(MAX_SCHEDULE_DAYS)

        if (futureDays.isEmpty()) {
            cancelAll(context)
            val hasAnyFuturePrayerTime = schedule.any { day ->
                day.fajr.time > now ||
                    day.dhuhr.time > now ||
                    day.asr.time > now ||
                    day.maghrib.time > now ||
                    day.isha.time > now
            }
            if (!hasAnyFuturePrayerTime) {
                Log.w(TAG, "No future days to schedule. Needs update!")
                setNeedsUpdateFlag(context)
                return false
            }
            Log.d(TAG, "All upcoming prayers are disabled individually; alarms cleared")
            prefs.edit()
                .putInt("flutter.scheduled_days_count", 0)
                .putInt("flutter.scheduled_alarms_count", 0)
                .putLong("flutter.next_scheduled_adhan_millis", 0L)
                .apply()
            return true
        }

        if (futureDays.size <= 5) {
            Log.w(TAG, "Only ${futureDays.size} future days left. Needs update!")
            setNeedsUpdateFlag(context)
        }

        cancelAll(context)
        Log.d(TAG, "Scheduling ${futureDays.size} days with full customization")

        var totalScheduled = 0
        var earliestAdhanMillis = Long.MAX_VALUE
        futureDays.forEachIndexed { dayIndex, day ->
            val (dayCount, dayNextAdhan) = scheduleDayPrayers(context, day, now, dayIndex)
            totalScheduled += dayCount
            if (dayNextAdhan in 1L until earliestAdhanMillis) {
                earliestAdhanMillis = dayNextAdhan
            }
        }
        val nextScheduledAdhanMillis = if (earliestAdhanMillis == Long.MAX_VALUE) 0L else earliestAdhanMillis

        if (totalScheduled == 0) {
            Log.e(TAG, "Future events exist but 0 alarms were scheduled (permission denied or failed)")
            prefs.edit()
                .putInt("flutter.scheduled_days_count", 0)
                .putInt("flutter.scheduled_alarms_count", 0)
                .putLong("flutter.next_scheduled_adhan_millis", 0L)
                .putBoolean("flutter.prayer_schedule_needs_update", true)
                .apply()
            return false
        }

        prefs.edit()
            .putInt("flutter.scheduled_days_count", futureDays.size)
            .putInt("flutter.scheduled_alarms_count", totalScheduled)
            .putLong("flutter.next_scheduled_adhan_millis", nextScheduledAdhanMillis)
            .apply()
        Log.d(TAG, "All prayers scheduled: $totalScheduled alarms set (nextAdhan=$nextScheduledAdhanMillis)")
        return true
    }

    private fun scheduleDayPrayers(
        context: Context,
        day: DayPrayerTimesWithCustomization,
        now: Long,
        dayIndex: Int
    ): Pair<Int, Long> {
        var count = 0
        var nextAdhanMillis = Long.MAX_VALUE
        val prayers = listOf(
            Triple(0, "الفجر", day.fajr),
            Triple(1, "الظهر", day.dhuhr),
            Triple(2, "العصر", day.asr),
            Triple(3, "المغرب", day.maghrib),
            Triple(4, "العشاء", day.isha)
        )

        prayers.forEach { (prayerIndex, prayerName, customization) ->
            val adhanCode = generateRequestCode(dayIndex, prayerIndex, 0)
            val reminderCode = generateRequestCode(dayIndex, prayerIndex, 1)
            val iqamaCode = generateRequestCode(dayIndex, prayerIndex, 2)

            if (customization.adhanEnabled && customization.time > now) {
                val adhanScheduled = AlarmScheduler.scheduleAdhan(
                    context = context,
                    triggerAtMillis = customization.time,
                    prayerName = prayerName,
                    requestCode = adhanCode,
                    soundName = customization.muezzinSound,
                    localPath = customization.muezzinLocalPath,
                    isReminder = false
                )
                if (adhanScheduled) {
                    count++
                    if (customization.time < nextAdhanMillis) {
                        nextAdhanMillis = customization.time
                    }
                }
            }

            if (customization.reminderEnabled && customization.reminderOffset > 0) {
                val reminderTime = customization.time - (customization.reminderOffset * 60_000L)
                if (reminderTime > now) {
                    if (AlarmScheduler.scheduleReminder(
                            context = context,
                            triggerAtMillis = reminderTime,
                            prayerName = prayerName,
                            requestCode = reminderCode,
                            soundName = customization.reminderSound,
                            localPath = customization.reminderLocalPath
                        )
                    ) {
                        count++
                    }
                }
            }

            if (customization.iqamaEnabled && customization.iqamaDelay > 0) {
                val iqamaTime = customization.time + (customization.iqamaDelay * 60_000L)
                if (iqamaTime > now) {
                    if (AlarmScheduler.scheduleIqama(
                            context = context,
                            triggerAtMillis = iqamaTime,
                            prayerName = prayerName,
                            requestCode = iqamaCode,
                            soundName = customization.iqamaSound,
                            localPath = customization.iqamaLocalPath
                        )
                    ) {
                        count++
                    }
                }
            }
        }
        return count to (if (nextAdhanMillis == Long.MAX_VALUE) 0L else nextAdhanMillis)
    }

    fun cancelAll(context: Context) {
        for (dayIndex in 0 until MAX_SCHEDULE_DAYS) {
            for (prayerIndex in 0 until 5) {
                for (type in 0 until 3) {
                    val code = generateRequestCode(dayIndex, prayerIndex, type)
                    when (type) {
                        0 -> AlarmScheduler.cancelAdhan(context, code)
                        1 -> AlarmScheduler.cancelReminder(context, code)
                        2 -> AlarmScheduler.cancelIqama(context, code)
                    }
                }
            }
        }

        val legacyIds = listOf(100, 101, 102, 103, 104)
        legacyIds.forEach { id ->
            AlarmScheduler.cancelAdhan(context, id)
            AlarmScheduler.cancelReminder(context, id + 1000)
            AlarmScheduler.cancelIqama(context, id + 2000)
        }

        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        prefs.edit()
            .putInt("flutter.scheduled_alarms_count", 0)
            .putLong("flutter.next_scheduled_adhan_millis", 0L)
            .apply()
        Log.d(TAG, "All alarms cancelled")
    }

    private fun setNeedsUpdateFlag(context: Context) {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        prefs.edit().putBoolean("flutter.prayer_schedule_needs_update", true).apply()
    }
}
