package com.sesim.app

import android.content.Context
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** Kendi sesinden kaydedilmiş, olduğu gibi çalınan ifade. */
data class Clip(val file: String, val label: String)

/** Basit kalıcı depolama: hazır cümleler, kayıtlar, ayarlar. */
class Store(private val ctx: Context) {
    private val prefs = ctx.getSharedPreferences("sesim", Context.MODE_PRIVATE)

    val clipDir: File get() = File(ctx.filesDir, "kayitlarim").apply { mkdirs() }
    /** Ses bankası, telefon yedeğine ve USB ile erişime açık uygulama klasöründe. */
    val bankDir: File get() = File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "ses_bankasi/wavs").apply { mkdirs() }

    var speed: Float
        get() = prefs.getFloat("hiz", 1.0f)
        set(v) = prefs.edit().putFloat("hiz", v).apply()

    /** "acik" (varsayılan), "koyu" ya da "sistem". */
    var appearance: String
        get() = prefs.getString("gorunum", "acik") ?: "acik"
        set(v) = prefs.edit().putString("gorunum", v).apply()

    var bankIndex: Int
        get() = prefs.getInt("banka_sira", 0)
        set(v) = prefs.edit().putInt("banka_sira", v).apply()

    var useClone: Boolean
        get() = prefs.getBoolean("klon_kullan", false)
        set(v) = prefs.edit().putBoolean("klon_kullan", v).apply()

    var clonePack: String?
        get() = prefs.getString("klon_paket", null)
        set(v) = prefs.edit().putString("klon_paket", v).apply()

    /** MaskGIT adım sayısı: 32 = varsayılan kalite, 16 = daha hızlı. */
    var cloneSteps: Int
        get() = prefs.getInt("klon_adim", 16)
        set(v) = prefs.edit().putInt("klon_adim", v).apply()

    var activeModel: String?
        get() = prefs.getString("aktif_model", null)
        set(v) = prefs.edit().putString("aktif_model", v).apply()

    /** İlk açılıştaki tanıtım turu gösterildi mi? */
    var tourSeen: Boolean
        get() = prefs.getBoolean("tur_goruldu", false)
        set(v) = prefs.edit().putBoolean("tur_goruldu", v).apply()

    /** İçe aktarılan modellerin kullanıcı tarafından verilen adları: klasör -> ad */
    fun modelNames(): Map<String, String> {
        val o = JSONObject(prefs.getString("model_adlari", "{}") ?: "{}")
        return o.keys().asSequence().associateWith { o.getString(it) }
    }

    fun setModelName(folder: String, name: String?) {
        val o = JSONObject(prefs.getString("model_adlari", "{}") ?: "{}")
        if (name == null) o.remove(folder) else o.put(folder, name)
        prefs.edit().putString("model_adlari", o.toString()).apply()
    }

    fun phrases(): List<String> {
        val raw = prefs.getString("cumleler", null) ?: return DEFAULT_PHRASES
        val arr = JSONArray(raw)
        return List(arr.length()) { arr.getString(it) }
    }

    fun savePhrases(list: List<String>) =
        prefs.edit().putString("cumleler", JSONArray(list).toString()).apply()

    fun clips(): List<Clip> {
        val arr = JSONArray(prefs.getString("kayitlar", "[]"))
        return List(arr.length()) { arr.getJSONObject(it).let { o -> Clip(o.getString("f"), o.getString("l")) } }
            .filter { File(clipDir, it.file).isFile }
    }

    fun saveClips(list: List<Clip>) = prefs.edit().putString(
        "kayitlar", JSONArray(list.map { JSONObject().put("f", it.file).put("l", it.label) }).toString()
    ).apply()

    /** Ses bankasında okunacak cümleler (assets/cumleler.txt). */
    fun bankSentences(): List<String> =
        ctx.assets.open("cumleler.txt").bufferedReader().readLines().map { it.trim() }.filter { it.isNotEmpty() }

    fun bankFile(index: Int) = File(bankDir, "cumle_%04d.wav".format(index + 1))

    /**
     * Ses bankasını ve kayıtları eğitime hazır bir zip olarak paketler (LJSpeech/Piper biçimi):
     *   wavs/cumle_0001.wav ...   metadata.csv  ->  cumle_0001|Cümle metni
     *   kayitlarim/kayit_N.wav    kayitlarim.csv ->  dosya|etiket
     */
    fun exportZip(includeClips: Boolean = true): File {
        val outDir = File(ctx.cacheDir, "paylasim").apply { mkdirs() }
        val zip = File(outDir, "ses_bankasi.zip")
        val sentences = bankSentences()
        ZipOutputStream(FileOutputStream(zip)).use { z ->
            val meta = StringBuilder()
            sentences.forEachIndexed { i, s ->
                val f = bankFile(i)
                if (f.isFile) {
                    z.putNextEntry(ZipEntry("wavs/${f.name}")); f.inputStream().use { it.copyTo(z) }; z.closeEntry()
                    meta.append(f.nameWithoutExtension).append('|').append(s).append('\n')
                }
            }
            z.putNextEntry(ZipEntry("metadata.csv")); z.write(meta.toString().toByteArray()); z.closeEntry()
            if (!includeClips) return@use
            val clipMeta = StringBuilder()
            clips().forEach { c ->
                val f = File(clipDir, c.file)
                z.putNextEntry(ZipEntry("kayitlarim/${c.file}")); f.inputStream().use { it.copyTo(z) }; z.closeEntry()
                clipMeta.append(c.file).append('|').append(c.label).append('\n')
            }
            z.putNextEntry(ZipEntry("kayitlarim.csv")); z.write(clipMeta.toString().toByteArray()); z.closeEntry()
        }
        return zip
    }

    companion object {
        val DEFAULT_PHRASES = listOf(
            "Evet", "Hayır", "Teşekkür ederim", "Lütfen bekle",
            "Su istiyorum", "Acıktım", "Ağrım var", "Üşüyorum",
            "Sıcakladım", "Yoruldum, dinlenmek istiyorum", "Tuvalete gitmem gerekiyor",
            "Beni çevirir misin?", "Doktoru çağırır mısın?", "İyiyim, merak etme",
            "Şimdi değil, sonra", "Seni seviyorum",
        )
    }
}

