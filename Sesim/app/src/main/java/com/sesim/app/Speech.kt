package com.sesim.app

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import kotlin.concurrent.thread

/**
 * Kayıtlarım'daki bir kaydın ilk iki kelimesini, ad önerisi olarak çıkarır.
 * Yalnızca telefonun **cihaz üzerindeki** konuşma tanıma özelliğiyle (Android 13+) çalışır:
 * ses hiçbir sunucuya gönderilmez. Desteklenmiyorsa ya da Türkçe paketi yoksa null döner.
 */
object ClipTranscriber {
    fun transcribe(ctx: Context, wav: File, onResult: (String?) -> Unit) {
        if (Build.VERSION.SDK_INT < 33 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx)) { onResult(null); return }
        val main = Handler(Looper.getMainLooper())
        main.post { runCatching { start(ctx, wav, main, onResult) }.onFailure { onResult(null) } }
    }

    @androidx.annotation.RequiresApi(33)
    private fun start(ctx: Context, wav: File, main: Handler, onResult: (String?) -> Unit) {
        val rec = SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
        val (read, write) = ParcelFileDescriptor.createPipe()
        var finished = false
        fun finish(text: String?) {
            if (finished) return
            finished = true
            runCatching { rec.destroy() }
            runCatching { read.close() }
            onResult(text?.let(::firstTwoWords))
        }
        // WAV başlığını (44 bayt) atlayıp ham PCM'i boruya yaz.
        thread(name = "ad-tanima") {
            runCatching {
                ParcelFileDescriptor.AutoCloseOutputStream(write).use { out ->
                    FileInputStream(wav).use { it.skip(44); it.copyTo(out) }
                }
            }
        }
        rec.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle?) =
                finish(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull())
            override fun onError(error: Int) = finish(null)
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "tr-TR")
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, read)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, WavRecorder.SAMPLE_RATE)
        }
        rec.startListening(intent)
        main.postDelayed({ finish(null) }, 15_000)
    }

    private val TR = Locale.forLanguageTag("tr-TR")

    fun firstTwoWords(text: String): String? {
        val words = text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.take(2)
        if (words.isEmpty()) return null
        return words.joinToString(" ").replaceFirstChar { it.titlecase(TR) }
    }
}
