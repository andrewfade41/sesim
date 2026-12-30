package com.sesim.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsVitsModelConfig
import java.io.File

/**
 * Piper (VITS) Türkçe ses modelini sherpa-onnx ile cihaz üzerinde çalıştırır.
 * İnternet gerekmez. Üretilen ses, cümle cümle hoparlöre akıtılır.
 */
class TtsEngine {
    private var tts: OfflineTts? = null
    @Volatile private var stopRequested = false
    @Volatile private var track: AudioTrack? = null

    val isLoaded get() = tts != null

    /** [modelDir] içinde bir .onnx ve tokens.txt, [espeakDir] içinde espeak-ng-data olmalı. */
    @Synchronized
    fun load(modelDir: File, espeakDir: File) {
        release()
        val onnx = modelDir.listFiles()?.firstOrNull { it.name.endsWith(".onnx") }
            ?: error("Model klasöründe .onnx dosyası yok")
        val tokens = File(modelDir, "tokens.txt")
        require(tokens.isFile) { "Model klasöründe tokens.txt yok" }
        val vits = OfflineTtsVitsModelConfig(
            model = onnx.absolutePath,
            tokens = tokens.absolutePath,
            dataDir = espeakDir.absolutePath,
        )
        val config = OfflineTtsConfig(
            model = OfflineTtsModelConfig(vits = vits, numThreads = 2, debug = false, provider = "cpu"),
            maxNumSentences = 1,
        )
        tts = OfflineTts(assetManager = null, config = config)
    }

    /** Metni konuşur; bitene ya da [stop] çağrılana kadar bloklar. Arka plan iş parçacığında çağırın. */
    fun speak(text: String, speed: Float) {
        val engine = tts ?: return
        stopRequested = false
        val rate = engine.sampleRate()
        val minBuf = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        val at = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                    .setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(maxOf(minBuf, rate * 4 / 2))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        track = at
        var written = 0L
        val started = System.currentTimeMillis()
        val r = TimeStretch.ratio(speed)
        try {
            at.play()
            engine.generateWithCallback(text, 0, TimeStretch.modelSpeed(speed), ChunkCallback { raw ->
                if (stopRequested) {
                    0
                } else {
                    val samples = TimeStretch.apply(raw, r, rate)
                    at.write(samples, 0, samples.size, AudioTrack.WRITE_BLOCKING)
                    written += samples.size
                    1
                }
            })
            android.util.Log.i("Sesim", "Üretildi: $written örnek (${written * 1000 / rate} ms ses), ${System.currentTimeMillis() - started} ms'de")
            // Kısa sesler ("Evet", "Hayır") arabelleği dolduramaz ve AudioTrack hiç çalmaya başlamaz.
            // Sona arabellek boyu kadar sessizlik ekleyerek çalmayı başlatırız.
            if (!stopRequested && written > 0) {
                val pad = FloatArray(maxOf(at.bufferSizeInFrames, rate / 4))
                at.write(pad, 0, pad.size, AudioTrack.WRITE_BLOCKING)
            }
            // Arabellekte kalan sesin çalınmasını bekle (takılırsa en fazla ses süresi + 2 sn)
            val deadline = System.currentTimeMillis() + written * 1000 / rate + 2000
            while (!stopRequested && at.playbackHeadPosition < written && System.currentTimeMillis() < deadline) Thread.sleep(20)
        } finally {
            runCatching { at.stop() }
            at.release()
            track = null
        }
    }

    /** Metni seslendirip 16 bit WAV dosyasına yazar (çalmadan). Arka plan iş parçacığında çağırın. */
    fun synthesizeToWav(text: String, speed: Float, out: File) {
        val engine = tts ?: error("Ses henüz hazır değil")
        val buf = java.io.ByteArrayOutputStream()
        val r = TimeStretch.ratio(speed)
        engine.generateWithCallback(text, 0, TimeStretch.modelSpeed(speed), ChunkCallback { raw ->
            val samples = TimeStretch.apply(raw, r, engine.sampleRate())
            val bb = java.nio.ByteBuffer.allocate(samples.size * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            for (s in samples) bb.putShort((s.coerceIn(-1f, 1f) * 32767f).toInt().toShort())
            buf.write(bb.array())
            1
        })
        writeWav16(out, buf.toByteArray(), engine.sampleRate())
    }

    fun stop() {
        stopRequested = true
        track?.let { runCatching { it.pause(); it.flush() } }
    }

    @Synchronized
    fun release() {
        tts?.release()
        tts = null
    }
}

/**
 * sherpa-onnx, geri çağrıyı JNI ile `invoke([F)Ljava/lang/Integer;` imzasıyla arar.
 * Kotlin 2 lambda'ları (invokedynamic) bu imzayı üretmediği için açık bir sınıf gerekir.
 */
private class ChunkCallback(private val onChunk: (FloatArray) -> Int) : (FloatArray) -> Int {
    override fun invoke(samples: FloatArray): Int = onChunk(samples)
}
