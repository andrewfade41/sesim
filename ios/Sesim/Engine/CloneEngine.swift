import CryptoKit
import Foundation
import OmniVoiceC

/// İndirilebilir model paketleri (Hugging Face: Serveurperso/OmniVoice-GGUF, sabit sürüm). Android ile aynı.
enum ClonePack: String, CaseIterable, Identifiable {
    case Hafif, Kaliteli
    var id: String { rawValue }

    var title: String { self == .Hafif ? "Hafif (~660 MB)" : "Yüksek kalite (~1,4 GB)" }
    var minRamGb: Int { self == .Hafif ? 4 : 8 }
    var model: RemoteFile {
        self == .Hafif
            ? RemoteFile(name: "omnivoice-base-Q4_K_M.gguf", size: 407485216, sha256: "4836ba5affcb83c04d08b3e96b6e48ac839947ee3864188739807b68e0e159c6")
            : RemoteFile(name: "omnivoice-base-Q8_0.gguf", size: 656395008, sha256: "2882d887921798aea13d45236556bdf8012842ab6f8cd2690943eead6289f298")
    }
    var codec: RemoteFile {
        self == .Hafif
            ? RemoteFile(name: "omnivoice-tokenizer-Q4_K_M.gguf", size: 252474112, sha256: "988fc32bc699bce361c44e9af8383be9811960441f293eb5ab4ec6bf6386378d")
            : RemoteFile(name: "omnivoice-tokenizer-F32.gguf", size: 734300704, sha256: "83820c6316da023076af7c1d06de5e38dcd09ae9f42203675bf8b3bd9a58e330")
    }
    var totalBytes: Int64 { model.size + codec.size }
}

struct RemoteFile {
    let name: String
    let size: Int64
    let sha256: String
    static let revision = "361609388ae572a820d085185bbbe2a2aac4b30e"
    var url: URL { URL(string: "https://huggingface.co/Serveurperso/OmniVoice-GGUF/resolve/\(Self.revision)/\(name)")! }
}

/// Ses klonlama: model indirme, ses referansı çıkarma ve klon sesle konuşma (Metal ile GPU'da).
/// Model ve sentez çağrıları tek bir arka plan kuyruğundan yapılmalıdır.
final class CloneEngine {
    static let sampleRate = 24000
    let dir: URL
    private var handle: OpaquePointer?
    private var loadedPack: ClonePack?

    init(root: URL) {
        dir = root.appendingPathComponent("klon", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Büyük model dosyaları iCloud yedeğine girmesin
        var u = dir; var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
    }

    private var refFile: URL { dir.appendingPathComponent("ses.json") }
    var ramGb: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1e9 }
    func recommendedPack() -> ClonePack { ramGb >= 7.0 ? .Kaliteli : .Hafif }

    private func file(_ f: RemoteFile) -> URL { dir.appendingPathComponent(f.name) }
    private func size(_ u: URL) -> Int64 { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? -1 }
    private func verifiedMarker(_ p: ClonePack) -> URL { dir.appendingPathComponent("\(p.rawValue).dogrulandi") }

    func isDownloaded(_ p: ClonePack) -> Bool {
        size(file(p.model)) == p.model.size && size(file(p.codec)) == p.codec.size
            && FileManager.default.fileExists(atPath: verifiedMarker(p).path)
    }

