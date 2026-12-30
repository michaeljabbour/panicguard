import XCTest
@testable import TheGuardCore

final class LineTests: XCTestCase {
    func testSameAsThePlainWay() {
        let l = Lines(8); var a = [Float](repeating: 0, count: Lines.points)
        for i in 0..<8 { let z = (Float(i) * 0.618_034).truncatingRemainder(dividingBy: 1); for f in 0..<200 {
            let t = Float(f) / 30; l.offsets(i, t, swing: 4.6, &a)
            for j in 0..<Lines.points { let s = Float(j) / Float(Lines.points - 1)
                let b = 4.6 * (0.62 * sin(.pi * s) * cos(t * (9 + z * 4) + z * 9) + 0.34 * sin(2 * .pi * s) * cos(t * (15 + z * 5) + z * 30) + 0.2 * sin(3 * .pi * s) * cos(t * (24 + z * 6) + z * 50))
                XCTAssertEqual(a[j], b, accuracy: 1e-3) }
        } }
    }
    func testAPluckKeepsItsEndsNeverGrowsAndFallsAsleep() {
        let l = Lines(1); l.pluck(0, at: 0.3, pull: 12); var a = [Float](repeating: 0, count: Lines.points), top: Float = 0, n = 0
        while !l.resting { l.step(1 / 30); l.offsets(0, 0, swing: 0, &a); XCTAssertEqual(a.first, 0); XCTAssertEqual(a.last, 0); top = max(top, a.map(abs).max()!); n += 1; if n > 900 { return XCTFail("never slept") } }
        XCTAssertLessThanOrEqual(top, 14)
    }
    /// A caught line goes where the pointer is and stays there without shaking. Let go, it rings from that shape.
    func testACaughtLineFollowsAndRingsWhenLetGo() {
        let l = Lines(1); var a = [Float](repeating: 0, count: Lines.points); func now() -> [Float] { l.offsets(0, 0, swing: 0, &a); return a }
        l.hold(0, at: 0.5, pull: 5); for _ in 0..<10 { l.step(1 / 60) }; XCTAssertEqual(now()[16], 5, accuracy: 0.05); XCTAssertEqual(now()[8], 2.5, accuracy: 0.05); let was = now(); l.step(1 / 60); XCTAssertEqual(now()[16], was[16], accuracy: 0.01)
        for _ in 0..<600 { l.step(1 / 60) }; XCTAssertFalse(l.resting, "it's still held"); l.letGo(0); var low: Float = 0; for _ in 0..<60 { l.step(1 / 60); low = min(low, now()[16]) }; XCTAssertLessThan(low, -2, "it swings past the middle")
        var n = 0; while !l.resting, n < 900 { l.step(1 / 60); n += 1 }; XCTAssertTrue(l.resting)
    }
    /// The small quick waves go first, as in a real string. If they lasted, a touched line would look jagged.
    func testARingingLineTurnsSmooth() {
        let l = Lines(1); l.pluck(0, at: 0.2, pull: 6); var a = [Float](repeating: 0, count: Lines.points)
        func rough() -> Float { l.offsets(0, 0, swing: 0, &a); let top = max(0.001, a.map(abs).max()!); return (1..<Lines.points - 1).map { abs(a[$0 - 1] - 2 * a[$0] + a[$0 + 1]) }.max()! / top }
        let sharp = rough(); var later: Float = 0; for i in 0..<90 { l.step(1 / 60); if i > 60 { l.offsets(0, 0, swing: 0, &a); if a.map(abs).max()! > 0.8 { later = max(later, rough()) } } }; XCTAssertLessThan(later, sharp / 3)
    }
    func testThicknessIsMemoryAndMovementIsWork() {
        let w = stride(from: 0.1, through: 64, by: 0.5).map { Lines.width(gb: $0, total: 64) }; XCTAssertEqual(w, w.sorted())
        XCTAssertEqual(Lines.width(gb: 1, total: 64), 1.45, accuracy: 0.001)
        XCTAssertGreaterThan(Lines.width(gb: 13, total: 16) - Lines.width(gb: 13, total: 64), 3)       // a runaway
        XCTAssertEqual(Lines.swing(load: 0), 0.12); XCTAssertEqual(Lines.swing(load: 100), 4.6); XCTAssertGreaterThan(Lines.swing(load: 40), Lines.swing(load: 10))
    }
    func testTextIsReadableInEveryFinish() {
        for f in Finish.allCases { let c = f.colors
            for (n, x) in [("ink", c.ink), ("quiet", c.quiet), ("heavy", c.heavy), ("very heavy", c.veryHeavy)] { XCTAssertGreaterThanOrEqual(Finish.contrast(x, c.ground), 4.5, "\(f) \(n)") }
            for (n, x) in [("ink", c.ink), ("quiet", c.quiet)] { XCTAssertGreaterThanOrEqual(Finish.contrast(x, c.deep), 4.5, "\(f) \(n) on deep") }
            for (n, x) in [("felt", c.felt), ("heavy", c.heavy), ("very heavy", c.veryHeavy)] { XCTAssertGreaterThanOrEqual(Finish.contrast(x, c.deep), 3, "\(f) \(n) as a mark on the time record") }
            XCTAssertGreaterThanOrEqual(Finish.contrast(c.ink, c.card), 4.5, "\(f) ink on card") }
    }
    func testEmberIsNeverAChoice() {
        XCTAssertEqual(Finish.pick("ember", dark: true), .black); XCTAssertEqual(Finish.pick("system", dark: false), .stone)
        XCTAssertEqual(Finish.pick("navy", dark: false), .navy); XCTAssertEqual(Finish.pick("navy", dark: false, critical: true), .ember)
    }
}
