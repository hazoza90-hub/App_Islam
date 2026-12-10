package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class AdhanReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayerName = intent.getStringExtra("prayerName") ?: "الصلاة"
        val isReminder = intent.getBooleanExtra("isReminder", false)
        val soundName = intent.getStringExtra("soundName") ?: if (isReminder) "hayalaaslah" else "makkah"
        val localPath = intent.getStringExtra("localPath")

        AdhanPlaybackService.startFromReceiver(
            context = context,
            playbackType = if (isReminder) AdhanPlaybackService.TYPE_REMINDER else AdhanPlaybackService.TYPE_ADHAN,
            prayerName = prayerName,
            soundName = soundName,
            localPath = localPath,
            isReminder = isReminder
        )
    }
}
