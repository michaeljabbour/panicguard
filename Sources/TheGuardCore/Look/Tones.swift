import Foundation

/// A plucked string, for lines that sound when they're touched. Everything else TheGuard plays is a recording.
/// A soft finger pulls a string a fifth of the way along, two strands a hair apart in pitch ring together, and high notes fade sooner than low ones.
public enum PluckedString {
    public static let rate = 44_100.0
    /// Open D major voicing. Simple frequency ratios minimize beating when adjacent strings ring together.
    public static let notes = [440.0, 366.667, 293.333, 220, 183.333, 146.667, 110]
    /// Thick lines sound lower.
    public static func note(width: Double) -> Int { min(notes.count - 1, max(0, Int(((width - 0.8) * 1.35).rounded()))) }

    /// `take` gives the same note played again, never quite the same way twice.
    public static func samples(hz: Double, take: Int = 0) -> [Float] {
        let ring = min(2.45, 2.15 * pow(220 / hz, 0.35)), n = Int(ring * 0.8 * rate)
        let a = strand(hz: hz * 0.9997, ring: ring, count: n, seed: UInt64(take * 2 + 1)), b = strand(hz: hz * 1.0004, ring: ring * 0.8, count: n, seed: UInt64(take * 2 + 2))
        var out = [Float](repeating: 0, count: n), warm = 0.0, low = 0.0, rest = 0.0; let soften = 1 - exp(-2 * Double.pi * 2_150 / rate), under = 1 - exp(-2 * Double.pi * 60 / rate)
        for i in 0..<n { warm += (a[i] + 0.6 * b[i] - warm) * soften; low += (warm - low) * soften; rest += (low - rest) * under; out[i] = Float(low - rest) }
        // It starts and ends at nothing, so it never clicks.
        let rise = Int(0.024 * rate), fall = n * 2 / 5, top = out.reduce(Float(0)) { max($0, abs($1)) }
        for i in 0..<n { let up = i < rise ? 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(rise)) : 1, down = i > n - fall ? 0.5 + 0.5 * cos(Double.pi * Double(i - (n - fall)) / Double(fall - 1)) : 1; out[i] *= Float(up * down) * 0.5 / max(top, 1e-6) }
        return out
    }
    /// The string itself: a pull runs round a loop one wave long, and loses a little of its brightness each time. The loop's length is exact, so it's in tune.
    private static func strand(hz: Double, ring: Double, count: Int, seed: UInt64) -> [Double] {
        let s = 0.3, period = rate / hz, whole = Int(period - s - 0.1), part = period - s - Double(whole), pass = (1 - part) / (1 + part), keep = pow(10, -3 * period / rate / ring)
        // The shape of a string pulled aside at one point and let go: strong low, gently less above. Each take differs by a few percent.
        var x = seed &* 0x9E37_79B9_7F4A_7C15 | 1, pull = [Double](repeating: 0, count: whole)
        func about(_ by: Double) -> Double { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return 1 + by * Double(Int64(bitPattern: x)) / Double(Int64.max) }
        let at = 0.21 * about(0.08), first = sin(Double.pi * at)
        for k in 1...max(1, min(40, Int(9_000 / hz))) {
            let n = Double(k), size = abs(sin(n * Double.pi * at)) / first / pow(n, 1.38) * exp(-(n - 1) * hz / 1_650) * about(0.12), turn = 2 * Double.pi * n / Double(whole), start = n * 0.7 * about(0.1)
            for i in 0..<whole { pull[i] += size * sin(turn * Double(i) + start) }
        }
        var y = [Double](repeating: 0, count: count), last = 0.0, lastOut = 0.0
        for i in 0..<count {
            if i < whole { y[i] = pull[i]; continue }
            let new = y[i - whole], old = i > whole ? y[i - whole - 1] : 0, bright = keep * ((1 - s) * new + s * old), z = pass * bright + last - pass * lastOut
            last = bright; lastOut = z; y[i] = z
        }
        return y
    }

    public static func wav(_ s: [Float]) -> Data {
        let r = UInt32(rate); var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(r); put(r * 2); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(s.count * 2))
        for x in s { put(Int16(max(-1, min(1, x)) * 32767)) }
        return d
    }
}

/// Share one short attack budget across pointer events, even when a sweep reverses.
public struct StringSweep {
    public init() {}
    private var played = [Int: Double]()
    private var next = 0.0
    private var energy = 0.0
    public mutating func strike(note: Int, force: Double, now: Double) -> (delay: Double, gain: Double)? {
        let start = max(now, next)
        guard start - now < 0.100, start - (played[note] ?? -.infinity) >= 0.110 else { return nil }
        // Estimate the tails of earlier notes without touching players that are still ringing.
        energy *= exp(-max(0, start - (next - 0.030)) / 0.32)
        let gain = 0.26 * sqrt(min(1, max(0, force))) / sqrt(1 + energy)
        energy += 1
        next = start + 0.030
        played[note] = start
        return (start - now, gain)
    }
}
