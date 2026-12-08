package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class TimeChangeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_TIMEZONE_CHANGED &&
            action != Intent.ACTION_TIME_CHANGED &&
            action != Intent.ACTION_DATE_CHANGED
        ) {
            return
        }

        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean("flutter.prayer_schedule_needs_update", true)
            .putBoolean("flutter.full_schedule_saved", false)
            .apply()

        try {
            if (action == Intent.ACTION_TIME_CHANGED || action == Intent.ACTION_TIMEZONE_CHANGED) {
                NativePrayerScheduler.cancelAll(context)
            } else if (action == Intent.ACTION_DATE_CHANGED &&
                prefs.getBoolean("flutter.adhan_enabled", false)
            ) {
                NativePrayerScheduler.scheduleAll(context)
            }
            DailyRescheduleManager.scheduleDailyReschedule(context)
            Log.d("TimeChangeReceiver", "Handled $action (needs_update=true)")
        } catch (error: Exception) {
            Log.e("TimeChangeReceiver", "Unable to refresh prayer alarms", error)
        }
    }
}
