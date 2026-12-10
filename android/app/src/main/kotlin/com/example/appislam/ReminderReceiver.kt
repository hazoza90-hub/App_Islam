package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayerName = intent.getStringExtra("prayerName") ?: "الصلاة"
        val soundName = intent.getStringExtra("soundName") ?: "hayalaaslah"
        val localPath = intent.getStringExtra("localPath")

        AdhanPlaybackService.startFromReceiver(
            context = context,
            playbackType = AdhanPlaybackService.TYPE_REMINDER,
            prayerName = prayerName,
            soundName = soundName,
            localPath = localPath,
            isReminder = true
        )
    }
}
