import Foundation
import SwiftUI
import UIKit

/// Uygulamanın durumu ve iş mantığı (Android AppViewModel'in karşılığı).
@MainActor
final class AppModel: ObservableObject {
    let store = Store()
    lazy var models = Models(root: store.support)
    private let tts = TtsEngine()
    private let recorder = WavRecorder()
    private let player = ClipPlayer()
    let clone: CloneEngine
    /// Model yükleme ve konuşma tek kuyrukta sırayla çalışır.
    private let ttsQueue = DispatchQueue(label: "sesim.tts", qos: .userInitiated)
    /// Klon üretimi ayrı kuyrukta: uzun sürer, standart ses onu beklemez.
    private let cloneQueue = DispatchQueue(label: "sesim.klon", qos: .userInitiated)

    @Published private(set) var status = "Ses hazırlanıyor…"
    @Published private(set) var ready = false
    @Published private(set) var speaking = false
    @Published private(set) var recording = false
    @Published private(set) var speed: Float
    @Published private(set) var modelLabel = ""
    /// Kısa süreli bildirim (hata vb.). Arayüz gösterince temizler.
    @Published var message: String?

    @Published private(set) var customModels: [(folder: String, name: String)] = []
    @Published private(set) var activeModel: String?

    @Published private(set) var clipToName: Clip?
    @Published private(set) var clipNameSuggestion: String?

    @Published private(set) var phrases: [String]
    @Published private(set) var clips: [Clip]

    let sentences: [String]
    @Published private(set) var bankIndex: Int
    @Published private(set) var bankVersion = 0

    // Ses klonlama
    @Published private(set) var clonePack: ClonePack
    @Published private(set) var cloneDownloaded: Bool
    @Published private(set) var downloadProgress: Double?
    private let downloadCancel = Flag()
    @Published private(set) var cloneBusy: String?
    @Published private(set) var hasCloneVoice: Bool
    @Published private(set) var useClone: Bool
    @Published private(set) var cloneSteps: Int
    let ramGb: Double
    @Published private(set) var cloneWaiting: String?
    private var playWhenReady = true
    @Published private(set) var pregenProgress: (done: Int, total: Int)?
    private let pregenFlag = Flag()
    @Published private(set) var pregenLastSec: Int?
    @Published private(set) var cacheVersion = 0

    // Sunucuda ses eğitimi
    let training = VoiceTraining()
    @Published var trainStatus: TrainingStatus?
    /// "upload" | "download" | nil
    @Published var trainBusy: String?
    @Published var trainProgress: Double = 0
    @Published var trainRights: TrainingRights?
    let trainCancel = Flag()

    init() {
        clone = CloneEngine(root: store.support)
        speed = store.speed
        phrases = store.phrases()
        clips = store.clips()
        sentences = store.bankSentences
        bankIndex = min(max(store.bankIndex, 0), max(store.bankSentences.count - 1, 0))
        let pack = store.clonePack.flatMap(ClonePack.init(rawValue:)) ?? clone.recommendedPack()
        clonePack = pack
        cloneDownloaded = clone.isDownloaded(pack)
        hasCloneVoice = clone.hasVoice
        useClone = store.useClone && clone.hasVoice
        cloneSteps = store.cloneSteps
        ramGb = clone.ramGb
        activeModel = store.activeModel
        refreshModels()
        loadModel()
        refreshTraining()
        refreshRights()
    }

    // MARK: Model

    func refreshModels() {
        let names = store.modelNames()
        customModels = models.customFolders().enumerated().map { ($1, names[$1] ?? "Özel ses \($0 + 1)") }
        if let a = store.activeModel, !customModels.contains(where: { $0.folder == a }) { store.activeModel = nil }
        activeModel = store.activeModel
    }

    private func currentLabel() -> String {
        customModels.first(where: { $0.folder == store.activeModel })?.name ?? "Varsayılan Türkçe ses (Fahrettin)"
    }

    func loadModel() {
        ready = false; status = "Ses hazırlanıyor…"
        let (dir, esp) = models.resolve(store.activeModel)
        ttsQueue.async { [tts] in
            do {
                try tts.load(modelDir: dir, espeakDir: esp)
                Task { @MainActor in self.modelLabel = self.currentLabel(); self.status = "Hazır"; self.ready = true }
            } catch {
                Task { @MainActor in self.status = "Ses yüklenemedi: \(error.localizedDescription)" }
            }
        }
    }

    // MARK: Konuşma

    func speak(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, ready else { return }
        stopAll()
        if useClone && hasCloneVoice && cloneDownloaded { speakClone(t) } else { speakStandard(t) }
    }

