package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.ContextCompat

class IqamaReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "IqamaReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val prayerName = intent.getStringExtra("prayerName") ?: "الصلاة"
        val soundName = intent.getStringExtra("soundName") ?: "iqama1"
        val localPath = intent.getStringExtra("localPath")

        val serviceIntent = Intent(context, AdhanPlaybackService::class.java).apply {
            action = AdhanPlaybackService.ACTION_PLAY
            putExtra(AdhanPlaybackService.EXTRA_TYPE, AdhanPlaybackService.TYPE_IQAMA)
            putExtra(AdhanPlaybackService.EXTRA_PRAYER_NAME, prayerName)
            putExtra(AdhanPlaybackService.EXTRA_SOUND_NAME, soundName)
            putExtra(AdhanPlaybackService.EXTRA_LOCAL_PATH, localPath)
        }

        try {
            ContextCompat.startForegroundService(context, serviceIntent)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start AdhanPlaybackService for iqama $prayerName", e)
        }
    }
}
