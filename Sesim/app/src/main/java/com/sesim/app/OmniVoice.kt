package com.sesim.app

import android.app.ActivityManager
import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

/** omnivoice.cpp JNI köprüsü (native/sesim_omni.cpp). */
object OmniVoice {
    /** İşlemci dotprod + fp16 destekliyorsa (2018 sonrası hemen her telefon) hızlı sürüm yüklenir. */
    val fastVariant: Boolean = runCatching {
        val features = File("/proc/cpuinfo").readLines().firstOrNull { it.startsWith("Features") }.orEmpty().split(' ', '\t')
        "asimddp" in features && "asimdhp" in features
    }.getOrDefault(false)

    /** 32 bit telefonlarda kütüphane yoktur; klonlama devre dışı kalır. */
    val available: Boolean =
        (fastVariant && runCatching { System.loadLibrary("sesim_omni_dp") }.isSuccess) ||
            runCatching { System.loadLibrary("sesim_omni") }.isSuccess

    @JvmStatic external fun nativeLoad(model: String, codec: String): Long
    @JvmStatic external fun nativeFree(ctx: Long)
    @JvmStatic external fun nativeLastError(): String
    @JvmStatic external fun nativeExtractRef(ctx: Long, audio24k: FloatArray): IntArray?
    @JvmStatic external fun nativeSynthesize(
        ctx: Long, text: String, lang: String, refText: String, refCodes: IntArray, steps: Int, sink: ChunkSink,
    ): Int

    /** Native taraf: üretim sırasında isCancelled() sorar, bitince sesi onChunk() ile verir. */
    interface ChunkSink {
        fun onChunk(samples: FloatArray): Boolean
        fun isCancelled(): Boolean
    }

    const val SAMPLE_RATE = 24000
}

/** İndirilebilir model paketleri (Hugging Face: Serveurperso/OmniVoice-GGUF, sabit sürüm). */
enum class ClonePack(val title: String, val model: RemoteFile, val codec: RemoteFile, val minRamGb: Int) {
    Hafif(
        "Hafif (~660 MB)",
        RemoteFile("omnivoice-base-Q4_K_M.gguf", 407485216, "4836ba5affcb83c04d08b3e96b6e48ac839947ee3864188739807b68e0e159c6"),
        RemoteFile("omnivoice-tokenizer-Q4_K_M.gguf", 252474112, "988fc32bc699bce361c44e9af8383be9811960441f293eb5ab4ec6bf6386378d"),
        4,
    ),
    Kaliteli(
        "Yüksek kalite (~1,4 GB)",
        RemoteFile("omnivoice-base-Q8_0.gguf", 656395008, "2882d887921798aea13d45236556bdf8012842ab6f8cd2690943eead6289f298"),
        RemoteFile("omnivoice-tokenizer-F32.gguf", 734300704, "83820c6316da023076af7c1d06de5e38dcd09ae9f42203675bf8b3bd9a58e330"),
        8,
    );

    val totalBytes get() = model.size + codec.size
}

data class RemoteFile(val name: String, val size: Long, val sha256: String) {
    val url get() = "https://huggingface.co/Serveurperso/OmniVoice-GGUF/resolve/$REVISION/$name"
    companion object { const val REVISION = "361609388ae572a820d085185bbbe2a2aac4b30e" }
}

/**
 * Ses klonlama: model indirme, ses referansı çıkarma ve klon sesle konuşma.
 * Bütün işlemler tek bir arka plan iş parçacığından çağrılmalıdır (ov_last_error iş parçacığına özeldir).
 */
class CloneEngine(private val ctx: Context) {
    private val dir get() = File(ctx.filesDir, "klon").apply { mkdirs() }
    private val refFile get() = File(dir, "ses.json")
    private var handle = 0L
    private var loadedPack: ClonePack? = null

