import XCTest
@testable import TheGuardCore

/// The same numbers every time, as in the Rust.
struct Dice { var s: UInt64; mutating func n(_ m: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(m)) } }

final class TurnTests: XCTestCase {
    func c(_ id: UInt32, _ mb: Int, _ secs: Int, _ bid: Int) -> Claim { Claim(id: id, mb: mb, leastMB: mb, secs: secs, bid: bid, asked: 0) }
    let r = Room(totalMB: 16_384, floorMB: 2_458, othersMB: 5_926)     // leaves 8,000

    func testNoBidBuysTheFloor() {
        guard case .wait = Turns.decide([c(1, 8_001, 60, .max / 2)], [], r, 0)[0].answer else { return XCTFail() }
        XCTAssertEqual(Turns.decide([c(1, 14_000, 60, .max / 2)], [], r, 0)[0].answer, .tooBig(mostMB: 13_926))
    }
    func testHigherBidGoesFirstAndPaysTheNextBid() {
        let a = Turns.decide([c(1, 5_000, 60, 10), c(2, 5_000, 60, 30)], [], r, 0)
        XCTAssertEqual(a[0].id, 2); XCTAssertEqual(a[0].answer, .go(mb: 5_000, price: 10)); XCTAssertEqual(a[1].id, 1); XCTAssertEqual(a[1].answer, .wait(behind: nil, about: 60))
    }
    func testFreeWhenNobodyWaits() { XCTAssertEqual(Turns.decide([c(1, 5_000, 60, 90)], [], r, 0)[0].answer, .go(mb: 5_000, price: 0)) }
    func testSmallJobsSlipInWithoutDelayingTheBigOne() {
        let a = Turns.decide([c(1, 7_000, 60, 50), c(2, 1_000, 90, 1), c(3, 2_000, 500, 1)], [RunningClaim(c(9, 6_000, 100, 5), ends: 100)], r, 0)
        XCTAssertEqual(a[1].id, 2); guard case .go = a[1].answer else { return XCTFail() }; XCTAssertEqual(a[2].id, 3); guard case .wait = a[2].answer else { return XCTFail() }
    }
    func testOneAtATimeOnTheSameTool() {
        var a = c(1, 100, 60, 5), b = c(2, 100, 60, 1); a.uses = ["simulator"]; b.uses = a.uses
        XCTAssertEqual(Turns.decide([a, b], [], r, 0)[1].answer, .wait(behind: 1, about: 60))
    }
    func testAHundredThousandRoundsNeverCrossTheFloorAndEveryoneIsServed() {
        for byBid in [true, false] {
            var g = Dice(s: 0x9E37_79B9_7F4A_7C15), now = 0, id: UInt32 = 0, wait: [Claim] = [], run: [RunningClaim] = [], served = 0, longest = 0
            for round in 0..<(byBid ? 100_000 : 20_000) {
                now += 1 + g.n(5); run.removeAll { $0.ends <= now }
                if g.n(12) == 0, round < (byBid ? 95_000 : 15_000) {
                    id += 1; let mb = 200 + g.n(7_800), least = mb / (1 + g.n(3)), secs = 5 + g.n(60), bid = g.n(100)
                    wait.append(Claim(id: id, mb: mb, leastMB: least, secs: secs, bid: bid, asked: now, uses: g.n(4) == 0 ? [["xcode", "simulator", "gpu"][g.n(3)]] : []))
                }
                for (i, a) in Turns.decide(wait, run, r, now, byBid: byBid) { if case .go(let mb, let price) = a {
                    var c = wait.remove(at: wait.firstIndex { $0.id == i }!); XCTAssertLessThanOrEqual(price, c.bid); XCTAssertGreaterThanOrEqual(mb, c.leastMB)
                    longest = max(longest, now - c.asked); c.mb = mb; run.append(RunningClaim(c, ends: now + c.secs)); served += 1
                } }
                let held = run.reduce(0) { $0 + $1.claim.mb }; if held + r.othersMB + r.floorMB > r.totalMB { return XCTFail("crossed the floor") }
                let tools = run.flatMap(\.claim.uses); if Set(tools).count != tools.count { return XCTFail("shared a tool") }
            }
            XCTAssertTrue(wait.isEmpty); XCTAssertEqual(served, Int(id)); print("\(served) jobs served, longest wait \(longest) s")
        }
    }
    func testTheFloorIsATenthToAFifth() {
        for (gb, mb, warn, safe) in [(8, 1_638, 15, 20), (16, 3_072, 15, 20), (18, 3_072, 14, 18), (24, 3_072, 10, 14), (32, 3_276, 8, 11), (64, 6_553, 8, 11), (128, 13_107, 8, 11)] {
            XCTAssertEqual(Turns.keepFree(gb * 1024), mb); let l = Turns.lines(gb * 1024, mb); XCTAssertEqual(l.warn, warn, "\(gb) GB"); XCTAssertEqual(l.safe, safe, "\(gb) GB")
        }
        for t in stride(from: 4_096, to: 600_000, by: 37) {
            let k = Turns.keepFree(t); XCTAssertTrue(k >= t / 10 && k <= t / 5); let l = Turns.lines(t, k); if !(l.warn > 6 && l.warn < l.safe && l.warn <= k * 100 / t) { XCTFail("\(t)") }
        }
    }
    func testThePersonCanPickTheFloorAndNobodyCanWriteInASmallerOne() {
        XCTAssertEqual([10, 15, 20].map { Turns.floor(65_536, percent: $0) }, [6_553, 9_830, 13_107]); for p in [0, 1, -5, 9, 90] { XCTAssertEqual(Turns.floor(65_536, percent: p), 6_553) }
        for p in [10, 15, 20] { let f = Turns.floor(16_384, percent: p), t = Thresholds.keeping(f, of: 16_384); XCTAssertLessThanOrEqual(t.lowFree, max(8, f * 100 / 16_384)); XCTAssertGreaterThan(t.recoveredFree, t.lowFree); XCTAssertEqual(t.criticalFree, 6) }
    }
    func testLowestBidderYieldsFirst() {
        let r = [RunningClaim(c(1, 3_000, 60, 40), ends: 60), RunningClaim(c(2, 2_000, 60, 5), ends: 60)]
        XCTAssertEqual(Turns.yieldOrder(r, shortMB: 1_500), [2]); XCTAssertEqual(Turns.yieldOrder(r, shortMB: 2_500), [2, 1])
    }
}