/**
 * Ses modelleri: uygulamayla gelen Türkçe ses + kullanıcının içe aktardığı kendi modeli (.zip).
 * Hepsi filesDir/modeller altında durur.
 */
class Models(private val ctx: Context) {
    private val root get() = File(ctx.filesDir, "modeller").apply { mkdirs() }
    val defaultDir get() = File(root, "varsayilan")
    val defaultEspeak get() = File(defaultDir, "espeak-ng-data")

    /** İlk açılışta gömülü modeli assets'ten diske kopyalar (yaklaşık 80 MB, birkaç saniye). */
    fun ensureDefault() {
        val marker = File(defaultDir, ".tamam")
        if (marker.isFile) return
        defaultDir.deleteRecursively()
        copyAssets("model", defaultDir)
        marker.createNewFile()
    }

    private fun copyAssets(path: String, dest: File) {
        val children = ctx.assets.list(path).orEmpty()
        if (children.isEmpty()) {
            dest.parentFile?.mkdirs()
            ctx.assets.open(path).use { input -> dest.outputStream().use { input.copyTo(it) } }
        } else {
            dest.mkdirs()
            children.forEach { copyAssets("$path/$it", File(dest, it)) }
        }
    }

    /** Etkin modelin klasörü ve espeak verisi. */
    fun resolve(active: String?): Pair<File, File> {
        val dir = active?.let { File(root, it) }?.takeIf { it.isDirectory } ?: defaultDir
        val espeak = File(dir, "espeak-ng-data").takeIf { it.isDirectory } ?: defaultEspeak
        return dir to espeak
    }

    /** İçe aktarılmış modellerin klasör adları (eskiden yeniye). */
    fun customFolders(): List<String> =
        root.listFiles().orEmpty().filter { it.isDirectory && it.name.startsWith("ozel_") && !it.name.endsWith(".acilan") }
            .map { it.name }.sorted()

    fun delete(folder: String) { if (folder.startsWith("ozel_")) File(root, folder).deleteRecursively() }

    /**
     * Zip içinden model içe aktarır. Zip'te bir .onnx ve tokens.txt bulunmalı
     * (sherpa-onnx biçimi; README'deki dönüştürme adımına bakın). Klasör adını döner.
     */
    fun import(uri: Uri): String {
        val name = "ozel_" + System.currentTimeMillis()
        val tmp = File(root, "$name.acilan")
        tmp.deleteRecursively(); tmp.mkdirs()
        val canonicalRoot = tmp.canonicalPath + File.separator
        ctx.contentResolver.openInputStream(uri).use { input ->
            ZipInputStream(input ?: error("Dosya açılamadı")).use { z ->
                generateSequence { z.nextEntry }.forEach { e ->
                    val out = File(tmp, e.name)
                    require(out.canonicalPath.startsWith(canonicalRoot)) { "Geçersiz zip" }
                    if (e.isDirectory) out.mkdirs() else { out.parentFile?.mkdirs(); out.outputStream().use { z.copyTo(it) } }
                }
            }
        }
        val onnx = tmp.walkTopDown().firstOrNull { it.isFile && it.name.endsWith(".onnx") }
        val modelDir = onnx?.parentFile
        if (modelDir == null || !File(modelDir, "tokens.txt").isFile) {
            tmp.deleteRecursively()
            error("Zip içinde .onnx ve tokens.txt bulunamadı")
        }
        val dest = File(root, name)
        if (!modelDir.renameTo(dest)) modelDir.copyRecursively(dest, overwrite = true)
        tmp.deleteRecursively()
        return name
    }
}
