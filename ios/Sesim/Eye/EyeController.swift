import AVFoundation
import SwiftUI

enum EyeMethod: String { case gaze = "bakis", blink = "kirpma" }

/// Göz ölçümlerini kutu seçimine çevirir. Yalnızca ekranda görünen değişiklikler yayınlanır.
@MainActor
final class EyeController: ObservableObject {
    enum Phase: Equatable { case setup, calibrating(step: Int, box: Int), running }

    @Published private(set) var phase: Phase = .setup
    /// Bakılan (bakarak seçme) ya da yanan (göz kırparak seçme) kutu.
    @Published private(set) var target: Int?
    /// Bekleme ya da ayarlama halkası, 0–1.
    @Published private(set) var progress = 0.0
    @Published private(set) var selected: Int?
    /// Bakarak dört cümlede iki adım vardır: önce ikili (nil), sonra o ikilinin içi (0 ya da 1).
    @Published private(set) var group: Int?
    private var nextGroup: Int?
    private var groupFor: TimeInterval = 0
    /// İkinci adımda seçim yapılmazsa başa dönülür; yanlış ikili böyle düzeltilir.
    private static let groupTimeout = 8.0
    private var items = 4
    @Published private(set) var faceVisible = false
    @Published private(set) var eyesClosed = false
    /// Bakış bir süredir hiçbir kutuya uymuyor: baş ya da telefon oynamış olabilir.
    @Published private(set) var lost = false
    private var lostFor: TimeInterval = 0
    @Published var notice: String?
    @Published var cameraDenied = false

    /// Geçerli bir göz kırpma: refleks kırpmadan uzun, dinlenmek için göz kapamadan kısa.
    static let blinkRange = 0.5...2.5

    var onSelect: ((Int) -> Void)?
    var dwell: TimeInterval = 1.5
    var scanStep: TimeInterval = 2
    private(set) var count = 4
    private(set) var method = EyeMethod.gaze

    #if targetEnvironment(simulator)
    let source = TouchEyeSource()
    static let isSupported = true
    #else
    private let source = FaceEyeSource()
    static var isSupported: Bool { FaceEyeSource.isSupported }
    #endif

    private var classifier: GazeClassifier?
    private var collected: [[[Double]]] = []
    private var smooth: [Double]?
    private var dwellTimer = DwellTimer()
    private var blink = BlinkDetector()
    private var last: TimeInterval = 0
    private var stepElapsed: TimeInterval = 0
    private var cooldown: TimeInterval = 0
    private var speaking = false
    private var landscape = false

    /// Tanı: yalnızca bilgisayardan `-gozOlcum` ile açılınca bakış sayılarını konsola yazar (görüntü yok, dosya yok).
    private static let traceOn = ProcessInfo.processInfo.arguments.contains("-gozOlcum")
    private var traced: TimeInterval = 0
    private func trace(_ line: @autoclosure () -> String) {
        if Self.traceOn { print("GOZ " + line()); fflush(stdout) }
    }

    init() {
        source.onSample = { [weak self] t, s in MainActor.assumeIsolated { self?.handle(t, s) } }
        source.onError = { [weak self] m in MainActor.assumeIsolated { self?.finish(notice: "Kamera açılamadı: \(m)") } }
    }

    func begin(_ m: EyeMethod, count n: Int) {
        notice = nil
        guard Self.isSupported else { notice = "Bu cihaz yüz takibini desteklemiyor."; return }
        #if targetEnvironment(simulator)
        run(m, n)
        #else
        AVCaptureDevice.requestAccess(for: .video) { ok in
            Task { @MainActor in if ok { self.run(m, n) } else { self.cameraDenied = true } }
        }
        #endif
    }

    private func run(_ m: EyeMethod, _ n: Int) {
        // Bakışta yalnızca iki uç nokta güvenle ayrılıyor; dört cümle iki adımda seçilir.
        method = m; items = n; count = m == .gaze ? 2 : n
        group = nil; nextGroup = nil; groupFor = 0
        smooth = nil; classifier = nil; selected = nil; target = nil; progress = 0
        last = 0; stepElapsed = 0; cooldown = 0; speaking = false
        blink = BlinkDetector(); dwellTimer.reset(); eyesClosed = false; faceVisible = false
        collected = Array(repeating: [], count: Self.steps)
        lost = false; lostFor = 0
        landscape = ScreenOrientation.isLandscape
        #if targetEnvironment(simulator)
        source.landscape = landscape
        #endif
        phase = m == .gaze ? .calibrating(step: 0, box: 0) : .running
        source.start()
    }

    func finish(notice n: String? = nil) {
        source.stop()
        group = nil; nextGroup = nil
        phase = .setup; target = nil; selected = nil; progress = 0
        if let n { notice = n }
    }

    /// Uygulama arka plana gidince kamera durur; dönünce aynı ayarla sürer.
    func setActive(_ on: Bool) {
        guard phase != .setup else { return }
        if on { last = 0; source.start() } else { source.stop(); faceVisible = false }
    }

    /// Konuşurken seçim yapılmaz; bitince (en az 1 sn sonra) `handle` yeniden başlatır.
    func setSpeaking(_ on: Bool) {
        speaking = on && phase == .running
    }

