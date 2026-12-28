import Foundation

/// Every line in TheGuard. A steady swing (three standing waves), and touch (a real plucked string).
/// The curve of each wave is worked out once, so a line costs three cosines a frame. Only touched lines run the physics, and they fall asleep by themselves.
public final class Lines {
    public static let points = 33                  // 32 segments; the ends never move
    static let step: Float = 0.004, tension: Float = 23_000, drag: Float = 2.6, stiff: Float = 15      // stable while step * sqrt(tension) < 1; here it is 0.61
    // `stiff` rubs on the bend, so the small quick waves die first and the long one rings on, as in a real string. Without it a line jitters.
    private static let shape: [[Float]] = (1...3).map { (k: Int) -> [Float] in
        let turn = Float(k) * Float.pi / Float(points - 1)
        var row = (0..<points).map { (i: Int) -> Float in sin(turn * Float(i)) }
        row[0] = 0; row[points - 1] = 0
        return row
    }
    private var remainder: Float = 0
    private var held: [Int: (at: Float, pull: Float)] = [:]
    private var u: [Float], v: [Float], seed: [Float], awake: [Int] = [], isAwake: [Bool]
    public let count: Int

    public init(_ n: Int) {
        count = n; u = .init(repeating: 0, count: n * Self.points); v = u; isAwake = .init(repeating: false, count: n)
        seed = (0..<n).map { (Float($0) * 0.618_034).truncatingRemainder(dividingBy: 1) }
        awake.reserveCapacity(n)
    }
    /// The pointer crossed line `i` at `at` (0 to 1), pulling it `pull` points aside.
    public func pluck(_ i: Int, at: Float, pull: Float) {
        let end = Float(Self.points - 1), p = min(0.94, max(0.06, at)) * end, o = i * Self.points
        for j in 1..<Self.points - 1 { let x = Float(j); let share: Float = x < p ? x / p : (end - x) / (end - p); u[o + j] += pull * share }
        wake(i)
    }
    private func wake(_ i: Int) { if !isAwake[i] { isAwake[i] = true; awake.append(i) } }
    /// The pointer has caught line `i` and stretches it to `pull`. It follows until `letGo`, and then rings from there.
    public func hold(_ i: Int, at: Float, pull: Float) { held[i] = (min(0.94, max(0.06, at)), pull); wake(i) }
    public func letGo(_ i: Int) { held[i] = nil }
    public func isHeld(_ i: Int) -> Bool { held[i] != nil }
    /// A caught line goes to the shape the finger gives it, smoothly and without ringing.
    private func stretch(_ u: UnsafeMutableBufferPointer<Float>, _ v: UnsafeMutableBufferPointer<Float>, _ o: Int, _ h: (at: Float, pull: Float)) {
        let end = Float(Self.points - 1), p = h.at * end
        for j in 1..<Self.points - 1 { let x = Float(j), share: Float = x < p ? x / p : (end - x) / (end - p); u[o + j] += (h.pull * share - u[o + j]) * 0.3; v[o + j] = 0 }
    }
    /// Moves touched lines on by `dt` seconds, and lets the quiet ones sleep. Costs nothing when none are awake.
    public func step(_ dt: Float) {
        guard !awake.isEmpty else { return }
        remainder += min(0.08, max(0, dt))
        let n = Int(remainder / Self.step), last = Self.points - 1
        guard n > 0 else { return }
        remainder -= Float(n) * Self.step
        u.withUnsafeMutableBufferPointer { u in v.withUnsafeMutableBufferPointer { v in
            awake.removeAll { i in
                let o = i * Self.points
                if let h = held[i] { for _ in 0..<n { stretch(u, v, o, h) }; return false }
                for _ in 0..<n {
                    var before: Float = 0
                    for j in o + 1..<o + last {
                        let bend: Float = u[j - 1] - 2 * u[j] + u[j + 1], rub: Float = before - 2 * v[j] + v[j + 1]; before = v[j]
                        v[j] += (Self.tension * bend + Self.stiff * rub - Self.drag * v[j]) * Self.step
                    }
                    for j in o + 1..<o + last { u[j] += v[j] * Self.step }
                }
                let stays = (o...o + last).contains { abs(u[$0]) > 0.04 || abs(v[$0]) > 8 }
                if !stays { for j in o...o + last { u[j] = 0; v[j] = 0 }; isAwake[i] = false }
                return !stays
            }
        } }
    }
    /// Stops a line at once, for felt.
    public func still(_ i: Int) { held[i] = nil; let o = i * Self.points; for j in o..<o + Self.points { u[j] = 0; v[j] = 0 } }
    /// How far each point of line `i` sits from rest at time `t`. `out` must hold `points` values. Lines given the same `like` move together, each `behind` the one before.
    public func offsets(_ i: Int, _ t: Float, swing: Float, like: Float? = nil, behind: Float = 0, _ out: inout [Float]) {
        let z = like ?? seed[i], q = behind, o = i * Self.points, s = Self.shape
        func wave(_ size: Float, _ speed: Float, _ start: Float) -> Float { let turn: Float = t * speed + start + q; return size * swing * cos(turn) }
        let a = wave(0.62, 9 + z * 4, z * 9), b = wave(0.34, 15 + z * 5, z * 30), c = wave(0.2, 24 + z * 6, z * 50)
        for j in 0..<Self.points { let low: Float = a * s[0][j] + b * s[1][j]; out[j] = u[o + j] + low + c * s[2][j] }
    }
    public var resting: Bool { awake.isEmpty }

    // MARK: what a line means

    /// Thickness is memory. Past 62% of the computer's memory it grows faster, so a runaway is unmistakable.
    public static func width(gb: Double, total: Double) -> Double { 0.5 + 0.95 * pow(max(0, gb), 0.75) + max(0, gb / max(1, total) - 0.62) * 18 }
    /// Movement is work: the larger of processor and graphics, 0 to 100. An idle app moves by about a tenth of a point.
    public static func swing(load: Double) -> Double { min(4.6, 0.12 + 0.68 * max(0, load).squareRoot()) }
}
