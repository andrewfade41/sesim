package com.sesim.app

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.Executors

class AppViewModel(app: Application) : AndroidViewModel(app) {
    val store = Store(app)
    private val models = Models(app)
    private val tts = TtsEngine()
    private val recorder = WavRecorder()
    private val player = ClipPlayer()
    val clone = CloneEngine(app)
    /** Model yükleme ve konuşma tek bir iş parçacığında, sırayla çalışır. */
    private val ttsThread = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    /** Klon üretimi ayrı iş parçacığında: uzun sürer, standart ses onu beklemez. */
    private val cloneThread = Executors.newSingleThreadExecutor().asCoroutineDispatcher()

    var status by mutableStateOf("Ses hazırlanıyor…")
        private set
    var ready by mutableStateOf(false)
        private set
    var speaking by mutableStateOf(false)
        private set
    var recording by mutableStateOf(false)
        private set
    var speed by mutableStateOf(store.speed)
    var appearance by mutableStateOf(store.appearance)
        private set
    var modelLabel by mutableStateOf("")
        private set
    /** Kısa süreli bildirim (hata vb.). Arayüz gösterince temizler. */
    var message by mutableStateOf<String?>(null)

    /** İçe aktarılmış ses modelleri: (klasör, ad) */
    val customModels = mutableStateListOf<Pair<String, String>>()
    var activeModel by mutableStateOf(store.activeModel)
        private set

    /** Ad verilmeyi bekleyen kayıt (Kayıtlarım) ve konuşmadan çıkarılan öneri. */
    var clipToName by mutableStateOf<Clip?>(null)
        private set
    var clipNameSuggestion by mutableStateOf<String?>(null)
        private set

    val phrases = mutableStateListOf<String>().apply { addAll(store.phrases()) }
    val clips = mutableStateListOf<Clip>().apply { addAll(store.clips()) }

    val sentences: List<String> = store.bankSentences()
    var bankIndex by mutableIntStateOf(store.bankIndex.coerceIn(0, (sentences.size - 1).coerceAtLeast(0)))
        private set
    /** Ses bankasında kayıt değiştiğinde arayüzü yenilemek için sayaç. */
    var bankVersion by mutableIntStateOf(0)
        private set

    // ---------- Ses klonlama durumu ----------
    val cloneSupported = OmniVoice.available
    var clonePack by mutableStateOf(store.clonePack?.let { n -> ClonePack.entries.firstOrNull { it.name == n } } ?: clone.recommendedPack())
        private set
    var cloneDownloaded by mutableStateOf(clonePack.let { clone.isDownloaded(it) })
        private set
    var downloadProgress by mutableStateOf<Float?>(null)
        private set
    private var downloadCancel = false
    var cloneBusy by mutableStateOf<String?>(null)
        private set
    var hasCloneVoice by mutableStateOf(clone.hasVoice())
        private set
    var useClone by mutableStateOf(store.useClone && clone.hasVoice())
        private set
    var cloneSteps by mutableIntStateOf(store.cloneSteps)
        private set
    val ramGb = clone.totalRamGb()
    /** Klon sesle hazırlanmakta olan (kullanıcının beklediği) metin. */
    var cloneWaiting by mutableStateOf<String?>(null)
        private set
    @Volatile private var playWhenReady = true
    /** Hazır cümlelerin arka planda klon sesle hazırlanması: (biten, toplam) */
    var pregenProgress by mutableStateOf<Pair<Int, Int>?>(null)
        private set
    @Volatile private var pregenStop = false
    /** Son hazırlanan cümlenin kaç saniye sürdüğü (ilerlemeyi göstermek için). */
    var pregenLastSec by mutableStateOf<Int?>(null)
        private set
    /** Önbellek değişince arayüzü yenilemek için sayaç. */
    var cacheVersion by mutableIntStateOf(0)
        private set

    init { refreshModels(); loadModel() }

    private fun refreshModels() {
        val names = store.modelNames()
        customModels.clear()
        models.customFolders().forEachIndexed { i, f -> customModels.add(f to (names[f] ?: "Özel ses ${i + 1}")) }
        if (store.activeModel != null && customModels.none { it.first == store.activeModel }) store.activeModel = null
        activeModel = store.activeModel
    }