    private func resume() {
        dwellTimer.reset(blocking: method == .gaze ? selected : nil)
        blink.cancel(); selected = nil; stepElapsed = 0; target = nil; progress = 0
        set(\.group, nextGroup); groupFor = 0
    }

    private func handle(_ time: TimeInterval, _ s: EyeSample?) {
        guard phase != .setup else { return }
        let dt = last == 0 ? 0 : min(0.1, max(0, time - last))
        last = time
        set(\.faceVisible, s != nil)
        guard let s else { blink.cancel(); set(\.eyesClosed, false); smooth = nil; return }
        let closedFor = blink.update(s)
        set(\.eyesClosed, blink.isClosed)
        if !blink.isClosed {
            let a = min(1, dt / 0.1)
            smooth = smooth.map { old in zip(old, s.features).map { $0 + ($1 - $0) * a } } ?? s.features
        }
        if Self.traceOn, method == .gaze, time - traced >= 0.066 {
            traced = time
            let step: String = { if case .calibrating(_, let i) = phase { return "ayar\(i + 1)" } else { return "secim" } }()
            let f = s.features.map { String(format: "%.4f", $0) }.joined(separator: " ")
            trace("\(String(format: "%.2f", time)) \(step) hedef=\(target.map { "\($0 + 1)" } ?? "-") kapali=\(String(format: "%.2f", s.closed)) \(f)")
        }
        switch phase {
        case .setup: break
        case .calibrating(let i, _): calibrate(i, dt)
        case .running:
            cooldown = max(0, cooldown - dt)
            if speaking { return }
            guard cooldown == 0 else { return }
            if selected != nil { resume() }
            if method == .gaze { look(dt) } else { scan(dt, closedFor) }
        }
    }

    // MARK: Bakarak seçme

    /// İki noktaya ikişer kez bakılır.
    private static let steps = 4

    /// Her noktada: 1 sn gözün yerleşmesi beklenir, sonra 1,5 sn ölçülür.
    private func calibrate(_ i: Int, _ dt: TimeInterval) {
        guard !blink.isClosed, let smooth else { return }
        stepElapsed += dt
        setProgress(stepElapsed / 2.5)
        if stepElapsed > 1 { collected[i].append(smooth) }
        guard stepElapsed >= 2.5 else { return }
        stepElapsed = 0; progress = 0
        if i + 1 < Self.steps { phase = .calibrating(step: i + 1, box: (i + 1) % count); return }
        let result = GazeClassifier(rounds: collected, floor: FaceEyeSource.floor)
        trace("AYAR \(landscape ? "yatay" : "dikey") ayrim=\(result?.separation ?? -1) tutarli=\(result?.consistent ?? false)")
        guard let c = result, c.separation >= 6, c.consistent else {
            finish(notice: "Noktalara bakışını birbirinden ayıramadım. Telefonu sabitle, yüzüne yaklaştır ve ışığı artırıp yeniden dene. Olmazsa \"Göz kırparak\" seçeneğini kullan.")
            return
        }
        classifier = c; dwellTimer.reset(); cooldown = 1; phase = .running
    }

    private func look(_ dt: TimeInterval) {
        guard let classifier, let smooth, !blink.isClosed else { return }
        if group != nil {
            groupFor = target == nil || dwellTimer.isBlocked ? groupFor + dt : 0
            if groupFor > Self.groupTimeout { group = nil; nextGroup = nil; groupFor = 0 }
        }
        let seen = classifier.classify(smooth, current: dwellTimer.target)
        let hit = dwellTimer.update(seen, dt: dt, needed: dwell)
        set(\.target, dwellTimer.target)
        lostFor = classifier.isFar(smooth) ? lostFor + dt : 0
        set(\.lost, lostFor > 3)
        setProgress(dwellTimer.isBlocked ? 0 : dwellTimer.elapsed / dwell)
        if let hit { select(hit) }
    }

    // MARK: Göz kırparak seçme

    private func scan(_ dt: TimeInterval, _ closedFor: TimeInterval?) {
        if target == nil { target = 0; stepElapsed = 0 }
        if let closedFor, Self.blinkRange.contains(closedFor), let target { select(target); return }
        // Göz kapalıyken sıra bekler; seçilen kutu kapanırken yanan kutudur.
        guard !blink.isClosed else { return }
        stepElapsed += dt
        setProgress(stepElapsed / scanStep)
        if stepElapsed >= scanStep { stepElapsed = 0; progress = 0; target = ((target ?? -1) + 1) % count }
    }

    private func select(_ i: Int) {
        trace("SECILDI \(i + 1)")
        selected = i; target = i; progress = 0; cooldown = 1
        if method == .gaze, items == 4 {
            guard let group else { nextGroup = i; return }
            nextGroup = nil
            onSelect?(group * 2 + i)
        } else { onSelect?(i) }
    }

    private func setProgress(_ p: Double) { set(\.progress, (min(1, p) * 25).rounded() / 25) }
    /// @Published aynı değerde de yayın yapar; 60 Hz'de ekranı boşuna çizmemek için yalnızca değişince yaz.
    private func set<T: Equatable>(_ k: ReferenceWritableKeyPath<EyeController, T>, _ new: T) { if self[keyPath: k] != new { self[keyPath: k] = new } }
}