    fun totalRamGb(): Double {
        val mi = ActivityManager.MemoryInfo()
        (ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(mi)
        return mi.totalMem / 1e9
    }

    fun recommendedPack() = if (totalRamGb() >= 7.0) ClonePack.Kaliteli else ClonePack.Hafif

    private fun file(f: RemoteFile) = File(dir, f.name)
    fun isDownloaded(p: ClonePack) = file(p.model).length() == p.model.size && file(p.codec).length() == p.codec.size &&
        File(dir, "${p.name}.dogrulandi").isFile

    fun deletePack(p: ClonePack) {
        if (loadedPack == p) unload()
        listOf(p.model, p.codec).forEach { file(it).delete(); File(dir, it.name + ".part").delete() }
        File(dir, "${p.name}.dogrulandi").delete()
    }

    /**
     * Paketi indirir (yarıda kalırsa kaldığı yerden devam eder) ve SHA-256 ile doğrular.
     * [progress] 0..1 arası; [cancelled] true dönerse durur.
     */
    fun download(p: ClonePack, progress: (Float) -> Unit, cancelled: () -> Boolean) {
        var doneBefore = 0L
        for (rf in listOf(p.model, p.codec)) {
            val target = file(rf)
            if (target.length() != rf.size) {
                val part = File(dir, rf.name + ".part")
                var have = part.length().coerceAtMost(rf.size)
                val conn = URL(rf.url).openConnection() as HttpURLConnection
                conn.connectTimeout = 20000; conn.readTimeout = 30000; conn.instanceFollowRedirects = true
                if (have > 0) conn.setRequestProperty("Range", "bytes=$have-")
                val code = conn.responseCode
                if (code == 200) have = 0 else if (code != 206) error("Sunucu hatası: $code")
                conn.inputStream.use { input ->
                    FileOutputStream(part, have > 0).use { out ->
                        val buf = ByteArray(256 * 1024)
                        while (true) {
                            if (cancelled()) return
                            val n = input.read(buf); if (n < 0) break
                            out.write(buf, 0, n); have += n
                            progress((doneBefore + have).toFloat() / p.totalBytes)
                        }
                    }
                }
                conn.disconnect()
                check(part.length() == rf.size) { "İndirme eksik kaldı, tekrar deneyin" }
                part.renameTo(target)
            }
            doneBefore += rf.size
        }
        progress(1f)
        // Doğrulama: bozuk dosya modeli çökertebilir
        for (rf in listOf(p.model, p.codec)) {
            if (cancelled()) return
            if (sha256(file(rf)) != rf.sha256) { file(rf).delete(); error("${rf.name} doğrulanamadı, tekrar indirin") }
        }
        File(dir, "${p.name}.dogrulandi").createNewFile()
    }

    private fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().buffered(1 shl 20).use { s -> val b = ByteArray(1 shl 20); while (true) { val n = s.read(b); if (n < 0) break; md.update(b, 0, n) } }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /** Modeli belleğe yükler (birkaç saniye-dakika sürebilir). */
    fun load(p: ClonePack) {
        if (loadedPack == p && handle != 0L) return
        unload()
        check(OmniVoice.available) { "Bu telefonda ses klonlama desteklenmiyor (64 bit gerekli)" }
        check(isDownloaded(p)) { "Model indirilmemiş" }
        val t0 = System.currentTimeMillis()
        handle = OmniVoice.nativeLoad(file(p.model).absolutePath, file(p.codec).absolutePath)
        check(handle != 0L) { "Model yüklenemedi: ${OmniVoice.nativeLastError()}" }
        loadedPack = p
        Log.i("Sesim", "OmniVoice yüklendi (${p.name}, ${if (OmniVoice.fastVariant) "dotprod" else "temel"}) ${System.currentTimeMillis() - t0} ms")
    }

    fun unload() {
        if (handle != 0L) OmniVoice.nativeFree(handle)
        handle = 0L; loadedPack = null
    }

    val isLoaded get() = handle != 0L

    // ---------- Ses referansı ----------

    fun hasVoice() = refFile.isFile

    /** Referans kaydından ses kodlarını çıkarır ve saklar. [wav] 16 bit mono WAV. */
    fun createVoice(wav: File, text: String) {
        check(handle != 0L) { "Model yüklü değil" }
        val audio = readWavAs24k(wav)
        require(audio.size > OmniVoice.SAMPLE_RATE * 3) { "Kayıt çok kısa (en az 3 saniye)" }
        val codes = OmniVoice.nativeExtractRef(handle, audio)
            ?: error("Ses işlenemedi: ${OmniVoice.nativeLastError()}")
        clearCache()  // yeni ses: eski klon kayıtları geçersiz
        refFile.writeText(JSONObject().put("metin", text.trim()).put("kodlar", codes.joinToString(",")).toString())
    }

    fun deleteVoice() { refFile.delete(); clearCache() }

    private fun loadVoice(): Pair<String, IntArray> {
        val o = JSONObject(refFile.readText())
        return o.getString("metin") to o.getString("kodlar").split(',').map { it.toInt() }.toIntArray()
    }

    // ---------- Önbellek: üretilen her cümle saklanır, tekrar söylenince anında çalar ----------

    private val cacheDir get() = File(dir, "onbellek").apply { mkdirs() }

    fun clearCache() { cacheDir.deleteRecursively() }

    private fun key(text: String, steps: Int): String {
        val voice = if (refFile.isFile) refFile.length().toString() + ":" + refFile.lastModified() else "-"
        val md = MessageDigest.getInstance("SHA-1").digest("$voice|$steps|${text.trim()}".toByteArray())
        return md.joinToString("") { "%02x".format(it) }
    }

    fun cachedFile(text: String, steps: Int): File? = File(cacheDir, key(text, steps) + ".wav").takeIf { it.isFile }

    /**
     * Klon sesle konuşmayı üretir ve önbelleğe WAV olarak yazar (uzun sürebilir: telefona göre 20–90 sn).
     * İptal yalnızca uzun metinlerde parçalar arasında işler.
     */
    fun synthesizeToFile(text: String, steps: Int, cancelled: () -> Boolean): File? {
        cachedFile(text, steps)?.let { return it }
        check(handle != 0L) { "Model yüklü değil" }
        val (refText, codes) = loadVoice()
        val pcm = java.io.ByteArrayOutputStream()
        val t0 = System.currentTimeMillis()
        val status = OmniVoice.nativeSynthesize(handle, text.trim(), "tr", refText, codes, steps, object : OmniVoice.ChunkSink {
            override fun isCancelled() = cancelled()
            override fun onChunk(samples: FloatArray): Boolean {
                val buf = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
                samples.forEach { buf.putShort((it.coerceIn(-1f, 1f) * 32767).toInt().toShort()) }
                pcm.write(buf.array())
                return true
            }
        })
        Log.i("Sesim", "Klon: durum=$status, ${pcm.size() / 48} ms ses, ${System.currentTimeMillis() - t0} ms'de üretildi")
        if (status != 0) {
            if (cancelled()) return null
            error("Ses üretilemedi: ${OmniVoice.nativeLastError()}")
        }
        val out = File(cacheDir, key(text, steps) + ".wav")
        val tmp = File(cacheDir, out.name + ".tmp")
        writeWav16(tmp, pcm.toByteArray(), OmniVoice.SAMPLE_RATE)
        tmp.renameTo(out)
        // Hata ayıklama sürümünde son çıktıyı test için cache/son_klon.wav olarak da sakla
        if ((ctx.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) out.copyTo(File(ctx.cacheDir, "son_klon.wav"), true)
        return out
    }
}

/** 16 bit PCM mono WAV'ı okur ve 24 kHz float'a (doğrusal ara değerleme) çevirir. */
fun readWavAs24k(f: File): FloatArray {
    RandomAccessFile(f, "r").use { raf ->
        val header = ByteArray(44); raf.readFully(header)
        val bb = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val srcRate = bb.getInt(24)
        val data = ByteArray((raf.length() - 44).toInt()); raf.readFully(data)
        val pcm = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val src = FloatArray(pcm.remaining()) { pcm.get(it) / 32768f }
        if (srcRate == OmniVoice.SAMPLE_RATE) return src
        val outLen = (src.size.toLong() * OmniVoice.SAMPLE_RATE / srcRate).toInt()
        val ratio = srcRate.toDouble() / OmniVoice.SAMPLE_RATE
        return FloatArray(outLen) { i ->
            val pos = i * ratio; val j = pos.toInt(); val frac = (pos - j).toFloat()
            val a = src[j.coerceAtMost(src.size - 1)]; val b = src[(j + 1).coerceAtMost(src.size - 1)]
            a + (b - a) * frac
        }
    }
}

internal fun writeWav16(f: File, pcm: ByteArray, rate: Int) {
    val h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
        put("RIFF".toByteArray()); putInt(36 + pcm.size); put("WAVE".toByteArray())
        put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(1); putInt(rate); putInt(rate * 2); putShort(2); putShort(16)
        put("data".toByteArray()); putInt(pcm.size)
    }.array()
    f.outputStream().use { it.write(h); it.write(pcm) }
}