    private fun currentLabel(): String =
        customModels.firstOrNull { it.first == store.activeModel }?.second ?: "Varsayılan Türkçe ses (Fahrettin)"

    private fun loadModel() {
        ready = false
        status = "Ses hazırlanıyor…"
        viewModelScope.launch(ttsThread) {
            try {
                models.ensureDefault()
                val (dir, espeak) = models.resolve(store.activeModel)
                tts.load(dir, espeak)
                withContext(Dispatchers.Main) {
                    modelLabel = currentLabel()
                    status = "Hazır"
                    ready = true
                }
            } catch (e: Throwable) {
                withContext(Dispatchers.Main) { status = "Ses yüklenemedi: ${e.message}" }
            }
        }
    }

    // ---------- Konuşma ----------

    fun speak(text: String) {
        val t = text.trim()
        if (t.isEmpty() || !ready) return
        stopAll()
        if (useClone && hasCloneVoice && cloneDownloaded) speakClone(t) else speakStandard(t)
    }

    private fun speakStandard(t: String) {
        speaking = true
        viewModelScope.launch(ttsThread) {
            try { tts.speak(t, speed) } catch (e: Throwable) {
                withContext(Dispatchers.Main) { message = e.message }
            } finally { withContext(Dispatchers.Main) { speaking = false } }
        }
    }

    private fun playFile(f: File) {
        speaking = true
        runCatching { player.play(f) { speaking = false } }.onFailure { speaking = false; message = it.message }
    }

    /** Önbellekte varsa anında çalar; yoksa üretir (uzun sürer), bitince çalar ve saklar. */
    private fun speakClone(t: String) {
        clone.cachedFile(t, cloneSteps)?.let { playFile(it); return }
        cloneWaiting = t
        playWhenReady = true
        speaking = true
        val steps = cloneSteps
        viewModelScope.launch(cloneThread) {
            val r = runCatching { ensureCloneLoaded(); clone.synthesizeToFile(t, steps) { false } }
            withContext(Dispatchers.Main) {
                cacheVersion++
                val wanted = cloneWaiting == t && playWhenReady
                if (cloneWaiting == t) cloneWaiting = null
                r.onFailure { message = it.message; if (wanted) speaking = false }
                r.getOrNull()?.let { f -> if (wanted) playFile(f) }
            }
        }
    }

    /** Klon hazırlanırken beklemeden standart sesle söyler; klon kaydı yine de tamamlanıp saklanır. */
    fun speakWaitingNow() {
        val t = cloneWaiting ?: return
        playWhenReady = false
        cloneWaiting = null
        stopAll()
        speakStandard(t)
    }

    private suspend fun ensureCloneLoaded() {
        if (clone.isLoaded) return
        withContext(Dispatchers.Main) { cloneBusy = "Klon ses yükleniyor…" }
        try { clone.load(clonePack) } finally { withContext(Dispatchers.Main) { cloneBusy = null } }
    }

    fun isCloneCached(text: String): Boolean {
        @Suppress("UNUSED_VARIABLE") val v = cacheVersion  // önbellek değişince yeniden hesapla
        return useClone && hasCloneVoice && clone.cachedFile(text, cloneSteps) != null
    }

    /** Hazır cümleleri arka planda klon sesle hazırlar; kullanıcı istekleri araya girebilir. */
    fun pregenPhrases() {
        if (pregenProgress != null || !(hasCloneVoice && cloneDownloaded)) return
        pregenStop = false
        val list = phrases.toList()
        val steps = cloneSteps
        pregenProgress = 0 to list.size
        viewModelScope.launch(cloneThread) {
            runCatching { ensureCloneLoaded() }.onFailure { withContext(Dispatchers.Main) { message = it.message; pregenProgress = null }; return@launch }
            var done = 0
            withContext(Dispatchers.Main) { pregenLastSec = null }
            for (p in list) {
                if (pregenStop) break
                val t0 = System.currentTimeMillis()
                val wasCached = clone.cachedFile(p, steps) != null
                runCatching { clone.synthesizeToFile(p, steps) { pregenStop } }
                    .onFailure { android.util.Log.w("Sesim", "Klon hazırlanamadı: $p", it) }
                val sec = ((System.currentTimeMillis() - t0) / 1000).toInt()
                done++
                withContext(Dispatchers.Main) {
                    if (pregenProgress != null) pregenProgress = done to list.size
                    if (!wasCached) pregenLastSec = sec
                    cacheVersion++
                }
                kotlinx.coroutines.yield()  // bekleyen kullanıcı isteği varsa önce o çalışsın
            }
            withContext(Dispatchers.Main) { pregenProgress = null }
        }
    }

