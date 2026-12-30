import Foundation

/// A plucked string, for lines that sound when they're touched. Everything else TheGuard plays is a recording.
/// Each overtone is its own small vibration. High ones die first, so a note starts bright and turns warm, as on a real string.
/// A wooden body colours it and a small room carries it on after it fades. Pulled harder, a string is brighter as well as louder.
public enum PluckedString {
    public static let rate = 32_000.0
    /// What the strings are like. The first is used until someone chooses.
    public enum Kind: String, CaseIterable, Sendable {
        case harp, nylon, steel
        public static func pick(_ setting: String) -> Kind { Kind(rawValue: setting) ?? .harp }
        /// Where it's pulled, and how much nearer the end when pulled hard. How bright, and how much brighter when pulled hard. How long it rings, at most and at 220 Hz.
        /// How stiff it is. Where its overtones start to die sooner, and how steeply. How long the room carries on, and how loud the room is.
        var make: (at: Double, nearer: Double, bright: Double, brighter: Double, most: Double, ring: Double, stiff: Double, dull: Double, steep: Double, room: Double, wet: Double) {
            switch self {
            case .harp: return (0.42, 0.04, 1_300, 1_500, 5, 4.6, 0.00003, 1_900, 1.25, 2.4, 0.13)
            case .nylon: return (0.21, 0.06, 1_700, 2_300, 4.2, 3.4, 0.00003, 1_900, 1.25, 1.5, 0.075)
            case .steel: return (0.13, 0.03, 3_000, 3_200, 5, 4.4, 0.00012, 3_000, 1.2, 1.5, 0.075)
            }
        }
    }
    /// Five notes to the octave, D major without its two tense ones, so any strings sound well together. In D, like the recordings.
    /// In parts of 48, because some compilers give up on a long row of fractions.
    private static let steps: [Double] = [96, 80, 72, 60, 54, 48, 40, 36, 30, 27, 24, 20, 18]
    public static let notes: [Double] = steps.map { (step: Double) -> Double in step / 48 * 880 / 3 }
    /// How many ways a string can be pulled: with a fingertip, plainly, and hard.
    public static let pulls = 3
    public static func pull(force: Double) -> Int { force < 0.55 ? 0 : force < 0.8 ? 1 : 2 }

    /// Thick lines sound lower.
    public static func note(width: Double) -> Int { min(notes.count - 1, max(0, Int((log(max(0.1, width) / 0.6) / log(20) * Double(notes.count - 1)).rounded()))) }
    /// The note of every line in a view. Lines of nearly the same thickness get neighbouring notes, so a sweep is a run and not one note over and over.
    public static func tune(_ widths: [Double]) -> [Int] {
        let order = widths.indices.sorted { (widths[$0], $0) < (widths[$1], $1) }, n = order.count, top = notes.count - 1
        var out = [Int](repeating: 0, count: n), last = -1
        guard n <= notes.count else { for (i, w) in order.enumerated() { out[w] = i * top / (n - 1) }; return out }
        for (i, w) in order.enumerated() { last = min(top - (n - 1 - i), max(last + 1, note(width: widths[w]))); out[w] = last }
        return out
    }