    private func speakStandard(_ t: String) {
        speaking = true
        let sp = speed
        ttsQueue.async { [tts] in
            do { try tts.speak(t, speed: sp) } catch { Task { @MainActor in self.message = error.localizedDescription } }
            Task { @MainActor in self.speaking = false }
        }
    }

    private func playFile(_ u: URL) {
        speaking = true
        do { try player.play(u) { [weak self] in self?.speaking = false } } catch { speaking = false; message = error.localizedDescription }
    }

    /// Önbellekte varsa anında çalar; yoksa üretir, bitince çalar ve saklar.
    private func speakClone(_ t: String) {
        if let f = clone.cachedFile(t, steps: cloneSteps) { playFile(f); return }
        cloneWaiting = t; playWhenReady = true; speaking = true
        let steps = cloneSteps
        cloneQueue.async { [self] in
            let r = Result { try ensureCloneLoaded(); return try clone.synthesizeToFile(t, steps: steps) { false } }
            Task { @MainActor in
                cacheVersion += 1
                let wanted = cloneWaiting == t && playWhenReady
                if cloneWaiting == t { cloneWaiting = nil }
                switch r {
                case .failure(let e): message = e.localizedDescription; if wanted { speaking = false }
                case .success(let f): if wanted, let f { playFile(f) } else if wanted { speaking = false }
                }
            }
        }
    }

    /// Klon hazırlanırken beklemeden standart sesle söyler; klon kaydı yine de tamamlanıp saklanır.
    func speakWaitingNow() {
        guard let t = cloneWaiting else { return }
        playWhenReady = false; cloneWaiting = nil
        stopAll(); speakStandard(t)
    }

    /// Klon kuyruğunda çağrılır.
    nonisolated private func ensureCloneLoaded() throws {
        let pack = DispatchQueue.main.sync { MainActor.assumeIsolated { self.clonePack } }
        if clone.isLoaded { return }
        DispatchQueue.main.async { self.cloneBusy = "Klon ses yükleniyor…" }
        defer { DispatchQueue.main.async { self.cloneBusy = nil } }
        try clone.load(pack)
    }

    func isCloneCached(_ text: String) -> Bool {
        _ = cacheVersion
        return useClone && hasCloneVoice && clone.cachedFile(text, steps: cloneSteps) != nil
    }

    /// Hazır cümleleri arka planda klon sesle hazırlar.
    func pregenPhrases() {
        guard pregenProgress == nil, hasCloneVoice && cloneDownloaded else { return }
        pregenFlag.value = false
        let list = phrases, steps = cloneSteps, stop = pregenFlag
        pregenProgress = (0, list.count); pregenLastSec = nil
        cloneQueue.async { [self] in
            do { try ensureCloneLoaded() } catch {
                Task { @MainActor in message = error.localizedDescription; pregenProgress = nil }; return
            }
            var done = 0
            for p in list {
                if stop.value { break }
                let t0 = Date()
                let wasCached = clone.cachedFile(p, steps: steps) != nil
                do { _ = try clone.synthesizeToFile(p, steps: steps) { stop.value } } catch { NSLog("Sesim: klon hazırlanamadı: %@", p) }
                let sec = Int(Date().timeIntervalSince(t0)); done += 1
                let d = done
                DispatchQueue.main.sync {
                    if pregenProgress != nil { pregenProgress = (d, list.count) }
                    if !wasCached { pregenLastSec = sec }
                    cacheVersion += 1
                }
            }
            Task { @MainActor in pregenProgress = nil }
        }
    }

    func stopPregen() { pregenFlag.value = true }

    func stopAll() {
        tts.stop(); player.stop()
        if cloneWaiting != nil { playWhenReady = false; cloneWaiting = nil }
        speaking = false
    }