    fun stopPregen() { pregenStop = true }

    fun stopAll() {
        tts.stop()
        player.stop()
        if (cloneWaiting != null) { playWhenReady = false; cloneWaiting = null }
        speaking = false
    }

    /**
     * Yazılan metnin sesini WAV dosyası olarak hazırlar (indirmek / paylaşmak için).
     * Klon ses açıksa ve bu cümle klonla hazırlanmışsa onu kullanır; değilse standart ses.
     */
    suspend fun renderSpeech(text: String): File {
        val t = text.trim()
        require(t.isNotEmpty()) { "Önce bir şey yaz" }
        val dir = File(getApplication<Application>().cacheDir, "paylasim").apply { mkdirs() }
        val slug = t.take(30).replace(Regex("[^\\p{L}\\p{N}]+"), "_").trim('_').ifEmpty { "ses" }
        val out = File(dir, "Sesim_$slug.wav")
        val cached = if (useClone && hasCloneVoice) clone.cachedFile(t, cloneSteps) else null
        return withContext(ttsThread) {
            if (cached != null) cached.copyTo(out, overwrite = true) else tts.synthesizeToWav(t, speed, out)
            out
        }
    }

    fun updateSpeed(v: Float) { speed = v; store.speed = v }
    fun updateAppearance(v: String) { appearance = v; store.appearance = v }

    // ---------- Hazır cümleler ----------

    fun addPhrase(text: String) {
        val t = text.trim()
        if (t.isEmpty() || t in phrases) return
        phrases.add(0, t); store.savePhrases(phrases)
        if (useClone && hasCloneVoice && cloneDownloaded) {
            val steps = cloneSteps
            viewModelScope.launch(cloneThread) {
                runCatching { ensureCloneLoaded(); clone.synthesizeToFile(t, steps) { false } }
                withContext(Dispatchers.Main) { cacheVersion++ }
            }
        }
    }

    fun removePhrase(text: String) { phrases.remove(text); store.savePhrases(phrases) }

    fun movePhraseUp(text: String) {
        val i = phrases.indexOf(text)
        if (i > 0) { phrases.removeAt(i); phrases.add(i - 1, text); store.savePhrases(phrases) }
    }

    // ---------- Kayıtlarım (kendi sesi) ----------

    private var pendingClip: File? = null

    fun startClip() {
        stopAll()
        val f = File(store.clipDir, "kayit_${System.currentTimeMillis()}.wav")
        runCatching { recorder.start(f) }.onSuccess { pendingClip = f; recording = true }
            .onFailure { message = "Kayıt başlatılamadı: ${it.message}" }
    }

    fun finishClip(label: String) {
        recorder.stop(); recording = false
        val f = pendingClip ?: return
        pendingClip = null
        val c = Clip(f.name, label.trim().ifEmpty { "Kayıt ${clips.size + 1}" })
        clips.add(0, c)
        store.saveClips(clips)
        // Ad yazılmadıysa: ad sor; telefon destekliyorsa konuşmanın ilk iki kelimesini öner (cihaz üzerinde).
        if (label.isBlank()) {
            clipToName = c
            clipNameSuggestion = null
            ClipTranscriber.transcribe(getApplication(), f) { words ->
                if (clipToName == c && words != null) clipNameSuggestion = words
            }
        }
    }

    fun askClipName(c: Clip) { clipToName = c; clipNameSuggestion = null }

    fun renameClip(c: Clip, name: String) {
        val n = name.trim()
        clipToName = null; clipNameSuggestion = null
        if (n.isEmpty()) return
        val i = clips.indexOfFirst { it.file == c.file }
        if (i >= 0) { clips[i] = c.copy(label = n); store.saveClips(clips) }
    }

    fun dismissClipName() { clipToName = null; clipNameSuggestion = null }

    fun playClip(c: Clip) { stopAll(); runCatching { player.play(File(store.clipDir, c.file)) } }

    fun removeClip(c: Clip) { File(store.clipDir, c.file).delete(); clips.remove(c); store.saveClips(clips) }

    // ---------- Ses bankası ----------

