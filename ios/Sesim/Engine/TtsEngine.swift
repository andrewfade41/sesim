import Foundation
import SherpaOnnxC

/// Piper (VITS) Türkçe ses modelini sherpa-onnx ile cihaz üzerinde çalıştırır. İnternet gerekmez.
/// Bütün çağrılar tek bir arka plan kuyruğundan yapılmalıdır.
final class TtsEngine {
    private var tts: OpaquePointer?
    private let player = StreamPlayer()
    private var stopRequested = false
    private let stopLock = NSLock()

    var isLoaded: Bool { tts != nil }
    var sampleRate: Int { tts.map { Int(SherpaOnnxOfflineTtsSampleRate($0)) } ?? 22050 }

    /// [modelDir] içinde bir .onnx ve tokens.txt, [espeakDir] espeak-ng-data olmalı.
    func load(modelDir: URL, espeakDir: URL) throws {
        release()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: modelDir.path)) ?? []
        guard let onnx = files.first(where: { $0.hasSuffix(".onnx") }) else { throw SesimError("Model klasöründe .onnx dosyası yok") }
        let tokens = modelDir.appendingPathComponent("tokens.txt").path
        guard FileManager.default.fileExists(atPath: tokens) else { throw SesimError("Model klasöründe tokens.txt yok") }

        let strings = [modelDir.appendingPathComponent(onnx).path, tokens, espeakDir.path, "cpu", "", ""].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        var c = SherpaOnnxOfflineTtsConfig()
        c.model.vits.model = UnsafePointer(strings[0])
        c.model.vits.tokens = UnsafePointer(strings[1])
        c.model.vits.data_dir = UnsafePointer(strings[2])
        c.model.vits.lexicon = UnsafePointer(strings[4])
        c.model.vits.dict_dir = UnsafePointer(strings[5])
        c.model.vits.noise_scale = 0.667
        c.model.vits.noise_scale_w = 0.8
        c.model.vits.length_scale = 1.0
        c.model.num_threads = 2
        c.model.debug = 0
        c.model.provider = UnsafePointer(strings[3])
        c.max_num_sentences = 1
        c.silence_scale = 0.2
        guard let t = SherpaOnnxCreateOfflineTts(&c) else { throw SesimError("Ses modeli yüklenemedi") }
        tts = t
    }

    private final class Box {
        let onChunk: (UnsafePointer<Float>, Int) -> Bool
        init(_ f: @escaping (UnsafePointer<Float>, Int) -> Bool) { onChunk = f }
    }

    /// Cümle cümle üretir; her parça [onChunk]'a verilir. false dönerse durur.
    private func generate(_ text: String, speed: Float, onChunk: @escaping (UnsafePointer<Float>, Int) -> Bool) throws {
        guard let t = tts else { throw SesimError("Ses henüz hazır değil") }
        let box = Unmanaged.passRetained(Box(onChunk))
        defer { box.release() }
        let audio = SherpaOnnxOfflineTtsGenerateWithCallbackWithArg(t, text, 0, TimeStretch.modelSpeed(speed), { samples, n, arg in
            guard let samples, let arg else { return 0 }
            let b = Unmanaged<Box>.fromOpaque(arg).takeUnretainedValue()
            return b.onChunk(samples, Int(n)) ? 1 : 0
        }, box.toOpaque())
        if let audio { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
    }

    private var stopped: Bool { stopLock.lock(); defer { stopLock.unlock() }; return stopRequested }

    /// Metni konuşur; bitene ya da [stop] çağrılana kadar bloklar.
    func speak(_ text: String, speed: Float) throws {
        stopLock.lock(); stopRequested = false; stopLock.unlock()
        let rate = sampleRate
        try player.begin(rate: rate)
        var written = 0
        let t0 = Date()
        let r = TimeStretch.ratio(speed)
        try generate(text, speed: speed) { [self] p, n in
            if stopped { return false }
            if r > 1.001 {
                let s = TimeStretch.apply(Array(UnsafeBufferPointer(start: p, count: n)), r: r, rate: rate)
                s.withUnsafeBufferPointer { if let b = $0.baseAddress { player.enqueue(b, count: s.count) } }
                written += s.count
                return true
            }
            player.enqueue(p, count: n); written += n
            return true
        }
        NSLog("Sesim: üretildi %d örnek (%d ms ses), %.0f ms'de", written, written * 1000 / max(rate, 1), Date().timeIntervalSince(t0) * 1000)
        if !stopped { player.waitUntilDone(timeout: Double(written) / Double(rate) + 2) }
    }

    /// Metni seslendirip 16 bit WAV dosyasına yazar (çalmadan).
    func synthesizeToWav(_ text: String, speed: Float, to url: URL) throws {
        var all = [Float]()
        let r = TimeStretch.ratio(speed), rate = sampleRate
        try generate(text, speed: speed) { p, n in
            all.append(contentsOf: TimeStretch.apply(Array(UnsafeBufferPointer(start: p, count: n)), r: r, rate: rate)); return true
        }
        try Wav.write(all, rate: sampleRate, to: url)
    }

    func stop() {
        stopLock.lock(); stopRequested = true; stopLock.unlock()
        player.stop()
    }

    func release() {
        if let t = tts { SherpaOnnxDestroyOfflineTts(t) }
        tts = nil
    }
}