    /// Left and right, one after the other.
    public static func samples(hz: Double, pull: Int = 1, kind: Kind = .harp) -> [Float] {
        let m = kind.make, hard = Double(pull) / Double(pulls - 1), ring = min(m.most, m.ring * pow(220 / hz, 0.45)), n = Int(min(2.7, ring * 0.8) * rate)
        var dry = [Double](repeating: 0, count: n), x = UInt64(hz * 1000) | 1
        func chance() -> Double { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Double(x >> 11) / Double(1 << 53) }
        let at = m.at - m.nearer * hard, bright = m.bright + m.brighter * hard
        for k in 1...max(1, Int(8_500 / hz)) {
            let o = Double(k), f = o * hz * (1 + m.stiff * o * o).squareRoot()                      // a stiff string's overtones run a little sharp
            let size = sin(o * Double.pi * at) / pow(o, 0.85) * exp(-(f - hz) / bright) * wood(f) * (0.92 + 0.16 * chance())
            let fade = 6.9 / ring * (1 + pow(f / m.dull, m.steep))
            // A string swings two ways at once. One dies sooner, and the two drift slowly apart: that is the shimmer.
            for (share, drift, haste) in [(0.62, -0.00022, 1.7), (0.38, 0.00026, 0.8)] { add(&dry, f * (1 + drift), size * share, fade * haste) }
        }
        // The fingertip leaving the string: a soft knock in the wood, more felt than heard.
        var low = 0.0, soft = 0.0; let knock = 0.05 + 0.07 * hard
        for i in 0..<min(n, Int(0.045 * rate)) { let t = Double(i) / rate; low += (chance() * 2 - 1 - low) * 0.16; soft += (low - soft) * 0.16; dry[i] += soft * knock * 4 * exp(-t * 110) }
        let rise = Int((0.0045 - 0.0025 * hard) * rate); for i in 0..<rise { dry[i] *= 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(rise)) }
        let left = room(dry, [1_153, 1_327, 1_559, 1_801], [241, 83], m.room, m.wet), right = room(dry, [1_187, 1_361, 1_523, 1_847], [229, 89], m.room, m.wet)
        // It starts and ends at nothing, so it never clicks.
        var out = [Float](repeating: 0, count: n * 2), top = 1e-9; let fall = n / 2
        for i in 0..<n {
            let end = i > n - fall ? 0.5 + 0.5 * cos(Double.pi * Double(i - (n - fall)) / Double(fall - 1)) : 1, l = (dry[i] + left[i]) * end, r = (dry[i] + right[i]) * end
            out[i * 2] = Float(l); out[i * 2 + 1] = Float(r); top = max(top, abs(l), abs(r))
        }
        let level = Float(0.5 / top); for i in out.indices { out[i] *= level }
        return out
    }
    /// One overtone. It turns by a fixed step each sample, so there is no sine to work out, and stops once nobody could hear it.
    private static func add(_ y: inout [Double], _ f: Double, _ size: Double, _ fade: Double) {
        let turn = 2 * Double.pi * f / rate, keep = exp(-fade / rate), a = 2 * keep * cos(turn), b = keep * keep
        let n = min(y.count, Int(max(0, log(max(abs(size), 1e-9) / 0.00002)) / fade * rate))
        var one = 0.0, two = -size * sin(turn) / keep
        y.withUnsafeMutableBufferPointer { y in for i in 0..<n { y[i] += one; let next = a * one - b * two; two = one; one = next } }
    }
    /// What the body of the instrument lifts: the air inside it, then the top.
    private static func wood(_ f: Double) -> Double {
        var out = 0.75; for (at, wide, lift) in [(112.0, 40.0, 0.25), (215, 60, 0.55), (410, 130, 0.3), (2_300, 900, 0.18)] { let d = (f - at) / wide; out += lift / (1 + d * d) }
        return out
    }
    /// A small warm room: four echoes that feed themselves and lose their brightness, blurred together.
    private static func room(_ dry: [Double], _ loops: [Int], _ blurs: [Int], _ long: Double, _ wet: Double) -> [Double] {
        var out = [Double](repeating: 0, count: dry.count)
        dry.withUnsafeBufferPointer { dry in out.withUnsafeMutableBufferPointer { out in
            for d in loops {
                var line = [Double](repeating: 0, count: d), dull = 0.0, j = 0; let keep = pow(10, -3 * Double(d) / rate / long)
                line.withUnsafeMutableBufferPointer { line in for i in 0..<dry.count { let y = line[j]; dull += (y - dull) * 0.55; line[j] = dry[i] + dull * keep; out[i] += y * wet; j += 1; if j == d { j = 0 } } }
            }
            for d in blurs {
                var line = [Double](repeating: 0, count: d), j = 0
                line.withUnsafeMutableBufferPointer { line in for i in 0..<out.count { let was = line[j], new = out[i] + was * 0.6; line[j] = new; out[i] = was - new * 0.6; j += 1; if j == d { j = 0 } } }
            }
        } }
        return out
    }

    public static func wav(_ s: [Float]) -> Data {
        let r = UInt32(rate); var d = Data(); d.reserveCapacity(44 + s.count * 2)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(2)); put(r); put(r * 4); put(UInt16(4)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(s.count * 2))
        s.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}

/// Share one short attack budget across pointer events, even when a sweep reverses.
public struct StringSweep {
    public init() {}
    private var played = [Int: Double]()
    private var next = 0.0
    private var last = 0.0
    private var energy = 0.0
    private var count = 0
    public mutating func strike(note: Int, force: Double, now: Double) -> (delay: Double, gain: Double)? {
        let start = max(now, next)
        guard start - now < 0.100, start - (played[note] ?? -.infinity) >= 0.110 else { return nil }
        // Estimate the tails of earlier notes without touching players that are still ringing.
        energy *= exp(-max(0, start - last) / 0.4)
        // A hand is never a clock: the gaps and the weight wander a little, in an order that takes long to come round.
        count += 1; let wander = (Double(count) * 0.618_034).truncatingRemainder(dividingBy: 1)
        let gain = 0.32 * (0.88 + 0.12 * wander) * sqrt(min(1, max(0, force))) / sqrt(1 + energy)
        energy += 1; last = start
        next = start + 0.015 + 0.011 * wander
        played[note] = start
        return (start - now, gain)
    }
}
