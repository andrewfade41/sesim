package com.sesim.app

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt

/**
 * Ses modeli 1.5×'in üstünde neredeyse hızlanmıyor. Daha yüksek hızlar için modeli 1.5×'te çalıştırıp
 * sesi WSOLA ile perdeyi değiştirmeden kısaltıyoruz.
 */
object TimeStretch {
    const val MODEL_MAX = 1.5f

    fun modelSpeed(speed: Float) = minOf(speed, MODEL_MAX)
    fun ratio(speed: Float) = speed / modelSpeed(speed)

    /** [r] > 1 sesi hızlandırır; perde korunur. */
    fun apply(x: FloatArray, r: Float, rate: Int): FloatArray {
        if (r <= 1.001f || x.size < 2048) return x
        val n = (rate * 0.03).toInt() / 2 * 2
        val hs = n / 2
        val tol = hs / 2
        val w = FloatArray(n) { (0.5 - 0.5 * cos(2 * PI * it / (n - 1))).toFloat() }
        val len = (x.size / r).toInt() + 2 * n
        val y = FloatArray(len)
        val ws = FloatArray(len)
        var prev = 0
        var k = 0
        while (true) {
            val so = k * hs
            val ai = (k * hs * r).roundToInt()
            var pos = ai
            if (k > 0) {
                val nat = prev + hs
                if (nat + n <= x.size) {
                    var best = ai
                    var bc = Double.NEGATIVE_INFINITY
                    var d = -tol
                    while (d <= tol) {
                        val p = ai + d
                        if (p >= 0 && p + n <= x.size) {
                            var c = 0.0
                            for (i in 0 until n) c += x[nat + i] * x[p + i]
                            if (c > bc) { bc = c; best = p }
                        }
                        d += 2
                    }
                    pos = best
                }
            } else pos = 0
            if (pos + n > x.size || so + n > len) break
            for (i in 0 until n) { y[so + i] += x[pos + i] * w[i]; ws[so + i] += w[i] }
            prev = pos
            k++
        }
        val out = minOf(k * hs + hs, len)
        return FloatArray(out) { y[it] / (if (ws[it] < 1e-3f) 1f else ws[it]) }
    }
}
