package com.sesim.app

import android.annotation.SuppressLint
import android.content.Context
import android.provider.Settings
import java.security.MessageDigest
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL

/**
 * Ses bankasını eğitim sunucusuna (sunucu/worker) gönderir, durumu sorar ve hazır modeli indirir.
 * Yükleme 8 MB'lık parçalarla yapılır; bağlantı koparsa yalnızca eksik parçalar yeniden gönderilir.
 * İş kimliği telefonda saklanır: uygulama kapanıp açılsa da iş takip edilir.
 */
class VoiceTraining(ctx: Context) {
    private val prefs = ctx.getSharedPreferences("egitim", Context.MODE_PRIVATE)

    /**
     * Cihazın eğitim hakkı için anonim kimliği: ANDROID_ID'nin SHA-256 özeti (uygulama silinip kurulsa da aynı kalır).
     * Ham kimlik telefondan çıkmaz; sunucu bu özeti bir kez daha gizli anahtarla karıştırıp saklar.
     */
    @SuppressLint("HardwareIds")
    private val deviceHash: String = run {
        val id = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ANDROID_ID)
            ?: prefs.getString("yedek_kimlik", null) ?: java.util.UUID.randomUUID().toString().also { prefs.edit().putString("yedek_kimlik", it).apply() }
        sha256Hex("sesim-cihaz:$id".toByteArray())
    }

    data class Rights(val limit: Int, val used: Int, val left: Int, val code: String)

    data class Status(
        val id: String,
        val state: String,          // yukleniyor | sirada | egitiliyor | hazir | hata
        val progress: Float,
        val message: String,
        val minutesLeft: Int?,
        val modelBytes: Long?,
        val uploadedParts: List<Int> = emptyList(),
        val partCount: Int = 0,
        val partSize: Long = 0,
    )

    class NotFound : Exception("İş sunucuda bulunamadı")

    /** Sunucu adresi; yalnızca hata ayıklama sürümünde "sunucu" ayarıyla değiştirilebilir (yerel deneme için). */
    private val server: String =
        (if (BuildConfig.DEBUG) prefs.getString("sunucu", null) else null) ?: SERVER

    var jobId: String?
        get() = prefs.getString("is", null)
        set(v) { prefs.edit().apply { if (v == null) remove("is") else putString("is", v) }.apply() }

    /** Yeni iş açar. */
    fun rights(): Rights = JSONObject(request("GET", "/v1/haklar")).let {
        Rights(it.getInt("limit"), it.getInt("kullanilan"), it.getInt("kalan"), it.getString("kod"))
    }

    fun create(zipSize: Long, sentences: Int, version: String, fingerprint: String): String {
        val body = JSONObject().put("boyut", zipSize).put("cumle", sentences).put("platform", "android").put("surum", version)
            .put("parmakizi", fingerprint)
        val r = request("POST", "/v1/isler", body.toString().toByteArray(), "application/json")
        return JSONObject(r).getString("id").also { jobId = it }
    }

    fun status(id: String): Status = parse(JSONObject(request("GET", "/v1/isler/$id")))

    /** Eksik parçaları yükler ve eğitimi başlatır. [onProgress] 0..1 */
    fun upload(id: String, zip: File, onProgress: (Float) -> Unit, cancelled: () -> Boolean) {
        val s = status(id)
        if (s.state != "yukleniyor") return
        val done = s.uploadedParts.toMutableSet()
        RandomAccessFile(zip, "r").use { f ->
            for (n in 1..s.partCount) {
                if (cancelled()) throw InterruptedException()
                if (n !in done) {
                    val start = (n - 1) * s.partSize
                    val len = minOf(s.partSize, zip.length() - start).toInt()
                    val buf = ByteArray(len)
                    f.seek(start); f.readFully(buf)
                    retry(3) { request("PUT", "/v1/isler/$id/parca/$n", buf, "application/octet-stream") }
                    done += n
                }
                onProgress(done.size.toFloat() / s.partCount)
            }
        }
        retry(3) { request("POST", "/v1/isler/$id/tamamla", ByteArray(0), "application/json") }
    }

    /** Hata veren eğitimi sunucudaki kayıtlarla yeniden başlatır. */
    fun retry(id: String): Status = parse(JSONObject(request("POST", "/v1/isler/$id/yeniden", ByteArray(0), "application/json")))

    /** Hazır modeli [dest] dosyasına indirir. */
    fun download(id: String, dest: File, onProgress: (Float) -> Unit) {
        val c = open("GET", "/v1/isler/$id/model")
        try {
            check(c.responseCode == 200) { error(c) }
            val total = c.contentLengthLong.takeIf { it > 0 } ?: 1L
            var got = 0L
            dest.outputStream().use { out ->
                c.inputStream.use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val k = input.read(buf); if (k < 0) break
                        out.write(buf, 0, k); got += k; onProgress(got.toFloat() / total)
                    }
                }
            }
        } finally { c.disconnect() }
    }

    /** Sunucudaki her şeyi siler (kayıtlar ve model). */
    fun delete(id: String) {
        runCatching { request("DELETE", "/v1/isler/$id") }
            .onFailure { if (it !is NotFound) throw it }
        if (jobId == id) jobId = null
    }

    // ---------- HTTP ----------

    private fun open(method: String, path: String): HttpURLConnection =
        (URL(server + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 20_000; readTimeout = 120_000
            setRequestProperty("accept", "application/json")
            setRequestProperty("x-sesim-cihaz", deviceHash)
        }

    private fun request(method: String, path: String, body: ByteArray? = null, type: String? = null): String {
        val c = open(method, path)
        try {
            if (body != null) {
                c.doOutput = true
                type?.let { c.setRequestProperty("content-type", it) }
                c.setFixedLengthStreamingMode(body.size)
                c.outputStream.use { it.write(body) }
            }
            val code = c.responseCode
            if (code == 404) throw NotFound()
            if (code !in 200..299) error(error(c))
            return c.inputStream.bufferedReader().readText()
        } finally { c.disconnect() }
    }

    private fun error(c: HttpURLConnection): String {
        val text = runCatching { c.errorStream?.bufferedReader()?.readText().orEmpty() }.getOrDefault("")
        return runCatching { JSONObject(text).getString("hata") }.getOrNull() ?: "Sunucu hatası (${c.responseCode})"
    }

    private fun <T> retry(times: Int, block: () -> T): T {
        var last: Throwable? = null
        repeat(times) { attempt ->
            try { return block() } catch (e: NotFound) { throw e } catch (e: Exception) {
                last = e; Thread.sleep(2_000L * (attempt + 1))
            }
        }
        throw last!!
    }

    private fun parse(o: JSONObject) = Status(
        id = o.getString("id"),
        state = o.getString("durum"),
        progress = o.optDouble("ilerleme", 0.0).toFloat(),
        message = o.optString("mesaj"),
        minutesLeft = if (o.isNull("kalanDakika")) null else o.optInt("kalanDakika"),
        modelBytes = if (o.isNull("modelBoyutu")) null else o.optLong("modelBoyutu"),
        uploadedParts = o.optJSONArray("yuklenenParcalar")?.let { a -> (0 until a.length()).map { a.getInt(it) } } ?: emptyList(),
        partCount = o.optInt("parcaSayisi"),
        partSize = o.optLong("parcaBoyutu"),
    )

    companion object {
        const val SERVER = "https://egitim.boralabs.app"

        fun sha256Hex(b: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

        /** Ses bankası kayıtlarının parmak izi: aynı kayıtlarla ikinci kez eğitim yapılmasın diye. */
        fun fingerprint(files: List<File>): String {
            val md = MessageDigest.getInstance("SHA-256")
            files.sortedBy { it.name }.forEach { f ->
                md.update(f.name.toByteArray())
                val inner = MessageDigest.getInstance("SHA-256")
                f.inputStream().use { input -> val buf = ByteArray(64 * 1024); while (true) { val n = input.read(buf); if (n < 0) break; inner.update(buf, 0, n) } }
                md.update(inner.digest())
            }
            return md.digest().joinToString("") { "%02x".format(it) }
        }
    }
}