    fun bankDone(i: Int) = store.bankFile(i).isFile
    /** Ses bankası kayıtlarının toplam boyutu (gönderim boyutu tahmini). */
    fun bankBytes(): Long = sentences.indices.sumOf { store.bankFile(it).let { f -> if (f.isFile) f.length() else 0L } }

    fun bankDoneCount() = sentences.indices.count { store.bankFile(it).isFile }

    fun goBank(i: Int) {
        if (sentences.isEmpty()) return
        bankIndex = i.coerceIn(0, sentences.size - 1); store.bankIndex = bankIndex
    }

    fun nextUnrecorded() {
        val next = (1..sentences.size).map { (bankIndex + it) % sentences.size }.firstOrNull { !bankDone(it) }
        if (next != null) goBank(next)
    }

    fun startBank() {
        stopAll()
        runCatching { recorder.start(store.bankFile(bankIndex)) }.onSuccess { recording = true }
            .onFailure { message = "Kayıt başlatılamadı: ${it.message}" }
    }

    fun finishBank() { recorder.stop(); recording = false; bankVersion++ }

    fun playBank() { stopAll(); runCatching { player.play(store.bankFile(bankIndex)) } }

    fun deleteBank() { store.bankFile(bankIndex).delete(); bankVersion++ }

    suspend fun exportZip(includeClips: Boolean = true): File = withContext(Dispatchers.IO) { store.exportZip(includeClips) }

    // ---------- Sunucuda ses eğitimi ----------

    private val training = VoiceTraining(app)

    /** İsteğe bağlı destek alımları; değişince arayüz [supportVersion] ile yenilenir. */
    var supportVersion by mutableIntStateOf(0)
        private set
    val support = Support(app) { viewModelScope.launch(Dispatchers.Main) { supportVersion++ } }
    /** Sunucudaki eğitim işinin son bilinen durumu (iş yoksa null). */
    var trainStatus by mutableStateOf<VoiceTraining.Status?>(null)
        private set
    /** "upload" | "download" | null */
    var trainBusy by mutableStateOf<String?>(null)
        private set
    var trainProgress by mutableStateOf(0f)
        private set
    /** Bu telefonun kalan ses oluşturma hakkı (sunucudan; bilinmiyorsa null). */
    var trainRights by mutableStateOf<VoiceTraining.Rights?>(null)
        private set

    fun refreshRights() {
        viewModelScope.launch(Dispatchers.IO) {
            runCatching { training.rights() }.onSuccess { r -> withContext(Dispatchers.Main) { trainRights = r } }
        }
    }
    @Volatile private var trainCancel = false
    /** Yarım kalan yüklemenin aynı baytlarla sürmesi için gönderilen zip saklanır. */
    private val pendingZip get() = File(getApplication<Application>().filesDir, "egitim_gonderim.zip")

    init { refreshTraining(); refreshRights() }

    fun refreshTraining() {
        val id = training.jobId ?: run { trainStatus = null; return }
        viewModelScope.launch(Dispatchers.IO) {
            val r = runCatching { training.status(id) }
            withContext(Dispatchers.Main) {
                r.onSuccess { trainStatus = it }
                    .onFailure { if (it is VoiceTraining.NotFound) { training.jobId = null; trainStatus = null; pendingZip.delete() } }
            }
        }
    }

    /** Ses bankasını sunucuya gönderir (yarım kalmışsa kaldığı yerden sürdürür) ve eğitimi başlatır. */
    fun sendBankToServer() {
        if (trainBusy != null) return
        trainBusy = "upload"; trainProgress = 0f; trainCancel = false
        viewModelScope.launch(Dispatchers.IO) {
            val r = runCatching {
                var id = training.jobId
                var status = id?.let { runCatching { training.status(it) }.getOrNull() }
                check(status?.state !in listOf("sirada", "egitiliyor")) { "Önceki eğitim hâlâ sürüyor" }
                if (status == null || status.state != "yukleniyor" || !pendingZip.isFile) {
                    if (status != null && status.state in listOf("hazir", "hata", "yukleniyor")) runCatching { training.delete(status.id) }
                    val zip = store.exportZip(includeClips = false)
                    zip.copyTo(pendingZip, overwrite = true); zip.delete()
                    val files = sentences.indices.map { store.bankFile(it) }.filter { it.isFile }
                    id = training.create(pendingZip.length(), bankDoneCount(), BuildConfig.VERSION_NAME, VoiceTraining.fingerprint(files))
                }
                training.upload(id!!, pendingZip, onProgress = { p -> viewModelScope.launch { trainProgress = p } }, cancelled = { trainCancel })
                pendingZip.delete()
                training.status(id)
            }
            withContext(Dispatchers.Main) {
                trainBusy = null
                refreshRights()
                r.onSuccess { trainStatus = it; message = "Kayıtların gönderildi. Sesin hazırlanıyor." }
                    .onFailure {
                        if (it !is InterruptedException) message =
                            if (it is java.io.IOException) "Gönderilemedi: bağlantı kesildi. Tekrar deneyebilirsin; kaldığı yerden sürer."
                            else it.message ?: "Gönderilemedi"
                        refreshTraining()
                    }
            }
        }
    }