    func deletePack(_ p: ClonePack) {
        if loadedPack == p { unload() }
        for f in [p.model, p.codec] {
            try? FileManager.default.removeItem(at: file(f))
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f.name + ".part"))
        }
        try? FileManager.default.removeItem(at: verifiedMarker(p))
    }

    /// Paketi indirir (yarıda kalırsa kaldığı yerden devam eder) ve SHA-256 ile doğrular.
    func download(_ p: ClonePack, progress: @escaping (Double) -> Void, cancelled: @escaping () -> Bool) async throws {
        var doneBefore: Int64 = 0
        for rf in [p.model, p.codec] {
            let target = file(rf)
            if size(target) != rf.size {
                let part = dir.appendingPathComponent(rf.name + ".part")
                let base = doneBefore
                try await ResumableDownload.run(url: rf.url, to: part, expected: rf.size, cancelled: cancelled) { have in
                    progress(Double(base + have) / Double(p.totalBytes))
                }
                if cancelled() { return }
                guard size(part) == rf.size else { throw SesimError("İndirme eksik kaldı, tekrar deneyin") }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: part, to: target)
            }
            doneBefore += rf.size
        }
        progress(1)
        for rf in [p.model, p.codec] {
            if cancelled() { return }
            if try sha256(file(rf)) != rf.sha256 {
                try? FileManager.default.removeItem(at: file(rf))
                throw SesimError("\(rf.name) doğrulanamadı, tekrar indirin")
            }
        }
        FileManager.default.createFile(atPath: verifiedMarker(p).path, contents: nil)
    }

    private func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Model

    func load(_ p: ClonePack) throws {
        if loadedPack == p && handle != nil { return }
        unload()
        guard isDownloaded(p) else { throw SesimError("Model indirilmemiş") }
        let t0 = Date()
        #if targetEnvironment(simulator)
        // Simülatörün Metal sürücüsü büyük GPU tamponlarını açamıyor; orada CPU kullan. Gerçek iPhone'da Metal (GPU).
        setenv("GGML_BACKEND", "CPU", 1)
        #endif
        ov_log_set({ level, msg, _ in if let msg, level.rawValue >= OV_LOG_WARN.rawValue { NSLog("SesimOmni: %s", msg) } }, nil)
        var ip = ov_init_params()
        ov_init_default_params(&ip)
        let h: OpaquePointer? = file(p.model).path.withCString { m in
            file(p.codec).path.withCString { c in
                ip.model_path = m; ip.codec_path = c
                return ov_init(&ip)
            }
        }
        guard let h else { throw SesimError("Model yüklenemedi: \(lastError())") }
        handle = h; loadedPack = p
        NSLog("Sesim: OmniVoice yüklendi (%@) %.0f ms", p.rawValue, Date().timeIntervalSince(t0) * 1000)
    }

    func unload() {
        if let h = handle { ov_free(h) }
        handle = nil; loadedPack = nil
    }

    var isLoaded: Bool { handle != nil }
    private func lastError() -> String { ov_last_error().map { String(cString: $0) } ?? "" }

    // MARK: Ses referansı

    var hasVoice: Bool { FileManager.default.fileExists(atPath: refFile.path) }

    private struct Voice: Codable { let metin: String; let kodlar: [Int32] }

    /// Referans kaydından ses kodlarını çıkarır ve saklar.
    func createVoice(wav: URL, text: String) throws {
        guard let h = handle else { throw SesimError("Model yüklü değil") }
        let (src, rate) = try Wav.read(wav)
        let audio = Wav.resample(src, from: rate, to: Self.sampleRate)
        guard audio.count > Self.sampleRate * 3 else { throw SesimError("Kayıt çok kısa (en az 3 saniye)") }
        var ref = ov_voice_ref()
        let st = audio.withUnsafeBufferPointer { ov_extract_voice_ref(h, $0.baseAddress, Int32($0.count), &ref) }
        guard st == OV_STATUS_OK, let codesPtr = ref.ref_codes else { throw SesimError("Ses işlenemedi: \(lastError())") }
        let count = Int(ref.ref_T) * Int(ref.num_codebooks)
        let codes = [Int32(ref.ref_T), Int32(ref.num_codebooks)] + Array(UnsafeBufferPointer(start: codesPtr, count: count))
        ov_voice_ref_free(&ref)
        clearCache()  // yeni ses: eski klon kayıtları geçersiz
        try JSONEncoder().encode(Voice(metin: text.trimmingCharacters(in: .whitespacesAndNewlines), kodlar: codes)).write(to: refFile)
    }

    func deleteVoice() { try? FileManager.default.removeItem(at: refFile); clearCache() }

    private func loadVoice() throws -> Voice { try JSONDecoder().decode(Voice.self, from: Data(contentsOf: refFile)) }

    // MARK: Önbellek: üretilen her cümle saklanır, tekrar söylenince anında çalar

    private var cacheDir: URL {
        let u = dir.appendingPathComponent("onbellek", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func clearCache() { try? FileManager.default.removeItem(at: cacheDir) }

    private func key(_ text: String, _ steps: Int) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: refFile.path)
        let voice = attrs.map { "\($0[.size] ?? 0):\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)" } ?? "-"
        let digest = Insecure.SHA1.hash(data: Data("\(voice)|\(steps)|\(text.trimmingCharacters(in: .whitespacesAndNewlines))".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func cachedFile(_ text: String, steps: Int) -> URL? {
        let u = cacheDir.appendingPathComponent(key(text, steps) + ".wav")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    private final class CancelBox { let f: () -> Bool; init(_ f: @escaping () -> Bool) { self.f = f } }

    /// Klon sesle konuşmayı üretir ve önbelleğe WAV olarak yazar.
    func synthesizeToFile(_ text: String, steps: Int, cancelled: @escaping () -> Bool) throws -> URL? {
        if let c = cachedFile(text, steps: steps) { return c }
        guard let h = handle else { throw SesimError("Model yüklü değil") }
        let voice = try loadVoice()
        guard voice.kodlar.count > 2 else { throw SesimError("Klon ses bozuk; yeniden oluşturun") }
        let t0 = Date()
        let box = Unmanaged.passRetained(CancelBox(cancelled)); defer { box.release() }
        var out = ov_audio()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let st: ov_status = trimmed.withCString { t in
            "tr".withCString { l in
                voice.metin.withCString { rt in
                    voice.kodlar.withUnsafeBufferPointer { codes in
                        var p = ov_tts_params()
                        ov_tts_default_params(&p)
                        p.text = t; p.lang = l; p.ref_text = rt
                        p.ref_T = codes[0]
                        p.ref_audio_tokens = codes.baseAddress! + 2
                        if steps > 0 { p.mg_num_step = Int32(steps) }
                        p.cancel = { arg in Unmanaged<CancelBox>.fromOpaque(arg!).takeUnretainedValue().f() }
                        p.cancel_user_data = box.toOpaque()
                        return ov_synthesize(h, &p, &out)
                    }
                }
            }
        }
        defer { ov_audio_free(&out) }
        NSLog("Sesim: klon durum=%d, %d ms ses, %.0f ms'de", st.rawValue, Int(out.n_samples) * 1000 / Self.sampleRate, Date().timeIntervalSince(t0) * 1000)
        guard st == OV_STATUS_OK, let s = out.samples, out.n_samples > 0 else {
            if cancelled() { return nil }
            throw SesimError("Ses üretilemedi: \(lastError())")
        }
        let url = cacheDir.appendingPathComponent(key(text, steps) + ".wav")
        try Wav.write(Array(UnsafeBufferPointer(start: s, count: Int(out.n_samples))), rate: Self.sampleRate, to: url)
        return url
    }
}

// MARK: - Kaldığı yerden devam eden indirme (Range isteğiyle)

final class ResumableDownload: NSObject, URLSessionDataDelegate {
    private let part: URL
    private let expected: Int64
    private let cancelled: () -> Bool
    private let progress: (Int64) -> Void
    private var handle: FileHandle?
    private var have: Int64 = 0
    private var cont: CheckedContinuation<Void, Error>?
    private var lastReport = Date.distantPast

    private init(part: URL, expected: Int64, cancelled: @escaping () -> Bool, progress: @escaping (Int64) -> Void) {
        self.part = part; self.expected = expected; self.cancelled = cancelled; self.progress = progress
    }

    static func run(url: URL, to part: URL, expected: Int64, cancelled: @escaping () -> Bool, progress: @escaping (Int64) -> Void) async throws {
        let d = ResumableDownload(part: part, expected: expected, cancelled: cancelled, progress: progress)
        try await d.start(url)
    }

    private func start(_ url: URL) async throws {
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        have = min((try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0, expected)
        var req = URLRequest(url: url, timeoutInterval: 30)
        if have > 0 { req.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            cont = c
            session.dataTask(with: req).resume()
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            let h = try FileHandle(forWritingTo: part)
            if code == 200 { try h.truncate(atOffset: 0); have = 0 }
            else if code == 206 { try h.seekToEnd() }
            else { throw SesimError("Sunucu hatası: \(code)") }
            handle = h
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel); finish(error)
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if cancelled() { dataTask.cancel(); return }
        handle?.write(data); have += Int64(data.count)
        if Date().timeIntervalSince(lastReport) > 0.25 { lastReport = Date(); progress(have) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close(); handle = nil
        progress(have)
        if cancelled() { finish(nil) } else { finish(error) }
    }

    private func finish(_ error: Error?) {
        guard let c = cont else { return }
        cont = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }
}