    /// Yazılan metnin sesini WAV dosyası olarak hazırlar (kaydetmek / paylaşmak için).
    func renderSpeech(_ text: String) async throws -> URL {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw SesimError("Önce bir şey yaz") }
        let slug = String(t.prefix(30)).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "_")
        let out = store.shareDir.appendingPathComponent("Sesim_\(slug.isEmpty ? "ses" : slug).wav")
        let cached = useClone && hasCloneVoice ? clone.cachedFile(t, steps: cloneSteps) : nil
        let sp = speed
        return try await withCheckedThrowingContinuation { c in
            ttsQueue.async { [tts] in
                do {
                    try? FileManager.default.removeItem(at: out)
                    if let cached { try FileManager.default.copyItem(at: cached, to: out) } else { try tts.synthesizeToWav(t, speed: sp, to: out) }
                    c.resume(returning: out)
                } catch { c.resume(throwing: error) }
            }
        }
    }

    func updateSpeed(_ v: Float) { speed = v; store.speed = v }

    // MARK: Hazır cümleler

    func addPhrase(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !phrases.contains(t) else { return }
        phrases.insert(t, at: 0); store.savePhrases(phrases)
        if useClone && hasCloneVoice && cloneDownloaded {
            let steps = cloneSteps
            cloneQueue.async { [self] in
                _ = try? { try ensureCloneLoaded(); return try clone.synthesizeToFile(t, steps: steps) { false } }()
                Task { @MainActor in cacheVersion += 1 }
            }
        }
    }

    func removePhrase(_ t: String) { phrases.removeAll { $0 == t }; store.savePhrases(phrases) }

    func movePhraseUp(_ t: String) {
        guard let i = phrases.firstIndex(of: t), i > 0 else { return }
        phrases.swapAt(i, i - 1); store.savePhrases(phrases)
    }

    // MARK: Kayıtlarım

    private var pendingClip: URL?

    func startClip() {
        stopAll()
        let f = store.clipDir.appendingPathComponent("kayit_\(Int(Date().timeIntervalSince1970 * 1000)).wav")
        do { try recorder.start(f); pendingClip = f; recording = true } catch { message = "Kayıt başlatılamadı: \(error.localizedDescription)" }
    }

    func finishClip(_ label: String) {
        recorder.stop(); recording = false
        guard let f = pendingClip else { return }
        pendingClip = nil
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = Clip(file: f.lastPathComponent, label: name.isEmpty ? "Kayıt \(clips.count + 1)" : name)
        clips.insert(c, at: 0); store.saveClips(clips)
        // Ad yazılmadıysa: ad sor; telefon destekliyorsa konuşmanın ilk iki kelimesini öner (cihaz üzerinde).
        if name.isEmpty {
            clipToName = c; clipNameSuggestion = nil
            ClipTranscriber.transcribe(f) { [weak self] words in
                guard let self, self.clipToName == c, let words else { return }
                self.clipNameSuggestion = words
            }
        }
    }

    func askClipName(_ c: Clip) { clipToName = c; clipNameSuggestion = nil }

    func renameClip(_ c: Clip, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        clipToName = nil; clipNameSuggestion = nil
        guard !n.isEmpty, let i = clips.firstIndex(where: { $0.file == c.file }) else { return }
        clips[i].label = n; store.saveClips(clips)
    }

    func dismissClipName() { clipToName = nil; clipNameSuggestion = nil }

    func playClip(_ c: Clip) { stopAll(); try? player.play(store.clipDir.appendingPathComponent(c.file)) }

    func removeClip(_ c: Clip) {
        try? FileManager.default.removeItem(at: store.clipDir.appendingPathComponent(c.file))
        clips.removeAll { $0.file == c.file }; store.saveClips(clips)
    }

    // MARK: Ses bankası

    func bankDone(_ i: Int) -> Bool { FileManager.default.fileExists(atPath: store.bankFile(i).path) }
    func bankDoneCount() -> Int { sentences.indices.filter(bankDone).count }

    func goBank(_ i: Int) {
        guard !sentences.isEmpty else { return }
        bankIndex = min(max(i, 0), sentences.count - 1); store.bankIndex = bankIndex
    }

    func nextUnrecorded() {
        let n = sentences.count
        if let next = (1...max(n, 1)).map({ (bankIndex + $0) % n }).first(where: { !bankDone($0) }) { goBank(next) }
    }

    func startBank() {
        stopAll()
        do { try recorder.start(store.bankFile(bankIndex)); recording = true } catch { message = "Kayıt başlatılamadı: \(error.localizedDescription)" }
    }

    func finishBank() { recorder.stop(); recording = false; bankVersion += 1 }
    func playBank() { stopAll(); try? player.play(store.bankFile(bankIndex)) }
    func deleteBank() { try? FileManager.default.removeItem(at: store.bankFile(bankIndex)); bankVersion += 1 }

    func exportZip(includeClips: Bool = true) async throws -> URL {
        let s = store
        return try await Task.detached { try s.exportZip(includeClips: includeClips) }.value
    }

    // MARK: Ses modeli içe aktarma

    func importModel(_ url: URL, name: String) {
        status = "Model içe aktarılıyor…"; ready = false
        let m = models
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Benim sesim" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task.detached {
            let r = Result { try m.importZip(url) }
            await MainActor.run {
                switch r {
                case .success(let folder):
                    self.store.setModelName(folder, n); self.store.activeModel = folder
                    self.refreshModels(); self.message = "\"\(n)\" yüklendi"
                case .failure(let e): self.message = "İçe aktarılamadı: \(e.localizedDescription)"
                }
                self.loadModel()
            }
        }
    }

    func suggestModelName() -> String {
        let base = "Benim sesim", used = Set(customModels.map(\.name))
        if !used.contains(base) { return base }
        return (2...99).map { "\(base) \($0)" }.first { !used.contains($0) } ?? base
    }

    func selectModel(_ folder: String?) {
        guard folder != store.activeModel else { return }
        store.activeModel = folder; activeModel = folder; loadModel()
    }

    func renameModel(_ folder: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty else { return }
        store.setModelName(folder, n); refreshModels()
        if folder == store.activeModel { modelLabel = currentLabel() }
    }

    func deleteModel(_ folder: String) {
        let wasActive = folder == store.activeModel
        if wasActive { store.activeModel = nil }
        let m = models
        ttsQueue.async { [tts] in
            if wasActive { tts.release() }
            m.delete(folder)
            Task { @MainActor in
                self.store.setModelName(folder, nil); self.refreshModels()
                if wasActive { self.loadModel() }
            }
        }
    }

    var tourSeen: Bool {
        get { store.tourSeen }
        set { store.tourSeen = newValue }
    }

    // MARK: Ses klonlama

    func selectPack(_ p: ClonePack) {
        guard downloadProgress == nil else { return }
        clonePack = p; store.clonePack = p.rawValue; cloneDownloaded = clone.isDownloaded(p)
        cloneQueue.async { [clone] in clone.unload() }
    }

    func downloadPack() {
        guard downloadProgress == nil else { return }
        downloadCancel.value = false; downloadProgress = 0
        let p = clonePack, c = clone
        let flag = downloadCancel
        let cancelled: () -> Bool = { flag.value }
        Task.detached {
            var err: Error?
            do {
                try await c.download(p, progress: { f in Task { @MainActor in if self.downloadProgress != nil { self.downloadProgress = f } } },
                                     cancelled: cancelled)
            } catch { err = error }
            await MainActor.run {
                self.downloadProgress = nil
                self.cloneDownloaded = c.isDownloaded(p)
                if let err { self.message = "İndirme başarısız: \(err.localizedDescription)" }
                if self.cloneDownloaded { self.message = "Klon modeli hazır" }
            }
        }
    }

    func cancelDownload() { downloadCancel.value = true }

    func deletePack() {
        let p = clonePack
        cloneQueue.async { [clone] in
            clone.deletePack(p)
            Task { @MainActor in self.cloneDownloaded = false; self.toggleClone(false) }
        }
    }

    var refWav: URL { store.support.appendingPathComponent("klon_referans.wav") }
    var refRecorded: Bool { FileManager.default.fileExists(atPath: refWav.path) }

    func startRefRecording() {
        stopAll()
        do { try recorder.start(refWav); recording = true } catch { message = "Kayıt başlatılamadı: \(error.localizedDescription)" }
    }

    func finishRefRecording() { recorder.stop(); recording = false }
    func playRef() { stopAll(); try? player.play(refWav) }

    /// Referans kaydından klon sesi oluşturur (gerekirse modeli yükler).
    func createCloneVoice(_ text: String) {
        guard cloneBusy == nil else { return }
        cloneBusy = "Model yükleniyor…"
        let p = clonePack, wav = refWav
        cloneQueue.async { [clone] in
            let r = Result {
                try clone.load(p)
                DispatchQueue.main.async { self.cloneBusy = "Ses işleniyor…" }
                try clone.createVoice(wav: wav, text: text)
            }
            Task { @MainActor in
                self.cloneBusy = nil
                self.hasCloneVoice = clone.hasVoice
                self.cacheVersion += 1
                switch r {
                case .success:
                    self.toggleClone(true)
                    self.message = "Klon ses hazır! Hazır cümleler arka planda bu sesle hazırlanıyor."
                    self.pregenPhrases()
                case .failure(let e): self.message = e.localizedDescription
                }
            }
        }
    }

    func deleteCloneVoice() {
        stopPregen()
        cloneQueue.async { [clone] in
            clone.deleteVoice()
            Task { @MainActor in self.hasCloneVoice = false; self.toggleClone(false); self.cacheVersion += 1 }
        }
    }

    func toggleClone(_ v: Bool) { useClone = v && hasCloneVoice; store.useClone = useClone }
    func updateCloneSteps(_ v: Int) { cloneSteps = v; store.cloneSteps = v; cacheVersion += 1 }
}

/// İş parçacıkları arasında paylaşılan basit bayrak.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}