    fun cancelUpload() { trainCancel = true }

    /** Hata veren eğitimi yeniden başlatır; kayıtlar sunucuda yoksa baştan gönderir. */
    fun retryTraining() {
        val id = trainStatus?.id ?: return
        if (trainBusy != null) return
        viewModelScope.launch(Dispatchers.IO) {
            val r = runCatching { training.retry(id) }
            withContext(Dispatchers.Main) {
                r.onSuccess { trainStatus = it; message = "Eğitim yeniden başlatıldı." }
                    .onFailure { sendBankToServer() }
            }
        }
    }

    /** Hazır modeli indirir, kurar, etkin ses yapar ve sunucudaki kopyayı siler. */
    fun installTrainedVoice() {
        val id = trainStatus?.id ?: return
        if (trainBusy != null) return
        trainBusy = "download"; trainProgress = 0f
        viewModelScope.launch(Dispatchers.IO) {
            val f = File(getApplication<Application>().cacheDir, "sesim_modeli.zip")
            val r = runCatching {
                training.download(id, f) { p -> viewModelScope.launch { trainProgress = p } }
                models.import(Uri.fromFile(f))
            }
            f.delete()
            withContext(Dispatchers.Main) {
                trainBusy = null
                r.onSuccess { folder ->
                    val name = suggestModelName()
                    store.setModelName(folder, name)
                    store.activeModel = folder; activeModel = folder
                    refreshModels(); loadModel()
                    message = "\"$name\" kuruldu ve seçildi. Ayarlar'dan değiştirebilirsin."
                    trainStatus = null
                    viewModelScope.launch(Dispatchers.IO) { runCatching { training.delete(id) } }
                }.onFailure { message = "İndirilemedi: ${it.message ?: "bağlantı hatası"}. Tekrar dene." }
            }
        }
    }

    /** Sunucudaki işi ve tüm kopyaları siler. */
    fun deleteTraining() {
        val id = training.jobId ?: return
        trainCancel = true
        viewModelScope.launch(Dispatchers.IO) {
            val r = runCatching { training.delete(id) }
            withContext(Dispatchers.Main) {
                refreshRights()
                r.onSuccess { trainStatus = null; pendingZip.delete(); message = "Sunucudaki kayıtların silindi." }
                    .onFailure { message = "Silinemedi: ${it.message ?: "bağlantı hatası"}" }
            }
        }
    }

    // ---------- Model ----------

    fun importModel(uri: Uri, name: String) {
        status = "Model içe aktarılıyor…"; ready = false
        viewModelScope.launch(Dispatchers.IO) {
            val result = runCatching { models.import(uri) }
            withContext(Dispatchers.Main) {
                result.onSuccess {
                    store.setModelName(it, name.trim().ifEmpty { "Benim sesim" })
                    store.activeModel = it
                    refreshModels()
                    message = "\"${name.trim().ifEmpty { "Benim sesim" }}\" yüklendi"
                    loadModel()
                }.onFailure { message = "İçe aktarılamadı: ${it.message}"; loadModel() }
            }
        }
    }

    fun suggestModelName(): String {
        val base = "Benim sesim"
        val used = customModels.map { it.second }.toSet()
        if (base !in used) return base
        return (2..99).map { "$base $it" }.first { it !in used }
    }

    fun selectModel(folder: String?) {
        if (folder == store.activeModel) return
        store.activeModel = folder; activeModel = folder; loadModel()
    }

