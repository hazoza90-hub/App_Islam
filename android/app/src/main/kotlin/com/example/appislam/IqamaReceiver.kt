package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class IqamaReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayerName = intent.getStringExtra("prayerName") ?: "الصلاة"
        val soundName = intent.getStringExtra("soundName") ?: "iqama1"
        val localPath = intent.getStringExtra("localPath")

        AdhanPlaybackService.startFromReceiver(
            context = context,
            playbackType = AdhanPlaybackService.TYPE_IQAMA,
            prayerName = prayerName,
            soundName = soundName,
            localPath = localPath
        )
    }
}
