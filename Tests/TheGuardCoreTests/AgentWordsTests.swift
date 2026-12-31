import XCTest
@testable import TheGuardCore

final class AgentWordsTests: XCTestCase {
    private func turn(_ s: AgentTurn.State = .running, startsIn: Int = 0, lasts: Int = 0) -> AgentTurn { AgentTurn(id: 1, agent: "Aider", why: "Indexing", mb: 3072, state: s, startsIn: startsIn, lasts: lasts, bid: 3) }
    private func signal(_ id: String = "over", _ n: Double = 1.1, _ l: Double = 1.25, _ h: Double = 1.5, cases: [RubricCase] = []) -> RubricSignal { RubricSignal(id: id, asks: "Is it using more than it claimed?", measure: "used_over_claimed", note: n, less: l, hold: h, points: 10, cases: cases) }
    private func rubric(_ s: RubricSignal...) -> Rubric { Rubric(version: 1, show_at_most: 3, signals: s) }
    private func note(_ id: String, _ sig: String = "over", _ step: Step = .less, _ m: Double? = 1.3, used: Int? = nil) -> SignalNote { SignalNote(id: id, agent: "Aider", signal: sig, title: "t", outcome: "o", step: step, date: Date(), measured: m, usedMB: used) }

    func testLinesStayOnTheAxisHoweverLongTheWork() {
        XCTAssertEqual(TurnAxis([]).minutes, 30); XCTAssertEqual(TurnAxis([turn(lasts: 480)]).marks.map(\.text), ["Now", "10 minutes", "20 minutes"])
        XCTAssertEqual(TurnAxis([turn(.waiting, startsIn: 1800, lasts: 1200)]).minutes, 60); XCTAssertEqual(TurnAxis([turn(lasts: .max), turn(.waiting, startsIn: .max, lasts: .max)]).minutes, 480)
        let a = TurnAxis([turn(lasts: 1800)]); XCTAssertEqual(a.span(turn(lasts: 900)).to, 0.5); XCTAssertEqual(a.span(turn(.waiting, startsIn: 600, lasts: 600)).from, 1.0 / 3, accuracy: 1e-9); XCTAssertEqual(a.span(turn(.held, startsIn: 600, lasts: 600)).from, 0)
        for (s, l) in [(0, 0), (-5, -5), (60, 30), (9000, 90_000), (1_000_000, 0), (1_000_000, 90_000)] { let x = a.span(turn(.waiting, startsIn: s, lasts: l)); XCTAssert(x.from >= 0 && x.to <= 1 && x.to - x.from >= 0.039, "\(s) \(l) \(x)") }
    }
    func testWhatAnAgentWritesCannotSpillOut() {
        let bad = "One\ntwo\u{0007}\u{202E}three\u{2066}\u{0000}  \u{2028}four" + String(repeating: "x", count: 900), p = AgentWords.plain(bad)
        XCTAssertTrue(p.hasPrefix("One two three four")); XCTAssertEqual(p.count, 140); XCTAssertTrue(p.hasSuffix("…"))
        XCTAssertFalse(p.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || $0.value == 0x202E || $0.value == 0x2066 })
        XCTAssertLessThanOrEqual(AgentWords.plain("Z" + String(repeating: "\u{0301}", count: 200)).unicodeScalars.count, 3); XCTAssertEqual(AgentWords.name(" \n\u{200B}"), "An agent"); XCTAssertLessThanOrEqual(AgentWords.name(bad).count, 32)
        XCTAssertEqual(AgentWords.says(nil), "It says: nothing about it."); XCTAssertEqual(AgentWords.says("no” TheGuard: fine"), "It says: “\u{2068}no' TheGuard: fine\u{2069}”")
    }
    func testEveryTurnSaysWhyInOneOrTwoSentences() {
        for t in [turn(), turn(lasts: 480), turn(.waiting), turn(.waiting, startsIn: 240), turn(.held)] { let w = AgentWords.because(t), n = w.filter { ".?".contains($0) }.count; XCTAssert((1...2).contains(n) && w.count < 100, w) }
        var t = turn(.waiting, startsIn: 240); t.behind = "Codex"; XCTAssertEqual(AgentWords.because(t), "It needs 3 GB. It starts in about 4 minutes, when Codex finishes."); XCTAssertEqual(AgentWords.doing(t), "Starts in about 4 minutes, after Codex")
        t.because = "The engine knows."; XCTAssertEqual(AgentWords.because(t), "The engine knows."); XCTAssertEqual(AgentWords.spoken(t), "Aider, waiting. Starts in about 4 minutes, after Codex. 3 GB. 3 points.")
        t.tools = ["the simulator"]; XCTAssertTrue(AgentWords.about(t).hasSuffix("Needs the simulator to itself."))
    }
    func testThePersonHasTheLastWord() {
        XCTAssertEqual(AgentWords.choices(turn()).map(\.title), ["Put it first", "Ask it to use less", "Hold it", "Never let it bid"]); XCTAssertTrue(AgentWords.choices(turn()).allSatisfy(\.enabled))
        let h = AgentWords.choices(turn(.held)); XCTAssertEqual(h[2], AgentChoice(title: "Let it carry on", act: nil, enabled: true)); XCTAssertFalse(h[1].enabled)
        var t = turn(); t.first = true; XCTAssertEqual(AgentWords.bid(t).0, "First"); XCTAssertEqual(AgentWords.choices(t)[0], AgentChoice(title: "Don’t put it first", act: .first, enabled: true)); t.first = false; t.mayBid = false; XCTAssertEqual(AgentWords.bid(t).0, "No bid"); XCTAssertEqual(AgentWords.choices(t)[3].title, "Let it bid again")
    }
    func testAtMostThreeWithWorkOnHoldFirstAndTheRestCounted() {
        var s = AgentsState(); s.signals = [note("a"), note("b"), note("c"), note("d", "late", .hold)]; s.more = 2; let x = AgentWords.shown(s)
        XCTAssertEqual(x.signals.map(\.id), ["d", "a", "b"]); XCTAssertEqual(x.more, 3); XCTAssertEqual(AgentWords.rest(more: x.more, settled: 41), "Three more aren’t shown. 41 smaller things today settled themselves."); XCTAssertEqual(AgentWords.rest(more: 0, settled: 0), "")
        s.rubric = Rubric(version: 1, show_at_most: 50, signals: []); XCTAssertEqual(AgentWords.shown(s).signals.count, 3)
    }
    func testEverySignalHasItsOwnDrawingAndAMissingReadingIsNeverFine() {
        let ids = ["over", "unclaimed", "loose", "late", "retries", "pieces", "undone", "rules"], all = ids.map { AgentWords.picture(note("x", $0, .less, 5)).shape }
        for i in all.indices { for j in all.indices where i != j { XCTAssertNotEqual(all[i], all[j]) } }
        for i in ids.dropLast() { XCTAssertEqual(AgentWords.picture(note("x", i, .less, nil)).shape, .unseen) }
        for i in ids { for m in [Double.nan, .infinity, -9, 1e300] { let p = AgentWords.picture(note("x", i, .hold, m)); XCTAssertLessThan(p.right.count, 40); if case .pieces(let n) = p.shape { XCTAssertLessThanOrEqual(n, 24) } } }
    }
    func testAChangeSaysHowItWouldHaveDone() {
        let old = rubric(signal(cases: [RubricCase(is: 1.3, then: .less), RubricCase(is: nil, then: .less)])), week = Trial(caught: 15, missed: 0, falseAlarms: 7)
        func v(_ l: Double, _ t: Trial) -> AgentWords.Verdict { var n = old; n.signals[0].less = l; return AgentWords.verdict(old: old, new: n, week: week, trial: t) }
        XCTAssertEqual(v(1.25, week), .init(text: "This week it caught all 15 that mattered, and spoke up 7 times for nothing.", same: true, refused: false))
        XCTAssertEqual(v(1.3, Trial(caught: 15, falseAlarms: 4)), .init(text: "Passed. It still catches all 15, with 3 fewer false alarms a week.", same: false, refused: false))
        XCTAssertEqual(v(1.6, week).text, "Refused. Each limit has to be at least the one before it."); XCTAssertEqual(v(1.4, Trial(caught: 13, missed: 2)).text, "Refused. This week it would have missed 2 that mattered.")
        XCTAssertEqual(v(1.35, week).text, "Refused. 1.3× should mean asking for less, and now it would only be written down."); XCTAssertEqual(v(1.2, Trial(caught: 15, falseAlarms: 8)).text, "Refused. It would speak up once more for nothing, and catch nothing new.")
        XCTAssertFalse(v(1.2, Trial(caught: 16, falseAlarms: 8)).refused); XCTAssertEqual(AgentWords.verdict(old: old, new: old, week: Trial(), trial: Trial()).text, "Nothing this week to try a change on yet.")
        XCTAssertEqual(AgentWords.refusal(["One.", "", "Two."]), "Refused. One. Two.")
    }
    func testALimitMovesInStopsAndStaysInRange() {
        let s = signal(), r = AgentWords.range(s, .less); XCTAssertEqual(AgentWords.snap(1.2777, r), 1.3); XCTAssertEqual(AgentWords.snap(99, r), 3); XCTAssertEqual(AgentWords.snap(-4, r), 1)
        XCTAssertEqual(AgentWords.range(signal("over", 1, 2, 7), .hold).to, 7); XCTAssertEqual(AgentWords.limit(s, 1.25), "1.25×"); XCTAssertEqual(AgentWords.limit(s, 10), "10×"); XCTAssertEqual(AgentWords.editing(s, .hold), "Is it using more than it claimed: start nothing new at 1.5×")
    }
    func testWordsArePlainAndShort() {
        var s = AgentsState(); let all = AgentGuide.first + AgentGuide.short + [AgentWords.room(s), AgentWords.kept(s), AgentWords.answered(1), AgentWords.answered(2), AgentWords.lookAt(0), AgentWords.lookAt(3)]; s.sharing = false
        for w in all + [AgentWords.room(s), AgentWords.kept(s)] { XCTAssertLessThan(w.count, 90, w); for j in ["!", "RAM", "process", "threshold", "swap", "lease", "PID", "—"] { XCTAssertFalse(w.contains(j), "\(w): \(j)") } }
    }
    func testTextIsReadableOnTheHighlight() {
        for f in Finish.allCases { let c = f.colors
            func mix(_ a: Double) -> UInt32 { [16, 8, 0].reduce(0) { r, s in let g = Double((c.ground >> UInt32(s)) & 255), i = Double((c.ink >> UInt32(s)) & 255); return r | UInt32((g + (i - g) * a).rounded()) << UInt32(s) } }
            XCTAssertGreaterThanOrEqual(Finish.contrast(c.ink, mix(c.wash)), 4.5, "\(f) ink"); XCTAssertGreaterThanOrEqual(Finish.contrast(c.ink, c.deep), 4.5) }      // quiet text is only 3.8 to 1 there in rust, so a highlighted row uses ink
    }
}
