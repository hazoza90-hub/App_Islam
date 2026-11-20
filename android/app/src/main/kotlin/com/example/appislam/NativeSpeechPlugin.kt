package com.example.appislam

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile

class NativeSpeechPlugin(
    private val activity: Activity,
    private val channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val SPEECH_REQUEST_CODE = 9999
    }

    private val TAG = "NativeSpeech"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var intentLaunched = false
    private var isRecording = false
    private var audioRecord: AudioRecord? = null
    private var recordingThread: Thread? = null
    private var recordingFile: File? = null
    private var recordingSeconds = 0

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                val available = true
                if (ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        100
                    )
                }
                result.success(available)
            }
            "startRecording" -> {
                startRecording()
                result.success(null)
            }
            "stopRecording" -> {
                val path = stopRecording()
                result.success(path)
            }
            "cancelRecording" -> {
                cancelRecording()
                result.success(null)
            }
            "startListening" -> {
                val locale = call.argument<String>("locale") ?: "ar-SA"
                startWithIntent(locale)
                result.success(null)
            }
            "stopListening" -> {
                cancelRecording()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun startRecording() {
        if (isRecording) return

        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            mainHandler.post {
                channel.invokeMethod("onError", "يجب منح إذن الميكروفون")
            }
            return
        }

        try {
            val sampleRate = 16000
            val channelConfig = AudioFormat.CHANNEL_IN_MONO
            val audioFormat = AudioFormat.ENCODING_PCM_16BIT
            val bufferSize = AudioRecord.getMinBufferSize(sampleRate, channelConfig, audioFormat)

            audioRecord = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                sampleRate,
                channelConfig,
                audioFormat,
                bufferSize * 2
            )

            recordingFile = File(activity.cacheDir, "recitation_${System.currentTimeMillis()}.wav")

            isRecording = true
            recordingSeconds = 0
            audioRecord?.startRecording()

            Log.d(TAG, "🎤 بدأ التسجيل: ${recordingFile?.absolutePath}")

            mainHandler.post {
                channel.invokeMethod("onListeningStarted", null)
            }

            val timerRunnable = object : Runnable {
                override fun run() {
                    if (isRecording) {
                        recordingSeconds++
                        mainHandler.post {
                            channel.invokeMethod("onRecordingTime", recordingSeconds)
                        }
                        mainHandler.postDelayed(this, 1000L)
                    }
                }
            }
            mainHandler.postDelayed(timerRunnable, 1000L)

            recordingThread = Thread {
                writeWavFile(bufferSize)
            }
            recordingThread?.start()
        } catch (e: Exception) {
            Log.e(TAG, "❌ خطأ التسجيل: ${e.message}")
            isRecording = false
            mainHandler.post {
                channel.invokeMethod("onError", "فشل بدء التسجيل: ${e.message}")
            }
        }
    }

    private fun writeWavFile(bufferSize: Int) {
        val file = recordingFile ?: return
        try {
            val fos = FileOutputStream(file)
            val header = ByteArray(44)
            fos.write(header)

            val buffer = ByteArray(bufferSize)
            var totalBytes = 0L

            while (isRecording) {
                val read = audioRecord?.read(buffer, 0, bufferSize) ?: -1
                if (read > 0) {
                    fos.write(buffer, 0, read)
                    totalBytes += read
                }
            }

            fos.close()
            updateWavHeader(file, totalBytes)
            Log.d(TAG, "✅ تم حفظ التسجيل: ${totalBytes / 1024} KB")
        } catch (e: Exception) {
            Log.e(TAG, "❌ خطأ الكتابة: ${e.message}")
        }
    }

    private fun updateWavHeader(file: File, dataSize: Long) {
        try {
            val raf = RandomAccessFile(file, "rw")
            val sampleRate = 16000
            val channels = 1
            val bitsPerSample = 16
            val byteRate = sampleRate * channels * bitsPerSample / 8
            val blockAlign = channels * bitsPerSample / 8
            val totalSize = 36 + dataSize

            raf.seek(0L)
            raf.writeBytes("RIFF")
            raf.write(intToByteArray(totalSize.toInt()))
            raf.writeBytes("WAVE")
            raf.writeBytes("fmt ")
            raf.write(intToByteArray(16))
            raf.write(shortToByteArray(1))
            raf.write(shortToByteArray(channels))
            raf.write(intToByteArray(sampleRate))
            raf.write(intToByteArray(byteRate))
            raf.write(shortToByteArray(blockAlign))
            raf.write(shortToByteArray(bitsPerSample))
            raf.writeBytes("data")
            raf.write(intToByteArray(dataSize.toInt()))
            raf.close()
        } catch (e: Exception) {
            Log.e(TAG, "❌ خطأ WAV header: ${e.message}")
        }
    }

    private fun intToByteArray(value: Int): ByteArray {
        return byteArrayOf(
            (value and 0xFF).toByte(),
            ((value shr 8) and 0xFF).toByte(),
            ((value shr 16) and 0xFF).toByte(),
            ((value shr 24) and 0xFF).toByte()
        )
    }

    private fun shortToByteArray(value: Int): ByteArray {
        return byteArrayOf(
            (value and 0xFF).toByte(),
            ((value shr 8) and 0xFF).toByte()
        )
    }

    private fun stopRecording(): String? {
        if (!isRecording) return null
        return try {
            isRecording = false
            audioRecord?.stop()
            audioRecord?.release()
            audioRecord = null

            recordingThread?.join(2000L)
            recordingThread = null

            Log.d(TAG, "⏹️ توقف التسجيل")
            mainHandler.post {
                channel.invokeMethod("onListeningStopped", null)
            }
            recordingFile?.absolutePath
        } catch (e: Exception) {
            Log.e(TAG, "❌ خطأ الإيقاف: ${e.message}")
            null
        }
    }

    private fun cancelRecording() {
        try {
            isRecording = false
            audioRecord?.stop()
            audioRecord?.release()
            audioRecord = null
            recordingThread?.join(1000L)
            recordingThread = null
            recordingFile?.delete()
            recordingFile = null
        } catch (_: Exception) {
        }
        mainHandler.post {
            channel.invokeMethod("onListeningStopped", null)
        }
    }

    private fun startWithIntent(locale: String) {
        if (intentLaunched) return
        intentLaunched = true
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_PROMPT, "اقرأ...")
        }
        try {
            activity.startActivityForResult(intent, SPEECH_REQUEST_CODE)
        } catch (e: Exception) {
            intentLaunched = false
            channel.invokeMethod("onError", "تعذر فتح خدمة الكلام")
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SPEECH_REQUEST_CODE) return false
        intentLaunched = false
        if (resultCode == Activity.RESULT_OK && data != null) {
            val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            val text = matches?.firstOrNull() ?: ""
            if (text.isNotEmpty()) {
                channel.invokeMethod("onResult", text)
            }
        }
        channel.invokeMethod("onListeningStopped", null)
        return true
    }

    fun dispose() {
        cancelRecording()
    }
}
