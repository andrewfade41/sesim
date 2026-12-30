package com.sesim.app

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread

/**
 * 22.050 Hz, mono, 16 bit WAV kaydeder: Piper ses modeli eğitimi için doğrudan uygun format.
 */
class WavRecorder {
    companion object { const val SAMPLE_RATE = 22050 }

    @Volatile private var running = false
    private var worker: Thread? = null
    val isRecording get() = running

    @SuppressLint("MissingPermission") // izin arayüzde istenir
    fun start(target: File) {
        if (running) return
        target.parentFile?.mkdirs()
        val minBuf = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val rec = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION, // otomatik kazanç/işleme en az olan kaynak
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minBuf, SAMPLE_RATE),
        )
        check(rec.state == AudioRecord.STATE_INITIALIZED) { "Mikrofon açılamadı" }
        running = true
        val tmp = File(target.path + ".part")
        worker = thread(name = "wav-kayit") {
            var dataBytes = 0L
            FileOutputStream(tmp).use { out ->
                out.write(ByteArray(44)) // başlık sonra yazılır
                val buf = ByteArray(4096)
                rec.startRecording()
                while (running) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n > 0) { out.write(buf, 0, n); dataBytes += n }
                }
                rec.stop()
                rec.release()
            }
            RandomAccessFile(tmp, "rw").use { it.seek(0); it.write(wavHeader(dataBytes)) }
            target.delete()
            tmp.renameTo(target)
        }
    }

    /** Kaydı bitirir ve dosya tamamen yazılana kadar bekler. */
    fun stop() {
        running = false
        worker?.join()
        worker = null
    }

    private fun wavHeader(dataBytes: Long): ByteArray {
        val byteRate = SAMPLE_RATE * 2
        return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt((36 + dataBytes).toInt()); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(1)
            putInt(SAMPLE_RATE); putInt(byteRate); putShort(2); putShort(16)
            put("data".toByteArray()); putInt(dataBytes.toInt())
        }.array()
    }
}

/** Kayıtlı dosyaları çalar; aynı anda tek ses. */
class ClipPlayer {
    private var player: MediaPlayer? = null

    fun play(file: File, onDone: () -> Unit = {}) {
        stop()
        player = MediaPlayer().apply {
            setDataSource(file.absolutePath)
            setOnCompletionListener { stop(); onDone() }
            prepare()
            start()
        }
    }

    fun stop() {
        player?.let { runCatching { it.stop() }; it.release() }
        player = null
    }
}
