package com.example.appislam

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

object AlarmScheduler {
    private const val TAG = "AlarmScheduler"

    fun scheduleAdhan(
        context: Context,
        triggerAtMillis: Long,
        prayerName: String,
        requestCode: Int,
        soundName: String,
        localPath: String?,
        isReminder: Boolean
    ): Boolean {
        if (triggerAtMillis <= System.currentTimeMillis()) {
            Log.w(TAG, "⏭️ Skipping adhan $prayerName - time already passed")
            return false
        }
        Log.d(TAG, "scheduleAdhan: $prayerName at $triggerAtMillis (code=$requestCode)")
        val intent = Intent(context, AdhanReceiver::class.java).apply {
            addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            putExtra("prayerName", prayerName)
            putExtra("soundName", soundName)
            putExtra("localPath", localPath)
            putExtra("isReminder", isReminder)
            putExtra("requestCode", requestCode)
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return if (isReminder) {
            scheduleExactAlarm(context, triggerAtMillis, pendingIntent, "Reminder $prayerName")
        } else {
            scheduleAlarmClock(context, triggerAtMillis, pendingIntent, "Adhan $prayerName")
        }
    }

    fun scheduleReminder(
        context: Context,
        triggerAtMillis: Long,
        prayerName: String,
        requestCode: Int,
        soundName: String,
        localPath: String?
    ): Boolean {
        if (triggerAtMillis <= System.currentTimeMillis()) {
            Log.w(TAG, "⏭️ Skipping reminder $prayerName - time already passed")
            return false
        }
        Log.d(TAG, "scheduleReminder: $prayerName at $triggerAtMillis (code=$requestCode)")
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            putExtra("prayerName", prayerName)
            putExtra("soundName", soundName)
            putExtra("localPath", localPath)
            putExtra("requestCode", requestCode)
            putExtra("triggerAt", triggerAtMillis)
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return scheduleExactAlarm(context, triggerAtMillis, pendingIntent, "Reminder $prayerName")
    }

    fun scheduleIqama(
        context: Context,
        triggerAtMillis: Long,
        prayerName: String,
        requestCode: Int,
        soundName: String,
        localPath: String?
    ): Boolean {
        if (triggerAtMillis <= System.currentTimeMillis()) {
            Log.w(TAG, "⏭️ Skipping iqama $prayerName - time already passed")
            return false
        }
        Log.d(TAG, "scheduleIqama: $prayerName at $triggerAtMillis (code=$requestCode)")
        val intent = Intent(context, IqamaReceiver::class.java).apply {
            addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            putExtra("prayerName", prayerName)
            putExtra("soundName", soundName)
            putExtra("localPath", localPath)
            putExtra("requestCode", requestCode)
            putExtra("triggerAt", triggerAtMillis)
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return scheduleExactAlarm(context, triggerAtMillis, pendingIntent, "Iqama $prayerName")
    }

    fun scheduleSalawat(
        context: Context,
        triggerAtMillis: Long,
        intervalMillis: Long,
        requestCode: Int,
        message: String,
        soundName: String,
        localPath: String?
    ) {
        Log.d(TAG, "scheduleSalawat at $triggerAtMillis")
        val intent = Intent(context, SalawatReceiver::class.java).apply {
            putExtra("message", message)
            putExtra("soundName", soundName)
            putExtra("localPath", localPath)
            putExtra("intervalMillis", intervalMillis)
            putExtra("requestCode", requestCode)
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        scheduleExactAlarm(context, triggerAtMillis, pendingIntent, "Salawat")
    }

    private fun scheduleAlarmClock(
        context: Context,
        triggerAtMillis: Long,
        pendingIntent: PendingIntent,
        label: String
    ): Boolean {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
            Log.e(TAG, "❌ Cannot schedule alarm clock for $label - SCHEDULE_EXACT_ALARM denied")
            return false
        }
        val showIntent = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return try {
            alarmManager.setAlarmClock(
                AlarmManager.AlarmClockInfo(triggerAtMillis, showIntent),
                pendingIntent
            )
            Log.d(TAG, "✅ $label scheduled via setAlarmClock")
            true
        } catch (e: SecurityException) {
            Log.e(TAG, "❌ SecurityException scheduling alarm clock $label", e)
            false
        } catch (e: Exception) {
            Log.e(TAG, "❌ Failed to schedule alarm clock $label", e)
            false
        }
    }

    private fun scheduleExactAlarm(
        context: Context,
        triggerAtMillis: Long,
        pendingIntent: PendingIntent,
        label: String
    ): Boolean {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
            Log.e(TAG, "❌ Cannot schedule exact alarms - permission denied")
            return false
        }
        return try {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                triggerAtMillis,
                pendingIntent
            )
            Log.d(TAG, "✅ $label scheduled successfully")
            true
        } catch (e: SecurityException) {
            Log.e(TAG, "❌ SecurityException scheduling $label", e)
            false
        } catch (e: Exception) {
            Log.e(TAG, "❌ Failed to schedule $label", e)
            false
        }
    }

    private fun cancelBroadcastAlarm(context: Context, receiverClass: Class<*>, requestCode: Int) {
        val intent = Intent(context, receiverClass)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (pendingIntent != null) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
        }
    }

    fun cancelAdhan(context: Context, requestCode: Int) {
        cancelBroadcastAlarm(context, AdhanReceiver::class.java, requestCode)
    }

    fun cancelReminder(context: Context, requestCode: Int) {
        cancelBroadcastAlarm(context, ReminderReceiver::class.java, requestCode)
    }

    fun cancelIqama(context: Context, requestCode: Int) {
        cancelBroadcastAlarm(context, IqamaReceiver::class.java, requestCode)
    }

    fun cancelSalawat(context: Context, requestCode: Int) {
        cancelBroadcastAlarm(context, SalawatReceiver::class.java, requestCode)
    }
}