    fun renameModel(folder: String, name: String) {
        val n = name.trim(); if (n.isEmpty()) return
        store.setModelName(folder, n); refreshModels()
        if (folder == store.activeModel) modelLabel = currentLabel()
    }

    fun deleteModel(folder: String) {
        val wasActive = folder == store.activeModel
        if (wasActive) store.activeModel = null
        viewModelScope.launch(ttsThread) {
            if (wasActive) tts.release()
            models.delete(folder)
            withContext(Dispatchers.Main) {
                store.setModelName(folder, null)
                refreshModels()
                if (wasActive) loadModel()
            }
        }
    }

    fun useDefaultModel() = selectModel(null)

    // ---------- Tanıtım ----------
    var tourSeen: Boolean
        get() = store.tourSeen
        set(v) { store.tourSeen = v }

    // ---------- Ses klonlama ----------

    fun selectPack(p: ClonePack) {
        if (downloadProgress != null) return
        clonePack = p; store.clonePack = p.name; cloneDownloaded = clone.isDownloaded(p)
        viewModelScope.launch(cloneThread) { clone.unload() }
    }

    fun downloadPack() {
        if (downloadProgress != null) return
        downloadCancel = false
        downloadProgress = 0f
        val p = clonePack
        viewModelScope.launch(Dispatchers.IO) {
            val r = runCatching {
                var last = 0L
                clone.download(p, { f ->
                    val now = System.currentTimeMillis()
                    if (now - last > 250 || f >= 1f) { last = now; viewModelScope.launch(Dispatchers.Main) { if (downloadProgress != null) downloadProgress = f } }
                }, { downloadCancel })
            }
            withContext(Dispatchers.Main) {
                downloadProgress = null
                cloneDownloaded = clone.isDownloaded(p)
                r.onFailure { message = "İndirme başarısız: ${it.message}" }
                if (cloneDownloaded) message = "Klon modeli hazır"
            }
        }
    }

    fun cancelDownload() { downloadCancel = true }

    fun deletePack() {
        val p = clonePack
        viewModelScope.launch(cloneThread) {
            clone.deletePack(p)
            withContext(Dispatchers.Main) { cloneDownloaded = false; toggleClone(false) }
        }
    }

    val refWav get() = File(store.clipDir.parentFile, "klon_referans.wav")

    fun startRefRecording() {
        stopAll()
        runCatching { recorder.start(refWav) }.onSuccess { recording = true }
            .onFailure { message = "Kayıt başlatılamadı: ${it.message}" }
    }

    fun finishRefRecording() { recorder.stop(); recording = false }

    fun playRef() { stopAll(); runCatching { player.play(refWav) } }

    /** Referans kaydından klon sesi oluşturur (gerekirse modeli yükler). */
    fun createCloneVoice(text: String) {
        if (cloneBusy != null) return
        cloneBusy = "Model yükleniyor…"
        viewModelScope.launch(cloneThread) {
            val r = runCatching {
                clone.load(clonePack)
                withContext(Dispatchers.Main) { cloneBusy = "Ses işleniyor…" }
                clone.createVoice(refWav, text)
            }
            withContext(Dispatchers.Main) {
                cloneBusy = null
                hasCloneVoice = clone.hasVoice()
                cacheVersion++
                r.onSuccess {
                    toggleClone(true)
                    message = "Klon ses hazır! Hazır cümleler arka planda bu sesle hazırlanıyor."
                    pregenPhrases()
                }
                    .onFailure { message = it.message }
            }
        }
    }

    fun deleteCloneVoice() {
        stopPregen()
        viewModelScope.launch(cloneThread) { clone.deleteVoice(); withContext(Dispatchers.Main) { hasCloneVoice = false; toggleClone(false); cacheVersion++ } }
    }

    fun toggleClone(v: Boolean) { useClone = v && hasCloneVoice; store.useClone = useClone }

    fun updateCloneSteps(v: Int) { cloneSteps = v; store.cloneSteps = v; cacheVersion++ }

    override fun onCleared() {
        stopAll()
        if (recorder.isRecording) recorder.stop()
        pregenStop = true
        tts.release()
        ttsThread.close()
        // Sürmekte olan klon üretimi bitince modeli bırak
        cloneThread.executor.execute { clone.unload() }
        cloneThread.close()
    }
}
