package com.example.appislam

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import java.io.File
import java.util.Locale

class AdhanPlaybackService : Service() {
    companion object {
        private const val TAG = "AdhanPlaybackService"

        const val ACTION_PLAY = "com.example.appislam.action.PLAY_ADHAN_AUDIO"
        const val ACTION_STOP = "com.example.appislam.action.STOP_ADHAN_AUDIO"

        const val EXTRA_TYPE = "playbackType"
        const val TYPE_ADHAN = "adhan"
        const val TYPE_REMINDER = "reminder"
        const val TYPE_IQAMA = "iqama"

        const val EXTRA_PRAYER_NAME = "prayerName"
        const val EXTRA_SOUND_NAME = "soundName"
        const val EXTRA_LOCAL_PATH = "localPath"
        const val EXTRA_IS_REMINDER = "isReminder"

        const val CHANNEL_ADHAN = "adhan_native_channel_v2"
        const val CHANNEL_REMINDER = "reminder_channel_v2"
        const val CHANNEL_IQAMA = "iqama_channel_v2"

        private const val LEGACY_CHANNEL_ADHAN = "adhan_native_channel"
        private const val LEGACY_CHANNEL_REMINDER = "reminder_channel"
        private const val LEGACY_CHANNEL_IQAMA = "iqama_channel"

        const val FOREGROUND_NOTIFICATION_ID = 41001

        fun ensureNotificationChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return

            // Delete legacy channels that may still carry a default notification sound
            listOf(
                LEGACY_CHANNEL_ADHAN,
                LEGACY_CHANNEL_REMINDER,
                LEGACY_CHANNEL_IQAMA
            ).forEach { legacyId ->
                try {
                    if (manager.getNotificationChannel(legacyId) != null) {
                        manager.deleteNotificationChannel(legacyId)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed deleting legacy channel $legacyId", e)
                }
            }

            val channels = listOf(
                NotificationChannel(
                    CHANNEL_ADHAN,
                    "الأذان",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "تنبيهات الأذان"
                    setSound(null, null)
                    setBypassDnd(true)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                },
                NotificationChannel(
                    CHANNEL_REMINDER,
                    "التنبيه القبلي للصلاة",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "تنبيه قبل موعد الأذان بدقائق"
                    setSound(null, null)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                },
                NotificationChannel(
                    CHANNEL_IQAMA,
                    "الإقامة",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "تنبيه إقامة الصلاة"
                    setSound(null, null)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
            )
            channels.forEach { manager.createNotificationChannel(it) }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, AdhanPlaybackService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "Error stopping AdhanPlaybackService", e)
            }
            try {
                NotificationManagerCompat.from(context).cancel(FOREGROUND_NOTIFICATION_ID)
            } catch (e: Exception) {
                Log.w(TAG, "Error cancelling foreground notification", e)
            }
        }
    }

    private var mediaPlayer: MediaPlayer? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var audioManager: AudioManager? = null
    private var focusRequest: AudioFocusRequest? = null

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        if (focusChange == AudioManager.AUDIOFOCUS_LOSS ||
            focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
        ) {
            stopPlaybackAndSelf()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureNotificationChannels(this)
        val fgsType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        } else {
            0
        }

        if (intent == null || intent.action == ACTION_STOP) {
            val stopNotification = NotificationCompat.Builder(this, CHANNEL_ADHAN)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()
            try {
                ServiceCompat.startForeground(this, FOREGROUND_NOTIFICATION_ID, stopNotification, fgsType)
            } catch (e: Exception) {
                Log.w(TAG, "startForeground skipped on stop/null intent", e)
            }
            stopPlaybackAndSelf()
            return START_NOT_STICKY
        }

        val playbackType = intent.getStringExtra(EXTRA_TYPE) ?: run {
            if (intent.getBooleanExtra(EXTRA_IS_REMINDER, false)) TYPE_REMINDER else TYPE_ADHAN
        }
        val prayerName = intent.getStringExtra(EXTRA_PRAYER_NAME) ?: "الصلاة"
        val defaultSound = when (playbackType) {
            TYPE_IQAMA -> "iqama1"
            TYPE_REMINDER -> "hayalaaslah"
            else -> "makkah"
        }
        val soundName = intent.getStringExtra(EXTRA_SOUND_NAME)?.takeIf { it.isNotBlank() } ?: defaultSound
        val localPath = intent.getStringExtra(EXTRA_LOCAL_PATH)

        val notification = buildNotification(playbackType, prayerName)
        try {
            ServiceCompat.startForeground(this, FOREGROUND_NOTIFICATION_ID, notification, fgsType)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start foreground service for $playbackType ($prayerName)", e)
            try {
                NotificationManagerCompat.from(this).notify(FOREGROUND_NOTIFICATION_ID, notification)
            } catch (se: SecurityException) {
                Log.e(TAG, "Fallback notification permission denied", se)
            }
            releasePlaybackResources()
            stopSelf()
            return START_NOT_STICKY
        }

        releasePlaybackResources()
        acquireWakeLock()
        requestAlarmAudioFocus()

        val started = startAudioPlayback(playbackType, soundName, localPath)
        if (!started) {
            Log.e(TAG, "Failed to start audio playback for $playbackType ($prayerName)")
            stopPlaybackAndSelf()
        }

        return START_NOT_STICKY
    }

    private fun isArabicLocale(): Boolean {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val saved = prefs.getString("flutter.app_locale", null)?.trim()
        val lang = if (!saved.isNullOrEmpty()) saved else Locale.getDefault().language
        return lang.lowercase(Locale.ROOT).startsWith("ar")
    }

    private fun localizedPrayerName(rawName: String, isArabic: Boolean): String {
        if (isArabic) return rawName
        return when (rawName.trim()) {
            "الفجر" -> "Fajr"
            "الظهر" -> "Dhuhr"
            "العصر" -> "Asr"
            "المغرب" -> "Maghrib"
            "العشاء" -> "Isha"
            "الشروق" -> "Sunrise"
            "الصلاة" -> "Prayer"
            else -> rawName
        }
    }

    private fun buildNotification(playbackType: String, prayerName: String): Notification {
        val isArabic = isArabicLocale()
        val displayPrayer = localizedPrayerName(prayerName, isArabic)
        val channelId = when (playbackType) {
            TYPE_IQAMA -> CHANNEL_IQAMA
            TYPE_REMINDER -> CHANNEL_REMINDER
            else -> CHANNEL_ADHAN
        }
        val title = if (isArabic) {
            when (playbackType) {
                TYPE_IQAMA -> "إقامة صلاة $displayPrayer"
                TYPE_REMINDER -> "اقتربت صلاة $displayPrayer"
                else -> "حان وقت صلاة $displayPrayer"
            }
        } else {
            when (playbackType) {
                TYPE_IQAMA -> "$displayPrayer Iqama"
                TYPE_REMINDER -> "$displayPrayer prayer is approaching"
                else -> "Time for $displayPrayer prayer"
            }
        }
        val body = if (isArabic) {
            when (playbackType) {
                TYPE_IQAMA -> "قد قامت الصلاة.. قد قامت الصلاة"
                TYPE_REMINDER -> "متبقي دقائق قليلة على أذان $displayPrayer، استعد للصلاة 🕌"
                else -> "حي على الصلاة"
            }
        } else {
            when (playbackType) {
                TYPE_IQAMA -> "Prayer is about to begin"
                TYPE_REMINDER -> "Only a few minutes left until $displayPrayer Adhan. Prepare for prayer 🕌"
                else -> "Come to prayer"
            }
        }
        val category = if (playbackType == TYPE_REMINDER) {
            NotificationCompat.CATEGORY_REMINDER
        } else {
            NotificationCompat.CATEGORY_ALARM
        }
        val isOngoing = playbackType != TYPE_REMINDER

        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            this,
            FOREGROUND_NOTIFICATION_ID,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopReceiverClass = when (playbackType) {
            TYPE_IQAMA -> StopIqamaReceiver::class.java
            TYPE_REMINDER -> StopReminderReceiver::class.java
            else -> StopAdhanReceiver::class.java
        }
        val stopIntent = Intent(this, stopReceiverClass).apply {
            putExtra("notificationId", FOREGROUND_NOTIFICATION_ID)
        }
        val stopLabel = if (isArabic) {
            when (playbackType) {
                TYPE_IQAMA -> "إيقاف الإقامة"
                TYPE_REMINDER -> "إيقاف الصوت"
                else -> "إيقاف الأذان"
            }
        } else {
            when (playbackType) {
                TYPE_IQAMA -> "Stop Iqama"
                TYPE_REMINDER -> "Stop Audio"
                else -> "Stop Adhan"
            }
        }
        val stopPendingIntent = PendingIntent.getBroadcast(
            this,
            FOREGROUND_NOTIFICATION_ID + playbackType.hashCode(),
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentPendingIntent)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(category)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(isOngoing)
            .setAutoCancel(!isOngoing)
            .addAction(android.R.drawable.ic_media_pause, stopLabel, stopPendingIntent)

        if (playbackType == TYPE_REMINDER) {
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
        }

        return builder.build()
    }

    private fun startAudioPlayback(
        playbackType: String,
        soundName: String,
        localPath: String?
    ): Boolean {
        val attributes = AudioAttributes.Builder()
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .setUsage(AudioAttributes.USAGE_ALARM)
            .build()

        if (!localPath.isNullOrBlank()) {
            val file = File(localPath)
            if (file.exists() && file.length() > 0L) {
                var player: MediaPlayer? = null
                try {
                    player = MediaPlayer().apply {
                        setAudioAttributes(attributes)
                        setDataSource(localPath)
                        prepare()
                        isLooping = false
                        setOnCompletionListener { stopPlaybackAndSelf() }
                        setOnErrorListener { _, what, extra ->
                            Log.e(TAG, "MediaPlayer local error ($what, $extra)")
                            stopPlaybackAndSelf()
                            true
                        }
                        start()
                    }
                    mediaPlayer = player
                    Log.d(TAG, "Playing $playbackType from local file: $localPath")
                    return true
                } catch (e: Exception) {
                    runCatching { player?.release() }
                    Log.w(TAG, "Failed playing local file $localPath, falling back to raw", e)
                }
            }
        }

        val candidates = when (playbackType) {
            TYPE_IQAMA -> listOf(soundName, "iqama1", "makkah")
            TYPE_REMINDER -> listOf(soundName, "hayalaaslah", "makkah")
            else -> listOf(soundName, "makkah")
        }.distinct()

        for (candidate in candidates) {
            val resId = resources.getIdentifier(candidate, "raw", packageName)
            if (resId == 0) continue
            var player: MediaPlayer? = null
            try {
                player = MediaPlayer().apply {
                    setAudioAttributes(attributes)
                    resources.openRawResourceFd(resId).use { afd ->
                        setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                    }
                    prepare()
                    isLooping = false
                    setOnCompletionListener { stopPlaybackAndSelf() }
                    setOnErrorListener { _, what, extra ->
                        Log.e(TAG, "MediaPlayer raw error ($what, $extra)")
                        stopPlaybackAndSelf()
                        true
                    }
                    start()
                }
                mediaPlayer = player
                Log.d(TAG, "Playing $playbackType from raw resource: $candidate")
                return true
            } catch (e: Exception) {
                runCatching { player?.release() }
                Log.w(TAG, "Failed playing raw resource $candidate", e)
            }
        }
        return false
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "appislam:adhanPlaybackWakeLock").apply {
                setReferenceCounted(false)
                acquire(300_000L)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed acquiring WakeLock", e)
        }
    }

    private fun requestAlarmAudioFocus() {
        try {
            val manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager = manager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .build()
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
                    .setAudioAttributes(attrs)
                    .setOnAudioFocusChangeListener(audioFocusListener)
                    .build()
                focusRequest = req
                manager.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                manager.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_ALARM,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed requesting AudioFocus", e)
        }
    }

    private fun abandonAlarmAudioFocus() {
        try {
            val manager = audioManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focusRequest?.let { manager.abandonAudioFocusRequest(it) }
                focusRequest = null
            } else {
                @Suppress("DEPRECATION")
                manager.abandonAudioFocus(audioFocusListener)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed abandoning AudioFocus", e)
        }
    }

    private fun releasePlaybackResources() {
        try {
            mediaPlayer?.let {
                try {
                    if (it.isPlaying) it.stop()
                } catch (_: Exception) {}
                it.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error releasing MediaPlayer", e)
        } finally {
            mediaPlayer = null
        }

        abandonAlarmAudioFocus()

        try {
            wakeLock?.let {
                if (it.isHeld) it.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error releasing WakeLock", e)
        } finally {
            wakeLock = null
        }
    }

    private fun stopPlaybackAndSelf() {
        releasePlaybackResources()
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (e: Exception) {
            Log.w(TAG, "Error stopping foreground", e)
        }
        try {
            NotificationManagerCompat.from(this).cancel(FOREGROUND_NOTIFICATION_ID)
        } catch (_: Exception) {}
        stopSelf()
    }

    override fun onDestroy() {
        releasePlaybackResources()
        super.onDestroy()
    }
}
