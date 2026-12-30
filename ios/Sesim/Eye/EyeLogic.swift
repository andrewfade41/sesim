import Foundation

/// Göz Modu'nun karar mantığı. Kamera ve ekrandan bağımsızdır; böylece simülatörde ve testte de çalışır.

/// Kameradan gelen tek ölçüm. `features`: bakışın ekran düzlemini kestiği yer (m).
struct EyeSample {
    var time: TimeInterval
    var features: [Double]
    /// Gözlerin kapalılığı, 0 (açık) – 1 (kapalı). İki gözden daha açık olanı.
    var closed: Double
}

/// Bakışın iki noktadan hangisine yakın olduğunu bulur.
/// iPhone 12 kayıtlarında iki uç nokta arasındaki yön sağlamdı; buna dik yön ise aynı noktaya bakarken bile
/// noktalar arası fark kadar kayıyordu. Bu yüzden yalnızca iki noktayı birleştiren çizgi üzerindeki yere bakılır.
struct GazeClassifier {
    /// Noktaların arası, gürültünün katı olarak. Küçükse karışırlar.
    let separation: Double
    /// Noktalara iki turda bakıldı (0,1,0,1): fark iki turda da aynı yönde ve benzer mi? Bakılmadıysa rastgeledir.
    let consistent: Bool
    private let first: [Double], axis: [Double], length: Double

    /// `rounds`: sırayla 0, 1, 0, 1 noktalarına bakarken alınan ölçümler.
    /// `floor`: ölçümün en küçük anlamlı oynaması.
    init?(rounds: [[[Double]]], floor: Double) {
        guard rounds.count == 4, rounds.allSatisfy({ $0.count >= 2 }) else { return nil }
        let dims = rounds[0][0].indices
        let c = rounds.map { r in dims.map { d in Self.median(r.map { $0[d] }) } }
        let a = dims.map { (c[0][$0] + c[2][$0]) / 2 }, b = dims.map { (c[1][$0] + c[3][$0]) / 2 }
        let v = dims.map { b[$0] - a[$0] }
        let len = Self.dot(v, v).squareRoot()
        guard len > 0 else { return nil }
        let unit = v.map { $0 / len }
        let noise = rounds.enumerated().flatMap { i, r in r.map { f in abs(Self.dot(dims.map { f[$0] - c[i][$0] }, unit)) } }
        first = a; axis = unit; length = len
        separation = len / max(floor, Self.median(noise) * 1.4826)
        let steps = [Self.dot(dims.map { c[1][$0] - c[0][$0] }, unit), Self.dot(dims.map { c[3][$0] - c[2][$0] }, unit)]
        consistent = steps.min()! > len * 0.5
    }

    /// 0 ya da 1; ortada (dinlenme yeri) ya da ekrandan çok uzaktaysa nil. Noktanın biraz ötesine bakmak da o noktadır.
    /// `current` kutusu sınırda titremesin diye biraz daha hoş görülür.
    func classify(_ f: [Double], current: Int?) -> Int? {
        let (t, far) = place(f)
        guard !far else { return nil }
        if t < (current == 0 ? 0.45 : 0.35) { return 0 }
        if t > (current == 1 ? 0.55 : 0.65) { return 1 }
        return nil
    }

    /// Bakış ekranın çok dışında mı? Ortada dinlenmek bu sayılmaz.
    func isFar(_ f: [Double]) -> Bool { place(f).far }

    private func place(_ f: [Double]) -> (t: Double, far: Bool) {
        let d = f.indices.map { f[$0] - first[$0] }
        let along = Self.dot(d, axis), across = max(0, Self.dot(d, d) - along * along).squareRoot()
        let t = along / length
        return (t, !(-1.5...2.5).contains(t) || across >= 0.08)
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
    private static func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
}

/// Göz kapanışlarını izler. Eşik kişinin kendi açık göz düzeyine göre ayarlanır (düşük göz kapağı için).
struct BlinkDetector {
    private(set) var closedSince: TimeInterval?
    private var open: Double?
    private var last: TimeInterval = 0
    var isClosed: Bool { closedSince != nil }

    /// Gözler açıldığı anda kapalı kalma süresini döndürür, diğer zamanlarda nil.
    mutating func update(_ s: EyeSample) -> TimeInterval? {
        let base = open ?? min(s.closed, 0.5)
        let limit = max(0.5, base + (1 - base) * 0.5)
        let dt = min(0.2, max(0, s.time - last)); last = s.time
        if let since = closedSince {
            guard s.closed < limit - 0.1 else { return nil }
            closedSince = nil
            return s.time - since
        }
        if s.closed > limit { closedSince = s.time } else { open = base + (s.closed - base) * min(1, dt / 4) }
        return nil
    }
    /// Yüz kaybolunca yarım kalan kapanış seçim sayılmasın.
    mutating func cancel() { closedSince = nil }
}

/// Bir kutuya kesintisiz bakma süresini tutar. Seçimden sonra aynı kutu, bakış ayrılmadan yeniden seçilmez.
struct DwellTimer {
    private(set) var target: Int?
    private(set) var elapsed: TimeInterval = 0
    private var blocked: Int?
    private var away: TimeInterval = 0

    mutating func update(_ t: Int?, dt: TimeInterval, needed: TimeInterval) -> Int? {
        if t == target, t != nil { elapsed += dt; away = 0 } else {
            // Kısa kaçamaklar (titreme, kırpma) süreyi sıfırlamasın.
            away += dt
            if target == nil || away > 0.25 { target = t; elapsed = 0; away = 0 }
        }
        if let b = blocked, target != b { blocked = nil }
        guard let target, target != blocked, elapsed >= needed else { return nil }
        blocked = target; elapsed = 0
        return target
    }
    mutating func reset(blocking: Int? = nil) { target = blocking; blocked = blocking; elapsed = 0; away = 0 }
    var isBlocked: Bool { blocked != nil && blocked == target }
}
