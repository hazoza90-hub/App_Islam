package com.example.appislam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.ContextCompat

class AdhanReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "AdhanReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val prayerName = intent.getStringExtra("prayerName") ?: "الصلاة"
        val isReminder = intent.getBooleanExtra("isReminder", false)
        val soundName = intent.getStringExtra("soundName") ?: if (isReminder) "hayalaaslah" else "makkah"
        val localPath = intent.getStringExtra("localPath")

        val serviceIntent = Intent(context, AdhanPlaybackService::class.java).apply {
            action = AdhanPlaybackService.ACTION_PLAY
            putExtra(
                AdhanPlaybackService.EXTRA_TYPE,
                if (isReminder) AdhanPlaybackService.TYPE_REMINDER else AdhanPlaybackService.TYPE_ADHAN
            )
            putExtra(AdhanPlaybackService.EXTRA_PRAYER_NAME, prayerName)
            putExtra(AdhanPlaybackService.EXTRA_SOUND_NAME, soundName)
            putExtra(AdhanPlaybackService.EXTRA_LOCAL_PATH, localPath)
            putExtra(AdhanPlaybackService.EXTRA_IS_REMINDER, isReminder)
        }

        try {
            ContextCompat.startForegroundService(context, serviceIntent)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start AdhanPlaybackService for $prayerName", e)
        }
    }
}