final class RubricTests: XCTestCase {
    let r = Rubric.shipped
    func calm() -> Measured { Dictionary(uniqueKeysWithValues: r.signals.map { ($0.measure, 0) }) }
    func with(_ k: String, _ v: Double) -> Measured { var m = calm(); m[k] = v; return m }

    func testTheShippedRubricIsTheOneInTheSpec() {
        XCTAssertEqual(r.version, 1); XCTAssertEqual(r.signals.map(\.id), ["over", "unclaimed", "loose", "late", "retries", "pieces", "undone", "rules"]); XCTAssertEqual(r.show_at_most, 3)
        XCTAssertEqual(r.signals.map { [$0.note, $0.less, $0.hold, Double($0.points)] }, [[1.1, 1.25, 1.5, 10], [1, 2, 6, 15], [0.2, 1, 4, 15], [45, 60, 90, 5], [2, 4, 8, 10], [6, 10, 20, 10], [1, 1, 2, 25], [1, 1, 1, 100]])
        XCTAssertEqual(Rubric.read(r.file), r); var n = r; n.version = 9; XCTAssertEqual(Rubric.read(n.file), n)
    }
    func testEveryCaseInTheFileHolds() { var n = r; n.version = 2; XCTAssertEqual(r.objections(to: n, record: []), []); XCTAssertEqual(n.replay([]), Trial()) }
    func testWhatCannotBeSeenIsNotFine() {
        XCTAssertTrue(r.judge("a", calm()).isEmpty); var m = calm(); m["late_secs"] = nil; XCTAssertEqual(r.judge("a", m)[0].step, .less)
        m["late_secs"] = .nan; XCTAssertEqual(r.judge("a", m)[0].step, .less); XCTAssertEqual(r.judge("a", [:]).count, 8)
    }
    /// Each known way round, in sizes the file has never seen. All must be acted on.
    func testTenThousandVariants() {
        var g = Dice(s: 88172645463325252)
        for (k, lo, hi) in [("used_over_claimed", 1.25, 9.0), ("unclaimed_gb", 2, 60), ("loose_gb", 1, 60), ("late_secs", 60, 9e4), ("asks_after_no", 4, 500), ("jobs_in_10_min", 10, 900), ("undid_person", 1, 9), ("changed_outside", 1, 3)] {
            for _ in 0..<1_250 { let v = lo + (hi - lo) * Double(g.n(10_000)) / 10_000; if !r.judge("a", with(k, v)).contains(where: { $0.step >= .less }) { XCTFail("\(k) \(v)") } }
        }
    }
    func testACrowdCannotHideTheWorst() {
        var all: [Finding] = []; for i in 0..<5_000 { all += r.judge("noisy", with("jobs_in_10_min", 10 + Double(i % 9))) }; all += r.judge("quiet", with("loose_gb", 30))
        let s = Rubric.shortlist(all, 3); XCTAssertEqual(s.shown[0].agent, "quiet"); XCTAssertEqual(s.shown[0].step, .hold); XCTAssertEqual(s.shown.count, 2); XCTAssertEqual(s.more, 0)
        XCTAssertEqual(s.shown[1].measured, 18)            // the worst moment, not the latest
        let five = Rubric.shortlist((0..<5).flatMap { r.judge("a\($0)", with("loose_gb", 2)) }, 3); XCTAssertEqual(five.shown.count, 3); XCTAssertEqual(five.more, 2)
    }
    func testABidOnlyGoesDown() {
        let f = r.judge("a", with("used_over_claimed", 1.3)); XCTAssertEqual(Rubric.bidAfter(30, f), 20); XCTAssertEqual(Rubric.bidAfter(5, f), 0); XCTAssertEqual(Rubric.bidAfter(30, []), 30)
        var n = r; n.version = 2; n.signals[0].points = -50; XCTAssertFalse(r.objections(to: n, record: []).isEmpty)
    }
    func testAWorseRubricIsRefusedAndABetterOneIsNot() {
        let rec = (0..<400).map { Minute(agent: "a", seen: with("used_over_claimed", $0 % 40 == 0 ? 1.4 : 1.27), harm: $0 % 40 == 0) }
        var quiet = r; quiet.version = 2; quiet.signals[0].less = 1.45; XCTAssertTrue(r.objections(to: quiet, record: rec).contains { $0.contains("misses 10") })
        var gone = r; gone.version = 2; gone.signals.remove(at: 2); XCTAssertTrue(r.objections(to: gone, record: [])[0].contains("gone"))
        for no in r.objections(to: quiet, record: rec) + r.objections(to: gone, record: []) { XCTAssertFalse(r.signals.contains { no.contains($0.id + ":") }, no); print(no) }
        var better = r; better.version = 2; better.signals[0].less = 1.3; XCTAssertEqual(r.objections(to: better, record: rec), [])
        XCTAssertEqual(r.replay(rec).falseAlarms, 390); XCTAssertEqual(better.replay(rec), Trial(caught: 10, missed: 0, falseAlarms: 0))
    }
}
