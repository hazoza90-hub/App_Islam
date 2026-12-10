package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class TimeChangeReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "TimeChangeReceiver"
        private const val ACTION_EXACT_ALARM_PERMISSION_CHANGED =
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED"
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_TIMEZONE_CHANGED &&
            action != Intent.ACTION_TIME_CHANGED &&
            action != Intent.ACTION_DATE_CHANGED &&
            action != ACTION_EXACT_ALARM_PERMISSION_CHANGED
        ) {
            return
        }

        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED ||
            action == Intent.ACTION_DATE_CHANGED
        ) {
            prefs.edit()
                .putBoolean("flutter.prayer_schedule_needs_update", true)
                .putBoolean("flutter.full_schedule_saved", false)
                .apply()
        }

        try {
            val adhanEnabled = prefs.getBoolean("flutter.adhan_enabled", false)
            var scheduled = false
            if (adhanEnabled) {
                scheduled = NativePrayerScheduler.scheduleAll(context)
            }
            DailyRescheduleManager.scheduleDailyReschedule(context)
            AdhanPlaybackService.recordNativeEvent(
                context,
                "TimeChangeReceiver: $action (adhanEnabled=$adhanEnabled, scheduled=$scheduled)"
            )
            Log.d(TAG, "Handled $action (adhanEnabled=$adhanEnabled, scheduled=$scheduled)")
        } catch (error: Exception) {
            AdhanPlaybackService.recordNativeEvent(
                context,
                "TimeChangeReceiver error on $action: ${error.message}"
            )
            Log.e(TAG, "Unable to refresh prayer alarms", error)
        }
    }
}
