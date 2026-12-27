import Foundation

/// Every line in TheGuard. A steady swing (three standing waves), and touch (a real plucked string).
/// The curve of each wave is worked out once, so a line costs three cosines a frame. Only touched lines run the physics, and they fall asleep by themselves.
public final class Lines {
    public static let points = 33                  // 32 segments; the ends never move
    static let step: Float = 0.004, tension: Float = 34_000, drag: Float = 2.4      // stable while step * sqrt(tension) < 1; here it is 0.74
    private static let shape: [[Float]] = (1...3).map { k in (0..<points).map { i in i == 0 || i == points - 1 ? 0 : sin(Float(k) * .pi * Float(i) / Float(points - 1)) } }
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
        for j in 1..<Self.points - 1 { let x = Float(j); u[o + j] += pull * (x < p ? x / p : (end - x) / (end - p)) }
        if !isAwake[i] { isAwake[i] = true; awake.append(i) }
    }
    /// Moves touched lines on by `dt` seconds, and lets the quiet ones sleep. Costs nothing when none are awake.
    public func step(_ dt: Float) {
        guard !awake.isEmpty else { return }
        let n = min(10, max(1, Int((dt / Self.step).rounded()))), last = Self.points - 1
        u.withUnsafeMutableBufferPointer { u in v.withUnsafeMutableBufferPointer { v in
            awake.removeAll { i in
                let o = i * Self.points
                for _ in 0..<n {
                    for j in o + 1..<o + last { v[j] += (Self.tension * (u[j - 1] - 2 * u[j] + u[j + 1]) - Self.drag * v[j]) * Self.step }
                    for j in o + 1..<o + last { u[j] += v[j] * Self.step }
                }
                let stays = (o...o + last).contains { abs(u[$0]) > 0.04 || abs(v[$0]) > 8 }
                if !stays { for j in o...o + last { u[j] = 0; v[j] = 0 }; isAwake[i] = false }
                return !stays
            }
        } }
    }
    /// Stops a line at once, for felt.
    public func still(_ i: Int) { let o = i * Self.points; for j in o..<o + Self.points { u[j] = 0; v[j] = 0 } }
    /// How far each point of line `i` sits from rest at time `t`. `out` must hold `points` values. Lines given the same `like` move together, each `behind` the one before.
    public func offsets(_ i: Int, _ t: Float, swing: Float, like: Float? = nil, behind: Float = 0, _ out: inout [Float]) {
        let z = like ?? seed[i], q = behind, o = i * Self.points, s = Self.shape
        let a = 0.62 * swing * cos(t * (9 + z * 4) + z * 9 + q), b = 0.34 * swing * cos(t * (15 + z * 5) + z * 30 + q), c = 0.2 * swing * cos(t * (24 + z * 6) + z * 50 + q)
        for j in 0..<Self.points { out[j] = u[o + j] + a * s[0][j] + b * s[1][j] + c * s[2][j] }
    }
    public var resting: Bool { awake.isEmpty }

    // MARK: what a line means

    /// Thickness is memory. Past 62% of the computer's memory it grows faster, so a runaway is unmistakable.
    public static func width(gb: Double, total: Double) -> Double { 0.5 + 0.95 * pow(max(0, gb), 0.75) + max(0, gb / max(1, total) - 0.62) * 18 }
    /// Movement is work: the larger of processor and graphics, 0 to 100. An idle app moves by about a tenth of a point.
    public static func swing(load: Double) -> Double { min(4.6, 0.12 + 0.68 * max(0, load).squareRoot()) }
}
