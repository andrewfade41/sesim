import Foundation

/// Ses modeli 1.5×'in üstünde neredeyse hızlanmıyor. Daha yüksek hızlar için modeli 1.5×'te çalıştırıp
/// sesi WSOLA ile perdeyi değiştirmeden kısaltıyoruz.
enum TimeStretch {
    static let modelMax: Float = 1.5

    static func modelSpeed(_ speed: Float) -> Float { min(speed, modelMax) }
    static func ratio(_ speed: Float) -> Float { speed / modelSpeed(speed) }

    /// r > 1 sesi hızlandırır; perde korunur.
    static func apply(_ x: [Float], r: Float, rate: Int) -> [Float] {
        if r <= 1.001 || x.count < 2048 { return x }
        let n = Int(Double(rate) * 0.03) / 2 * 2, hs = n / 2, tol = hs / 2
        let w = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        let len = Int(Float(x.count) / r) + 2 * n
        var y = [Float](repeating: 0, count: len), ws = [Float](repeating: 0, count: len)
        var prev = 0, k = 0
        x.withUnsafeBufferPointer { xp in
            while true {
                let so = k * hs, ai = Int((Float(k * hs) * r).rounded())
                var pos = 0
                if k > 0 {
                    pos = ai
                    let nat = prev + hs
                    if nat + n <= xp.count {
                        var best = ai, bc = -Double.infinity
                        for d in stride(from: -tol, through: tol, by: 2) {
                            let p = ai + d
                            guard p >= 0, p + n <= xp.count else { continue }
                            var c: Float = 0
                            for i in 0..<n { c += xp[nat + i] * xp[p + i] }
                            if Double(c) > bc { bc = Double(c); best = p }
                        }
                        pos = best
                    }
                }
                if pos + n > xp.count || so + n > len { break }
                for i in 0..<n { y[so + i] += xp[pos + i] * w[i]; ws[so + i] += w[i] }
                prev = pos; k += 1
            }
        }
        let out = min(k * hs + hs, len)
        return (0..<out).map { y[$0] / (ws[$0] < 1e-3 ? 1 : ws[$0]) }
    }
}
