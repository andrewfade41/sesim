import ARKit
import AVFoundation
import QuartzCore

/// Göz ölçümlerini ana iş parçacığında iletir; yüz görünmüyorsa ölçüm nil gelir.
protocol EyeSource: AnyObject {
    var onSample: ((TimeInterval, EyeSample?) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start()
    func stop()
}

/// Ön kamera + ARKit yüz takibi. Görüntü yalnızca bellekte işlenir; kaydedilmez, gönderilmez.
final class FaceEyeSource: NSObject, EyeSource, ARSessionDelegate {
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    /// Bakışın ekran düzlemindeki en küçük anlamlı oynaması (m). iPhone 12'de ölçülen gürültü 0,6–1,8 mm.
    static let floor = 0.001

    var onSample: ((TimeInterval, EyeSample?) -> Void)?
    var onError: ((String) -> Void)?
    private let session = ARSession()

    override init() {
        super.init()
        session.delegate = self
        session.delegateQueue = DispatchQueue(label: "sesim.goz")
    }

    func start() {
        let c = ARFaceTrackingConfiguration()
        c.isLightEstimationEnabled = false
        session.run(c, options: [.resetTracking, .removeExistingAnchors])
    }
    func stop() { session.pause() }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let time = frame.timestamp
        let face = frame.anchors.lazy.compactMap { $0 as? ARFaceAnchor }.first { $0.isTracked }
        let sample = face.map { Self.sample($0, camera: frame.camera.transform, time: time) }
        DispatchQueue.main.async { [weak self] in self?.onSample?(time, sample) }
    }
    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onError?(error.localizedDescription) }
    }

    private static func sample(_ a: ARFaceAnchor, camera: simd_float4x4, time: TimeInterval) -> EyeSample {
        let toCamera = camera.inverse * a.transform
        // Her gözden çıkan ışının cihaz düzlemini (kamera z = 0) kestiği nokta: baş biraz oynasa da anlamını korur.
        var hit = SIMD2<Float>(0, 0)
        for eye in [a.leftEyeTransform, a.rightEyeTransform] {
            let m = toCamera * eye
            let p = m.columns.3, d = m.columns.2
            let k = -p.z / max(d.z, 0.1)
            hit += SIMD2(min(0.5, max(-0.5, p.x + d.x * k)), min(0.5, max(-0.5, p.y + d.y * k))) / 2
        }
        func b(_ l: ARFaceAnchor.BlendShapeLocation) -> Double { a.blendShapes[l]?.doubleValue ?? 0 }
        return EyeSample(time: time, features: [Double(hit.x), Double(hit.y)], closed: min(b(.eyeBlinkLeft), b(.eyeBlinkRight)))
    }
}

#if targetEnvironment(simulator)
/// Simülatörde kamera yok: parmak bakışın, düğme göz kapamanın yerine geçer. Gerçek cihaz sürümüne girmez.
final class TouchEyeSource: EyeSource {
    var onSample: ((TimeInterval, EyeSample?) -> Void)?
    var onError: ((String) -> Void)?
    /// Ekranın oranı olarak bakılan yer (0–1); nil: ekranın dışı. Ölçümler iPhone 12 kayıtlarındaki büyüklükte üretilir.
    var look: CGPoint?
    var closed = false
    var landscape = false
    private var timer: Timer?

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let p = look ?? CGPoint(x: 4, y: 4), t = CACurrentMediaTime()
            func n(_ s: Double) -> Double { Double.random(in: -s...s) }
            let hit = landscape ? [p.x * 0.016 + n(0.001), p.y * 0.017 + n(0.003)] : [p.y * 0.034 + n(0.003), p.x * 0.008 + n(0.001)]
            onSample?(t, EyeSample(time: t, features: hit, closed: closed ? 0.9 : 0.1))
        }
    }
    func stop() { timer?.invalidate(); timer = nil }
}
#endif
