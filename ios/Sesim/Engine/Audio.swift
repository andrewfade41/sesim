import AVFoundation
import Foundation

// MARK: - WAV yardımcıları (Android ile aynı biçim: 16 bit, mono, 44 baytlık başlık)

enum Wav {
    static func header(dataBytes: Int, rate: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }

    static func int16Data(_ samples: [Float]) -> Data {
        var out = Data(count: samples.count * 2)
        out.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for (i, s) in samples.enumerated() { p[i] = Int16(max(-1, min(1, s)) * 32767).littleEndian }
        }
        return out
    }

    static func write(_ samples: [Float], rate: Int, to url: URL) throws {
        let pcm = int16Data(samples)
        var d = header(dataBytes: pcm.count, rate: rate); d.append(pcm)
        try d.write(to: url, options: .atomic)
    }

    /// 16 bit mono WAV'ı okur (başlık parçalarını gezerek). Dönüş: örnekler ve örnekleme hızı.
    static func read(_ url: URL) throws -> (samples: [Float], rate: Int) {
        let d = try Data(contentsOf: url)
        guard d.count > 44, String(decoding: d[0..<4], as: UTF8.self) == "RIFF" else { throw SesimError("Geçersiz WAV dosyası") }
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o+1]) << 8 | Int(d[o+2]) << 16 | Int(d[o+3]) << 24 }
        var pos = 12, rate = 22050, dataStart = 44, dataLen = d.count - 44
        while pos + 8 <= d.count {
            let id = String(decoding: d[pos..<pos+4], as: UTF8.self), len = u32(pos + 4)
            if id == "fmt " { rate = u32(pos + 12) }
            if id == "data" { dataStart = pos + 8; dataLen = min(len, d.count - dataStart); break }
            pos += 8 + len + (len & 1)
        }
        let n = dataLen / 2
        var out = [Float](repeating: 0, count: n)
        d.withUnsafeBytes { raw in
            let base = raw.baseAddress!.advanced(by: dataStart)
            for i in 0..<n {
                var v: Int16 = 0; memcpy(&v, base.advanced(by: i * 2), 2)
                out[i] = Float(Int16(littleEndian: v)) / 32768
            }
        }
        return (out, rate)
    }

    /// Doğrusal ara değerlemeyle yeniden örnekler.
    static func resample(_ src: [Float], from: Int, to: Int) -> [Float] {
        if from == to || src.isEmpty { return src }
        let outLen = Int(Int64(src.count) * Int64(to) / Int64(from))
        let ratio = Double(from) / Double(to)
        return (0..<outLen).map { i in
            let pos = Double(i) * ratio, j = Int(pos), f = Float(pos - Double(j))
            let a = src[min(j, src.count - 1)], b = src[min(j + 1, src.count - 1)]
            return a + (b - a) * f
        }
    }
}

struct SesimError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - Ses oturumu

enum AudioSession {
    static func configure() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? s.setActive(true)
    }

    static func requestMic(_ done: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        }
    }
}

// MARK: - Kayıt: 22.050 Hz, mono, 16 bit WAV (Piper eğitimi için doğrudan uygun)

final class WavRecorder {
    static let sampleRate = 22050
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var pcm = Data()
    private var target: URL?
    private let lock = NSLock()
    private(set) var isRecording = false

    func start(_ url: URL) throws {
        if isRecording { return }
        AudioSession.configure()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw SesimError("Mikrofon açılamadı") }
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: true)!
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        pcm = Data(); target = url
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buf, _ in self?.consume(buf, outFormat) }
        engine.prepare()
        try engine.start()
        isRecording = true
    }

    private func consume(_ buf: AVAudioPCMBuffer, _ outFormat: AVAudioFormat) {
        guard let conv = converter else { return }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * outFormat.sampleRate / buf.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        conv.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buf
        }
        guard let p = out.int16ChannelData?[0], out.frameLength > 0 else { return }
        lock.lock(); pcm.append(UnsafeBufferPointer(start: p, count: Int(out.frameLength))); lock.unlock()
    }

    /// Kaydı bitirir ve dosyayı yazar.
    func stop() {
        guard isRecording else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        lock.lock(); let data = pcm; pcm = Data(); lock.unlock()
        if let url = target {
            var file = Wav.header(dataBytes: data.count, rate: Self.sampleRate); file.append(data)
            try? file.write(to: url, options: .atomic)
        }
        target = nil
    }
}

// MARK: - Dosya çalma (aynı anda tek ses)

final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var onDone: (() -> Void)?

    func play(_ url: URL, onDone: (() -> Void)? = nil) throws {
        stop()
        AudioSession.configure()
        let p = try AVAudioPlayer(contentsOf: url)
        p.delegate = self
        self.onDone = onDone
        player = p
        p.play()
    }

    func stop() { player?.stop(); player = nil; onDone = nil }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        let cb = onDone; player = nil; onDone = nil
        DispatchQueue.main.async { cb?() }
    }
}

// MARK: - Akışlı çalma: konuşma üretilirken parça parça hoparlöre verilir

final class StreamPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private let group = DispatchGroup()

    func begin(rate: Int) throws {
        AudioSession.configure()
        let f = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        if format?.sampleRate != f.sampleRate {
            if format != nil { engine.disconnectNodeOutput(node) } else { engine.attach(node) }
            engine.connect(node, to: engine.mainMixerNode, format: f)
            format = f
        }
        if !engine.isRunning { try engine.start() }
        node.play()
    }

    func enqueue(_ samples: UnsafePointer<Float>, count: Int) {
        guard let f = format, count > 0, let buf = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(count)) else { return }
        buf.frameLength = AVAudioFrameCount(count)
        buf.floatChannelData![0].update(from: samples, count: count)
        group.enter()
        node.scheduleBuffer(buf) { [group] in group.leave() }
    }

    /// Kuyruktaki ses bitene kadar bekler (en fazla [timeout] sn).
    func waitUntilDone(timeout: Double) { _ = group.wait(timeout: .now() + timeout) }

    func stop() { node.stop() }  // bekleyen tamponları da tamamlar (group serbest kalır)
}
