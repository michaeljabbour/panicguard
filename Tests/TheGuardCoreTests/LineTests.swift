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
            XCTAssertGreaterThanOrEqual(Finish.contrast(c.ink, c.card), 4.5, "\(f) ink on card") }
    }
    func testEmberIsNeverAChoice() {
        XCTAssertEqual(Finish.pick("ember", dark: true), .black); XCTAssertEqual(Finish.pick("system", dark: false), .stone)
        XCTAssertEqual(Finish.pick("navy", dark: false), .navy); XCTAssertEqual(Finish.pick("navy", dark: false, critical: true), .ember)
    }
}
