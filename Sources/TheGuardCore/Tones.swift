import Foundation

/// Original sounds, made from arithmetic, so there are no audio files to license or load.
/// Each has its own rhythm and direction, so they can be told apart without looking:
///   notice    two soft notes rising    "when you have a moment"
///   critical  three firm notes, twice  "look now"
///   resolved  a gentle falling-to-home chord  "all is well"
public enum Tone: String, CaseIterable {
    case notice, critical, resolved

    struct Note { let at, hz, length, gain: Double }
    var notes: [Note] {
        switch self {
        case .notice: return [Note(at: 0, hz: 587.33, length: 0.5, gain: 0.5), Note(at: 0.14, hz: 880, length: 0.8, gain: 0.45)]
        case .critical:
            let one = [(0.0, 659.25), (0.16, 659.25), (0.32, 987.77)]
            return [0.0, 0.95].flatMap { s in one.map { Note(at: s + $0.0, hz: $0.1, length: 0.45, gain: 0.8) } }
        case .resolved: return [Note(at: 0, hz: 783.99, length: 0.6, gain: 0.4), Note(at: 0.13, hz: 659.25, length: 0.7, gain: 0.4),
                                Note(at: 0.26, hz: 523.25, length: 1.3, gain: 0.5), Note(at: 0.26, hz: 261.63, length: 1.3, gain: 0.25)]
        }
    }

    public func samples(rate: Double = 44_100) -> [Double] {
        let total = notes.map { $0.at + $0.length }.max()! + 0.05
        var out = [Double](repeating: 0, count: Int(total * rate))
        for n in notes {
            let start = Int(n.at * rate)
            for i in 0..<Int(n.length * rate) where start + i < out.count {
                let t = Double(i) / rate
                let attack = min(1, t / 0.006), release = min(1, (n.length - t) / 0.03)
                let body = exp(-t * 5.5 / n.length)
                // A mallet: the fundamental plus overtones that fade faster than it does.
                let w = sin(2 * .pi * n.hz * t) + 0.28 * exp(-t * 14) * sin(2 * .pi * n.hz * 2 * t) + 0.12 * exp(-t * 26) * sin(2 * .pi * n.hz * 3.93 * t)
                out[start + i] += n.gain * attack * release * body * w
            }
        }
        let peak = out.map(abs).max() ?? 1
        let target = self == .critical ? 0.8 : 0.5
        return out.map { $0 / peak * target }
    }

    public func wav() -> Data { Self.wav(samples()) }
    /// A plucked string (Karplus and Strong): a burst of noise, going round a loop the length of one wave and softening each time.
    public static func pluck(hz: Double, seconds: Double = 1.4) -> Data {
        var g = SystemRandomNumberGenerator(), loop = (0..<Int(44_100 / hz)).map { _ in Double.random(in: -1...1, using: &g) }
        return wav((0..<Int(seconds * 44_100)).map { i in let j = i % loop.count, x = loop[j]; loop[j] = (x + loop[(j + 1) % loop.count]) * 0.4975; return x * 0.35 * min(1, Double(i) / 40) })
    }
    static func wav(_ s: [Double]) -> Data {
        let rate: UInt32 = 44_100
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(s.count * 2))
        for x in s { put(Int16(max(-1, min(1, x)) * 32767)) }
        return d
    }
}
