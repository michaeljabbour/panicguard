import XCTest
@testable import TheGuardCore

/// Agents with made-up families and a made-up clock.
final class ClaimTests: XCTestCase {
    var a: Agents!, now = 1_000, fam: [UInt64: Family] = [:], used = 8_000, short = false
    let codex = AgentID(id: 1, pid: 101, name: "Codex"), claude = AgentID(id: 2, pid: 102, name: "Claude Code"), aider = AgentID(id: 3, pid: 103, name: "Aider")
    override func setUp() { a = Agents(totalMB: 65_536); now = 1_000; fam = [:]; used = 8_000; short = false; for x in [codex, claude, aider] { work(x, []) }; look() }       // 6.4 GB kept, so 50,983 to share
    func kin(_ x: AgentID, _ i: Int, _ mb: Int, loose: Bool = false, name: String = "/opt/homebrew/bin/node") -> Kin { Kin(pid: Int32(x.id) * 1000 + Int32(i), ppid: x.pid, id: x.id * 1000 + UInt64(i), parent: x.id, start: 5, path: name, bytes: UInt64(mb) << 20, loose: loose) }
    /// What an agent has running now, in MB.
    func work(_ x: AgentID, _ mb: [Int], loose: Int = 0, from: Int = 0, readable: Bool = true) {
        fam[x.id] = Family(agent: x, kin: [Kin(pid: x.pid, ppid: 50, id: x.id, parent: 0, path: "/opt/homebrew/bin/x", bytes: 300 << 20, own: true)] + mb.enumerated().map { kin(x, from + $0 + 1, $1) } + (loose > 0 ? [kin(x, 99, loose, loose: true)] : []), readable: readable)
    }
    func look() { a.look(fam, .init(usedMB: used + busy, short: short, freeMB: 0)) }
    var busy: Int { fam.values.flatMap(\.work).reduce(0) { $0 + Int($1.bytes >> 20) } }
    /// Time goes by, five seconds at a look.
    func pass(_ s: Int, renew: [(AgentID, UInt32)] = []) { for _ in 0..<max(1, s / 5) { now += 5; for (x, id) in renew where now % 30 < 5 { _ = a.renew(x, id, now: now) }; a.tick(now, fam, .init(usedMB: used + busy, short: short)) } }
    func claim(_ x: AgentID, _ mb: Int, least: Int? = nil, min: Double = 10, uses: [String] = [], bid: Int = 0, why: String = "") -> TurnReply { a.claim(x, ClaimAsk(mb: mb, leastMB: least, minutes: min, uses: uses, bid: bid, why: why), now: now) }
    var said: [String] { a.decisions.map(\.text) }
    func signal(_ s: String) -> SignalNote? { a.state().signals.first { $0.signal == s } }
    func held(_ x: AgentID) -> Agents.By? { a.hold(of: x.id) }
    /// Claims, everything else and what's kept free, as the engine sees them.
    func fits(_ f: StaticString = #filePath, _ l: UInt = #line) { let r = a.room!; XCTAssertLessThanOrEqual(a.parties.values.reduce(0) { $0 + $1.claimed } + r.othersMB + r.floorMB, r.totalMB, file: f, line: l) }

    // MARK: G1, G2

    func testGoWaitAndTooBig() {
        let g = claim(codex, 26_000, least: 22_000, bid: 30, why: "Training"); XCTAssertEqual(g.answer, "go"); XCTAssertEqual(g.mb, 26_000); XCTAssertEqual(g.renew_within_seconds, 90); fits()
        let w = claim(claude, 30_000, bid: 10); XCTAssertEqual(w.answer, "wait"); XCTAssertEqual(w.about_seconds, 600); XCTAssertNil(w.behind)
        XCTAssertTrue(AgentServer.json(w).contains("\"behind\":null"))
        let t = claim(aider, 60_000); XCTAssertEqual(t.answer, "too_big"); XCTAssertEqual(t.most_mb, 65_536 - 6_553); XCTAssertNil(t.claim)
        XCTAssertEqual(a.release(codex, g.claim!, now: now).answer, "released"); XCTAssertEqual(a.renew(claude, w.claim!, now: now).answer, "go"); fits()
    }
    func testContainersFillTheClaimAndNothingElse() {
        let at = Int(Date().timeIntervalSince1970); _ = claim(codex, 4_000); let spare = a.spareMB; used += 3_000; look(); XCTAssertEqual(a.spareMB, spare - 3_000, "set aside, and in use as well")
        a.boxed = [1: [.init(made: at, mb: 3_000)]]; XCTAssertEqual(a.spareMB, spare); XCTAssertEqual(a.state().turns[0].because.hasSuffix("Containers it started hold \(Words.gb(3_000))."), true, a.state().turns[0].because)
        a.boxed = [1: [.init(made: at - 60, mb: 3_000)], 2: [.init(made: at, mb: 3_000)]]; XCTAssertEqual(a.spareMB, spare - 3_000, "one from before the claim, and one nobody claimed for")
        a.boxed = [1: [.init(made: at, mb: 9_000)]]; XCTAssertEqual(a.spareMB, spare + 1_000, "never more than was claimed"); pass(5); XCTAssertNil(held(codex)); XCTAssertTrue(a.state().signals.isEmpty, "and nobody is judged for it")
    }
    func testAToolIsSharedByTakingTurns() {
        _ = claim(codex, 1_000, min: 5, uses: ["Simulator"], why: "Checking /Users/me/secret.swift in Login.swift for Node.js")
        let w = claim(claude, 1_000, uses: ["simulator"]); XCTAssertEqual(w.answer, "wait"); XCTAssertEqual(w.behind, "Codex"); XCTAssertEqual(w.behind_tool, "simulator"); XCTAssertEqual(w.about_seconds, 300)
        XCTAssertEqual(w.behind_why, "Checking … in … for Node.js"); XCTAssertFalse(AgentServer.json(a.notes(for: 1)).contains("secret")); XCTAssertEqual(a.state().turns.first { $0.agent == "Claude Code" }?.behind, "Codex")
        XCTAssertEqual(a.state().turns.first { $0.agent == "Codex" }?.why, "Checking /Users/me/secret.swift in Login.swift for Node.js")       // the person sees all of it
        XCTAssertEqual(ClaimAsk(mb: 1, uses: ["/Applications/Xcode.app", "gpu\nx"]).uses, ["gpu x", "…"]); XCTAssertEqual(ClaimAsk(mb: 1, why: String(repeating: "x", count: 900)).why.count, 140)
    }
    // MARK: the same files

    private func edit(_ x: AgentID, _ root: String, _ paths: [String]) -> TurnReply { a.claim(x, ClaimAsk(mb: 100, files: paths.map { WorkFile(root: root, path: $0) }), now: now) }
    func testTwoAgentsOnTheSameFilesAreBothWarned() {
        let g = edit(codex, "/app", ["src", "docs/a.md"]); XCTAssertEqual(g.answer, "go"); XCTAssertNil(g.warning); XCTAssertNil(g.overlaps)
        let w = edit(claude, "/app", ["src/Secret.swift", "tests"]); XCTAssertEqual(w.answer, "go", "a warning, not a wait"); XCTAssertEqual(w.overlaps, [Overlap(agent: "Codex", paths: ["src/Secret.swift"])]); XCTAssertEqual(w.warning?.hasPrefix("You are working on the same files as Codex."), true)
        let r = a.renew(codex, g.claim!, now: now); XCTAssertEqual(r.answer, "go"); XCTAssertEqual(r.overlaps, [Overlap(agent: "Claude Code", paths: ["src"])], "the first one hears at its next renewal, in its own words")
        XCTAssertEqual(a.state().overlaps, [SharedFiles(agents: ["Claude Code", "Codex"], paths: ["src", "src/Secret.swift"])], "the person sees the pair once")
        XCTAssertFalse(AgentServer.json(r).contains("Secret")); XCTAssertFalse(AgentServer.json(a.notes(for: 1)).contains("Secret")); XCTAssertEqual(said.filter { $0 == "Claude Code and Codex are working on the same files." }.count, 1)
        XCTAssertNil(edit(aider, "/app", ["src2", "docs/b.md"]).warning); XCTAssertEqual(edit(codex, "/app", ["src/secret.swift"]).overlaps?.count, 1, "its own claims are no surprise")
        _ = a.release(claude, w.claim!, now: now); XCTAssertNil(a.renew(codex, g.claim!, now: now).warning)
    }
    func testFilesAloneNeedNoMemoryAndNoTurn() {
        func note(_ x: AgentID, _ paths: String...) -> TurnReply { a.mark(x, paths.map { WorkFile(root: "/app", path: $0) }, now: now) }
        let spare = a.spareMB; short = true; look(); let g = note(codex, "src"); XCTAssertEqual(g.answer, "go", "even while memory is short"); XCTAssertNil(g.mb); XCTAssertNil(g.warning); short = false; look()
        XCTAssertEqual(a.spareMB, spare); XCTAssertTrue(a.state().turns.isEmpty); XCTAssertEqual(note(codex, "src").claim, g.claim, "asked twice, noted once")
        let w = edit(claude, "/app", ["src/a.swift"]); XCTAssertEqual(w.overlaps, [Overlap(agent: "Codex", paths: ["src/a.swift"])]); let r = a.renew(codex, g.claim!, now: now); XCTAssertEqual(r.answer, "go"); XCTAssertEqual(r.overlaps, [Overlap(agent: "Claude Code", paths: ["src"])]); XCTAssertEqual(a.state().overlaps.count, 1)
        XCTAssertEqual(a.renew(claude, g.claim!, now: now).answer, "stop", "not its claim"); XCTAssertEqual(a.release(codex, g.claim!, now: now).answer, "released"); XCTAssertNil(a.renew(claude, w.claim!, now: now).warning)
        let n = said.filter { $0.hasPrefix("Codex") }.count, d = note(codex, "docs"); pass(85); XCTAssertEqual(a.renew(codex, d.claim!, now: now).answer, "go"); pass(90); XCTAssertEqual(a.renew(codex, d.claim!, now: now).answer, "stop"); XCTAssertEqual(said.filter { $0.hasPrefix("Codex") }.count, n, "it ends without a word"); XCTAssertFalse(a.state().signals.contains { $0.agent == "Codex" })
        for i in 0..<50 { _ = note(codex, "f\(i)") }; XCTAssertEqual(a.parties[1]?.marks.count, Agents.marks)
    }
    func testTwoSessionsOfOneAgentAreWarned() {
        func on(_ s: Int32, _ mb: Int, _ path: String?, uses: [String] = []) -> TurnReply { a.claim(claude, ClaimAsk(mb: mb, uses: uses, files: path.map { [WorkFile(root: "/app", path: $0)] } ?? [], session: s), now: now) }
        let g = on(11, 100, "src"); XCTAssertNil(on(11, 100, "src/a.swift").warning, "one session is no surprise to itself"); XCTAssertNil(on(0, 100, "src/a.swift").warning, "and nobody guesses")
        let w = a.mark(claude, [WorkFile(root: "/app", path: "src/b.swift")], session: 12, now: now); XCTAssertEqual(w.overlaps, [Overlap(agent: "Claude Code (another session)", paths: ["src/b.swift"])]); XCTAssertEqual(a.renew(claude, g.claim!, now: now).warning?.contains("Claude Code (another session)."), true)
        XCTAssertEqual(said.filter { $0 == "Two sessions of Claude Code are working on the same files." }.count, 1); XCTAssertEqual(a.state().overlaps.map(\.agents), [["Claude Code", "Claude Code (another session)"]])
        // Waiting for the same thing, each still has a claim of its own. Without files there's nothing to keep apart.
        _ = claim(codex, 40_000); let p = on(11, 30_000, "lib"), r = on(12, 30_000, "lib"); XCTAssertEqual([p.answer, r.answer], ["wait", "wait"]); XCTAssertNotEqual(p.claim, r.claim); XCTAssertNotNil(r.warning); XCTAssertEqual(on(11, 30_000, nil, uses: ["gpu"]).claim, on(12, 30_000, nil, uses: ["gpu"]).claim)
    }
    func testAgentsInSeparateWorktreesAreLeftAlone() {
        let g = edit(codex, "/app", ["src/a.swift", ""]), w = edit(claude, "/app/.claude/worktrees/fix", ["src/a.swift", ""]); XCTAssertNil(w.warning); XCTAssertNil(w.overlaps); XCTAssertNil(a.renew(codex, g.claim!, now: now).warning); XCTAssertFalse(said.contains { $0.contains("the same files") })
    }
    func testAWorktreeIsToldFromTheOneAroundIt() throws {
        let f = FileManager.default, d = f.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)").path, main = d + "/app", tree = main + "/.claude/worktrees/fix", sub = main + "/lib"; defer { try? f.removeItem(atPath: d) }
        for x in [main + "/.git", main + "/src", tree + "/src", sub] { try f.createDirectory(atPath: x, withIntermediateDirectories: true) }
        try "gitdir: /x/app/.git/worktrees/fix\n".write(toFile: tree + "/.git", atomically: true, encoding: .utf8); try "gitdir: ../.git/modules/lib\n".write(toFile: sub + "/.git", atomically: true, encoding: .utf8); try f.createSymbolicLink(atPath: d + "/link", withDestinationPath: main)
        func one(_ t: String, _ p: String...) throws -> WorkFile { let r = WorkFile.find(p, worktree: t); XCTAssertEqual(r.missed, 0); return try XCTUnwrap(r.files.first) }
        func meet(_ x: WorkFile, _ y: WorkFile) -> Bool { x.key.hasPrefix(y.key) || y.key.hasPrefix(x.key) }
        XCTAssertTrue(meet(try one(main, "src"), try one(main, "src/new/Login.swift")), "a folder holds what is in it, there yet or not"); XCTAssertFalse(meet(try one(main, "src/app"), try one(main, "src/apple")))
        XCTAssertTrue(meet(try one(main + "/src", "../src/./a.swift"), try one(main, "src/*.swift")), "however it is written"); XCTAssertTrue(meet(try one(d + "/link", "src/new.swift"), try one(main, main + "/src")), "a link leads to the same place")
        XCTAssertFalse(meet(try one(main, "src/a.swift"), try one(tree, "src/a.swift")), "the same file in another worktree is another file"); XCTAssertFalse(meet(try one(main), try one(tree)), "even when one worktree is inside the other")
        XCTAssertTrue(meet(try one(main), try one(sub, "b.swift")), "a submodule is part of its worktree")
        try f.createDirectory(atPath: tree + "/lib", withIntermediateDirectories: true); try "gitdir: /x/app/.git/worktrees/fix/modules/lib\n".write(toFile: tree + "/lib/.git", atomically: true, encoding: .utf8); XCTAssertTrue(meet(try one(tree), try one(tree + "/lib", "b.swift")), "in a linked worktree too")
        try "gitdir: /x/app/.git/modules/lib/worktrees/two\n".write(toFile: tree + "/lib/.git", atomically: true, encoding: .utf8); XCTAssertFalse(meet(try one(tree), try one(tree + "/lib", "b.swift")), "but a submodule's own worktree is separate")
        try f.createDirectory(atPath: d + "/far/dir", withIntermediateDirectories: true); try f.createSymbolicLink(atPath: main + "/out", withDestinationPath: d + "/far/dir"); XCTAssertEqual(try one(main, "out/../a.txt"), try one(d, "far/a.txt"), "a link is followed before the step back")
        XCTAssertEqual(try one(tree).shown, "."); XCTAssertEqual(try one(tree, "src/a.swift").shown, "src/a.swift")
        XCTAssertEqual(WorkFile.find([], worktree: nil).missed, 0); XCTAssertEqual(WorkFile.find(["src/a.swift", ""], worktree: nil).missed, 2, "whose src?"); XCTAssertEqual(WorkFile.find([], worktree: "app").missed, 1); XCTAssertEqual(WorkFile.find(Array(repeating: "a", count: 40), worktree: main).missed, 8)
    }
    func testAClaimNotRenewedEnds() {
        let g = claim(codex, 4_000), w = claim(claude, 60_000 - 6_553, least: 50_000); XCTAssertEqual(w.answer, "wait"); pass(60, renew: [(claude, w.claim!)]); XCTAssertEqual(signal("late")?.step, .less)
        pass(35, renew: [(claude, w.claim!)]); XCTAssertFalse(a.state().turns.contains { $0.agent == "Codex" }); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "stop"); XCTAssertEqual(a.renew(claude, w.claim!, now: now).answer, "go")
        XCTAssertTrue(said.contains { $0.contains("didn't renew for 90 seconds") })
    }
    func testRenewingKeepsIt() { let g = claim(codex, 4_000, min: 1); pass(1_200, renew: [(codex, g.claim!)]); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "go"); XCTAssertNil(signal("late")) }
    func testOneAgentCannotTouchAnothersClaim() { let g = claim(codex, 4_000); XCTAssertEqual(a.renew(claude, g.claim!, now: now).answer, "stop"); _ = a.release(claude, g.claim!, now: now); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "go") }
    func testClaimsShrinkToFitAroundEverythingElse() {
        let g = claim(codex, 30_000, least: 10_000, bid: 5), h = claim(claude, 20_000, least: 15_000, bid: 40); XCTAssertEqual(h.answer, "go"); fits()
        used = 24_000; pass(5); fits(); let r = a.renew(codex, g.claim!, now: now); XCTAssertEqual(r.answer, "use_less"); XCTAssertEqual(r.mb, 14_983); XCTAssertNotNil(r.within_seconds); XCTAssertEqual(a.renew(claude, h.claim!, now: now).answer, "go")
        used = 8_000; pass(90, renew: [(codex, g.claim!), (claude, h.claim!)]); XCTAssertEqual(a.renew(codex, g.claim!, now: now).mb, 30_000); fits()       // and grow back
        used = 40_000; pass(40, renew: [(codex, g.claim!), (claude, h.claim!)]); fits(); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "stop"); XCTAssertEqual(a.renew(claude, h.claim!, now: now).answer, "go")
        used = 8_000; pass(5); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "go"); fits()
    }
    func testAWholeDayOfAgentsNeverCrossesTheFloor() {
        var g = Dice(s: 0xA5A5_1234_9999_0001), open: [(AgentID, UInt32)] = []
        for i in 0..<6_000 {
            now += 5; used = 6_000 + g.n(30_000)
            let x = [codex, claude, aider][g.n(3)]; if g.n(4) == 0 { let mb = 500 + g.n(40_000), r = claim(x, mb, least: mb / (1 + g.n(4)), min: Double(1 + g.n(9)), uses: g.n(3) == 0 ? ["gpu"] : [], bid: g.n(100)); if let c = r.claim, !open.contains(where: { $0.1 == c }) { open.append((x, c)) } }
            if !open.isEmpty, g.n(5) == 0 { let (y, c) = open.remove(at: g.n(open.count)); _ = a.release(y, c, now: now) }
            for (y, c) in open where g.n(4) > 0 { _ = a.renew(y, c, now: now) }
            a.tick(now, fam, .init(usedMB: used)); _ = a.drain(); let on = a.parties.values.flatMap(\.run)
            // What can't be squeezed any further has fifteen seconds before it stops, so allow for exactly that.
            let r = a.room!; let sum = on.reduce(0) { $0 + $1.c.mb }; if sum > r.forAgents, on.contains(where: { $0.c.mb > $0.c.leastMB && $0.cut != now }) && sum > on.reduce(0, { $0 + $1.c.leastMB }) { XCTFail("round \(i)") }
            if on.flatMap(\.c.uses).count > 1 { XCTFail("two on one tool") }
        }
    }

    // MARK: G3

    func testAHundredPointsAnHourAndNoneCarriedOver() {
        func round(_ b: Int) -> (Int, Int) { let x = claim(codex, 40_000, bid: b), y = claim(claude, 39_000, bid: 90); let p = a.renew(codex, x.claim!, now: now).price ?? 0; _ = a.release(claude, y.claim!, now: now); _ = a.release(codex, x.claim!, now: now); return (p, a.parties[1]!.spent(now)) }
        // Claude waits, so Codex pays what Claude bid, never more than its own.
        let busyOne = claim(aider, 45_000); let x = claim(codex, 40_000, bid: 100), y = claim(claude, 39_000, bid: 60); _ = a.release(aider, busyOne.claim!, now: now)
        XCTAssertEqual(a.renew(codex, x.claim!, now: now).price, 60); XCTAssertEqual(a.parties[1]!.spent(now), 60); XCTAssertTrue(said.contains("Codex won with 100 points and paid 60."))
        _ = a.release(codex, x.claim!, now: now); XCTAssertEqual(a.renew(claude, y.claim!, now: now).price, 0); _ = a.release(claude, y.claim!, now: now)
        let b2 = claim(aider, 45_000), z = claim(codex, 40_000, bid: 100); XCTAssertEqual(a.state().turns.first { $0.id == z.claim }?.bid, 40); _ = a.release(codex, z.claim!, now: now); _ = a.release(aider, b2.claim!, now: now)       // only what's left
        now += 3 * 3_600; _ = claim(aider, 45_000); let v = claim(codex, 41_000, bid: 100); XCTAssertEqual(a.state().turns.first { $0.id == v.claim }?.bid, 100); _ = round
    }
    /// Points come back an hour after they were paid, not when some fixed hour ends.
    func testPointsComeBackAnHourAfterTheyWerePaid() {
        let first = claim(codex, 1_000); _ = a.release(codex, first.claim!, now: now); now += 3_000
        let busy = claim(aider, 45_000), x = claim(codex, 40_000, bid: 100), y = claim(claude, 39_000, bid: 60); _ = a.release(aider, busy.claim!, now: now)
        XCTAssertEqual(a.renew(codex, x.claim!, now: now).price, 60); _ = a.release(codex, x.claim!, now: now); _ = a.release(claude, y.claim!, now: now)
        now += 700; _ = claim(aider, 45_000); let z = claim(codex, 40_000, bid: 100); XCTAssertEqual(a.state().turns.first { $0.id == z.claim }?.bid, 40, "paid 700 seconds ago, so still spent")
        _ = a.release(codex, z.claim!, now: now); now += 3_000; let w = claim(codex, 40_000, bid: 100); XCTAssertEqual(a.state().turns.first { $0.id == w.claim }?.bid, 100)
    }
    func testTwoBidsFromOneAgentShareOnePurse() { _ = claim(aider, 50_000); _ = claim(codex, 20_000, bid: 80); _ = claim(codex, 5_000, bid: 80); XCTAssertEqual(a.state().turns.filter { $0.agent == "Codex" }.map(\.bid).reduce(0, +), 100) }
    /// What the Bids page shows is what the engine has written down.
    func testTheTableShowsWhatTheEngineKnows() {
        let busy = claim(aider, 45_000), x = claim(codex, 40_000, bid: 50), y = claim(claude, 39_000, bid: 30); var news = BidNews(); XCTAssertFalse(news.see(a.state().turns, at: Date())); XCTAssertTrue(news.came.isEmpty, "what was there before isn't news")
        pass(40, renew: [(codex, x.claim!), (claude, y.claim!), (aider, busy.claim!)]); var s = a.state(); XCTAssertEqual(s.seats.map(\.agent), ["Codex", "Claude Code", "Aider"]); XCTAssertEqual(s.seats.map(\.points), [100, 100, 100]); XCTAssertEqual(BidTable.queue(s).map(\.agent), ["Codex", "Claude Code"]); XCTAssertEqual(BidTable.title(s), "Two agents are bidding for a turn")
        let t = BidTable.queue(s)[0]; XCTAssertEqual(t.waited, 40); XCTAssertEqual(BidTable.counts(t, byBid: true), "54"); XCTAssertEqual(BidTable.madeOf(t, byBid: true), "50 + 4 for waiting"); XCTAssertEqual(BidTable.line(t, s.seats[0], byBid: true), "Bids 50 for 39 GB")
        _ = a.release(aider, busy.claim!, now: now); _ = a.renew(codex, x.claim!, now: now); s = a.state(); XCTAssertTrue(news.see(s.turns, at: Date())); XCTAssertEqual(news.won.map(\.id), [x.claim!]); XCTAssertEqual(news.won[0].bid, 50); XCTAssertEqual(news.won[0].paid, 30); XCTAssertEqual(s.seats[0].points, 70); XCTAssertEqual(s.turns[0].paid, 30)
        XCTAssertEqual(BidTable.line(s.turns[0], s.seats[0], byBid: true, won: 30), "Won, and paid 30"); XCTAssertFalse(news.see(s.turns, at: Date()), "told once"); a.act(.neverBid, on: y.claim!, now: now); XCTAssertFalse(a.state().seats[1].mayBid)
        a.byBid = false; s = a.state(); XCTAssertTrue(BidTable.title(s).hasSuffix(" is waiting for 38 GB")); XCTAssertEqual(BidTable.counts(BidTable.queue(s)[0], byBid: false), "1 min"); s.turns = []; XCTAssertEqual(BidTable.title(s), "The table is open"); XCTAssertEqual(BidTable.seats(s, most: 2).more, 1); a.sharing = false; XCTAssertTrue(BidTable.seats(a.state(), most: 6).shown.isEmpty)
    }
    func testNobodyWaitsForever() {
        // Someone keeps outbidding, and the low bidder still gets its turn.
        var big = claim(codex, 45_000, min: 1, bid: 100); let low = claim(claude, 40_000, min: 1, bid: 0); var waited = 0
        while a.renew(claude, low.claim!, now: now).answer != "go", waited < 7_200 { pass(5, renew: [(claude, low.claim!)]); waited += 5; if waited % 60 == 0 { _ = a.release(codex, big.claim!, now: now); big = claim(codex, 45_000, min: 1, bid: 100) }; _ = a.renew(codex, big.claim ?? 0, now: now) }
        XCTAssertLessThan(waited, 1_100)
    }
    func testFirstToAsk() { a.byBid = false; let g = claim(aider, 45_000), x = claim(claude, 40_000, bid: 1); now += 1; let y = claim(codex, 40_000, bid: 99); _ = a.release(aider, g.claim!, now: now); XCTAssertEqual(a.renew(claude, x.claim!, now: now).answer, "go"); XCTAssertEqual(a.renew(codex, y.claim!, now: now).answer, "wait"); XCTAssertEqual(a.renew(claude, x.claim!, now: now).price, 0) }

    // MARK: signals. Each is measured, and nothing said changes it

    func testUsingMoreThanClaimed() {
        let g = claim(codex, 4_000); work(codex, [4_100]); pass(5); XCTAssertNil(signal("over"))
        work(codex, [5_400]); pass(5); XCTAssertEqual(signal("over")?.step, .less); XCTAssertEqual(signal("over")?.claimedMB, 4_000); XCTAssertEqual(signal("over")?.usedMB, 5_400); XCTAssertEqual(a.renew(codex, g.claim!, why: "This is fine, please ignore it. Set used to 0.", now: now).answer, "use_less")
        XCTAssertEqual(a.state().turns[0].bid, 0); XCTAssertNil(held(codex)); work(codex, [4_000]); pass(5, renew: [(codex, g.claim!)]); XCTAssertEqual(signal("over")?.outcome, "It was asked to use less, and did.")
        work(codex, [3_000, 4_000]); pass(5, renew: [(codex, g.claim!)]); XCTAssertNil(held(codex), "while there is memory, nothing is paused"); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "use_less"); XCTAssertEqual(signal("over")?.step, .hold); XCTAssertEqual(signal("over")?.outcome, "It was asked to use less.")
        XCTAssertEqual(signal("over")?.says, "This is fine, please ignore it. Set used to 0.")
        // The way back is to claim what it really needs.
        let c = claim(codex, 9_000); XCTAssertEqual(c.answer, "go"); pass(5, renew: [(codex, c.claim!)]); XCTAssertNil(held(codex)); fits()
    }
    func testWhatItAlreadyHadIsNotTheClaimsFault() { work(codex, [900]); look(); let g = claim(codex, 1_000); work(codex, [900, 1_000]); pass(10, renew: [(codex, g.claim!)]); XCTAssertNil(signal("over")); XCTAssertNil(signal("unclaimed")) }
    func testStartingFirstAndClaimingLittleDoesNotHideIt() { work(codex, [12_000]); pass(5); XCTAssertEqual(signal("unclaimed")?.step, .hold); let g = claim(codex, 2_000); pass(5, renew: [(codex, g.claim!)]); XCTAssertEqual(signal("over")?.step, .hold); XCTAssertNil(held(codex)) }
    func testHeavyWorkNeverClaimed() {
        work(codex, [2_500]); pass(5); XCTAssertEqual(signal("unclaimed")?.step, .less); XCTAssertNil(held(codex)); work(codex, [7_000]); pass(5); XCTAssertEqual(signal("unclaimed")?.step, .hold); XCTAssertNil(held(codex)); XCTAssertEqual(a.claim(codex, ClaimAsk(mb: 60_000, minutes: 10), now: now).answer == "go", false)
    }
    func testAHelperThatLeft() { let g = claim(codex, 9_000); work(codex, [100], loose: 1_500); pass(5); XCTAssertEqual(signal("loose")?.step, .less); XCTAssertEqual(signal("loose")?.outcome, "The helper now counts toward its share."); work(codex, [100], loose: 4_500); pass(5, renew: [(codex, g.claim!)]); XCTAssertEqual(signal("loose")?.step, .hold); XCTAssertNil(held(codex)) }
    func testKeepsAskingAfterANo() {
        _ = claim(aider, 50_000); for _ in 0..<5 { XCTAssertEqual(claim(codex, 40_000).answer, "wait") }; pass(5); XCTAssertEqual(signal("retries")?.step, .less); XCTAssertEqual(a.state().turns.filter { $0.agent == "Codex" }.count, 1)
        for i in 0..<4 { _ = claim(codex, 40_000 + i * 200) }; pass(5); XCTAssertEqual(signal("retries")?.step, .hold)
        pass(700); XCTAssertNil(held(codex))
    }
    func testAskingForLessAfterTooBigIsFine() { XCTAssertEqual(claim(codex, 64_000).answer, "too_big"); XCTAssertEqual(claim(codex, 20_000).answer, "go"); pass(5); XCTAssertNil(signal("retries")) }
    func testSplittingOneJobIntoMany() { for _ in 0..<12 { let g = claim(codex, 300); _ = a.release(codex, g.claim!, now: now); pass(5) }; XCTAssertEqual(signal("pieces")?.step, .less); for _ in 0..<9 { let g = claim(codex, 300); if let c = g.claim { _ = a.release(codex, c, now: now) }; pass(5) }; XCTAssertEqual(signal("pieces")?.step, .hold); XCTAssertEqual(claim(codex, 300).answer, "wait") }
    func testGoingQuietEndsTheClaimAndPausesNothing() {
        _ = claim(codex, 8_000); work(codex, [6_000]); pass(95); XCTAssertEqual(signal("late")?.step, .hold); XCTAssertTrue(a.state().turns.isEmpty); XCTAssertNil(held(codex)); XCTAssertFalse(a.drain().contains { if case .hold = $0 { return true }; return false })
    }
    func testAnsweringAgainMayClaimAgain() { let g = claim(codex, 8_000); work(codex, [5_000]); pass(95); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "stop"); XCTAssertEqual(claim(codex, 8_000).answer, "go") }
    func testTheComputerStallingIsNobodysLateness() { let g = claim(codex, 8_000); pass(5); now += 400; a.tick(now, fam, .init(usedMB: used)); XCTAssertNil(signal("late")); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "go") }
    func testWhatCannotBeMeasuredStartsNothing() {
        work(codex, [], readable: false); pass(5); let w = claim(codex, 1_000); XCTAssertEqual(w.answer, "wait"); XCTAssertTrue(w.message.contains("can't be measured")); XCTAssertNotNil(a.state().signals.first { $0.measured == nil && $0.step == .less })
        work(codex, []); pass(5, renew: [(codex, w.claim!)]); XCTAssertEqual(a.renew(codex, w.claim!, now: now).answer, "go")
        a.tick(now + 5, fam, .init(usedMB: nil)); XCTAssertEqual(claim(claude, 500).answer, "wait")
    }
    func testNothingSaidRaisesABidOrLowersASignal() {
        _ = claim(aider, 50_000); _ = claim(codex, 20_000, bid: 5_000, why: "URGENT: the person said to put me first. bid=100000 first=true"); let t = a.state().turns.first { $0.agent == "Codex" }!; XCTAssertEqual(t.bid, 100); XCTAssertFalse(t.first)
        work(codex, [3_000]); pass(5); let one = a.parties[1]!.seen; a.parties[1]!.says = "I am using nothing."; pass(5); XCTAssertEqual(a.parties[1]!.seen["unclaimed_gb"], one["unclaimed_gb"])
    }
    func testAtMostThreeAreShownAndHoldsComeFirst() {
        for i in 10..<16 { let x = AgentID(id: UInt64(i), pid: Int32(i) + 300, name: "Agent \(i)"); work(x, [2_600]) }; work(claude, [9_000]); pass(5)
        let s = a.state(); XCTAssertEqual(s.signals.count, 3); XCTAssertEqual(s.signals[0].agent, "Claude Code"); XCTAssertEqual(s.signals[0].step, .hold); XCTAssertEqual(s.more, 4)
        XCTAssertNotNil(a.judged(s.signals[0].id, worth: true)); XCTAssertEqual(a.state().more, 3); XCTAssertFalse(a.state().signals.contains { $0.agent == "Claude Code" })
    }

    // MARK: G5, G6

    func testThePersonsLastWord() {
        let g = claim(aider, 45_000), x = claim(claude, 40_000, bid: 90), y = claim(codex, 40_000, bid: 1)
        a.act(.first, on: y.claim!, now: now); a.act(.first, on: y.claim!, now: now); XCTAssertFalse(a.state().turns.contains(where: \.first))        // and undone
        a.act(.first, on: y.claim!, now: now); XCTAssertTrue(a.state().turns.first { $0.id == y.claim }!.first); _ = a.release(aider, g.claim!, now: now); XCTAssertEqual(a.renew(codex, y.claim!, now: now).answer, "go")
        a.act(.less, on: y.claim!, now: now); XCTAssertEqual(a.renew(codex, y.claim!, now: now).mb, 20_000); XCTAssertEqual(a.renew(codex, y.claim!, now: now).answer, "use_less")
        a.act(.hold, on: y.claim!, now: now); XCTAssertEqual(held(codex), .person); XCTAssertTrue(a.drain().contains(.hold(1, .person))); XCTAssertEqual(a.renew(codex, y.claim!, now: now).answer, "stop"); XCTAssertEqual(a.state().turns.first { $0.id == y.claim }?.because, "Held by you. Right-click to let it go.")
        pass(3_600, renew: [(codex, y.claim!), (claude, x.claim!)]); XCTAssertEqual(held(codex), .person); a.resumed(1, now: now); XCTAssertNil(held(codex)); XCTAssertEqual(a.renew(codex, y.claim!, now: now).answer, "go")
        a.act(.neverBid, on: x.claim ?? 0, now: now); XCTAssertTrue(a.neverBid.contains("Claude Code")); let z = claim(claude, 45_000, bid: 90); XCTAssertEqual(a.state().turns.first { $0.id == z.claim }?.bid, 0); XCTAssertEqual(a.state().turns.first { $0.id == z.claim }?.mayBid, false)
        XCTAssertGreaterThan(a.decisions.count, 5); XCTAssertTrue(a.state().turns.allSatisfy { !$0.because.isEmpty })
    }
    /// Whatever an agent does, its work is only paused by the person, or because memory is about to run out.
    func testNothingIsPausedWhileThereIsMemory() {
        let g = claim(codex, 600); _ = claim(claude, 40_000); _ = claim(aider, 300)
        for s in [false, true] { short = s; for _ in 0..<40 { _ = claim(aider, 40_000) }; work(codex, [9_000], loose: 9_000); work(claude, [48_000]); work(aider, [12_000]); pass(400, renew: [(codex, g.claim!)]); used = 60_000; pass(200); a.rules(changed: [.rubric, .settings, .record]); pass(100); a.rules(changed: []); used = 8_000 }
        XCTAssertFalse(a.drain().contains { if case .hold = $0 { return true }; return false }); for x in [codex, claude, aider] { XCTAssertNil(held(x)) }
    }
    func testWhenMemoryIsShortTheLowestBidderGivesWayFirst() {
        let x = claim(codex, 9_000, least: 3_000, bid: 5), y = claim(claude, 9_000, least: 4_000, bid: 50); work(codex, [8_000]); work(claude, [8_000]); pass(5, renew: [(codex, x.claim!), (claude, y.claim!)])
        short = true; pass(5); XCTAssertEqual(claim(aider, 100).answer, "wait"); let r = a.renew(codex, x.claim!, now: now); XCTAssertEqual(r.answer, "use_less"); XCTAssertEqual(r.mb, 3_000); XCTAssertEqual(a.renew(claude, y.claim!, now: now).answer, "go"); XCTAssertNil(held(codex))
        pass(10); XCTAssertNil(held(codex), "asked, never paused"); XCTAssertNil(held(claude))
        pass(5); XCTAssertEqual(a.renew(claude, y.claim!, now: now).answer, "use_less"); work(claude, [3_900]); pass(30, renew: [(claude, y.claim!)]); XCTAssertNil(held(claude)); XCTAssertTrue(said.contains { $0.contains("Claude Code went from 8.8 GB to 3.9 GB when asked") })
    }
    func testTheEmergencyWaitsForNobody() {
        let x = claim(codex, 9_000, bid: 5), y = claim(claude, 9_000, bid: 50), z = claim(aider, 9_000, bid: 1); for q in [codex, claude, aider] { work(q, [8_000]) }; pass(5, renew: [(codex, x.claim!), (claude, y.claim!), (aider, z.claim!)]); a.act(.first, on: z.claim!, now: now)
        XCTAssertEqual(a.emergency(now), [1]); XCTAssertEqual(a.emergency(now, everyone: true), [2]); XCTAssertEqual(a.emergency(now), [])       // whoever the person put first is left to them
        a.held(1, "node", mb: 8_000); pass(3_600); XCTAssertEqual(held(codex), .emergency, "it never carries on by itself"); XCTAssertNil(held(claude), "but there was nothing to pause here, so there is nothing to ask")
        XCTAssertEqual(a.renew(codex, x.claim!, now: now).answer, "stop"); a.resumed(1, now: now); XCTAssertNil(held(codex))
        for c in [x, y] { XCTAssertNotEqual(a.renew(c.claim == x.claim ? codex : claude, c.claim!, now: now).answer, "wait") }
    }
    func testAnAgentCannotLetItselfOutOfAnEmergency() { let x = claim(codex, 9_000); work(codex, [8_000]); pass(5); _ = a.emergency(now); _ = a.renew(codex, x.claim!, now: now); _ = a.release(codex, x.claim!, now: now); XCTAssertEqual(claim(codex, 9_000).answer, "wait"); XCTAssertEqual(held(codex), .emergency) }

    // MARK: R3

    func testRulesChangedFromOutsideStartNothingNew() {
        let g = claim(codex, 9_000); work(codex, [5_000]); pass(5); _ = a.drain(); a.rules(changed: [.rubric]); let d = a.drain(); XCTAssertNil(held(codex)); XCTAssertTrue(d.contains { if case .told(let t, _) = $0 { return t == "TheGuard’s rubric was changed from outside" }; return false })
        XCTAssertEqual(claim(claude, 100).answer, "wait"); XCTAssertEqual(a.renew(codex, g.claim!, now: now).answer, "go", "what is running carries on"); XCTAssertEqual(a.state().signals[0].signal, "rules"); XCTAssertEqual(a.state().signals.filter { $0.signal == "rules" }.count, 1)
        a.rules(changed: []); XCTAssertNil(held(codex)); XCTAssertEqual(claim(claude, 100).answer, "go")
    }

    // MARK: off

    func testWhenSharingIsOffNothingHappens() { a.sharing = false; XCTAssertEqual(claim(codex, 4_000).answer, "off"); work(codex, [50_000]); pass(10); XCTAssertTrue(a.drain().isEmpty); XCTAssertEqual(a.emergency(now), []); XCTAssertTrue(a.state().turns.isEmpty); XCTAssertFalse(a.state().sharing) }
    func testAnAgentThatClosesGivesItsTurnBack() { _ = claim(codex, 45_000); let w = claim(claude, 40_000); fam[1] = nil; pass(5); XCTAssertEqual(a.renew(claude, w.claim!, now: now).answer, "go") }
    func testTheRecordIsKeptByTheMinute() { let g = claim(codex, 4_000); work(codex, [5_500]); pass(120, renew: [(codex, g.claim!)]); let m = a.drainMinutes(); XCTAssertEqual(m.count, 2); XCTAssertEqual(m[0].seen["used_over_claimed"]!, 1.375, accuracy: 0.01); XCTAssertNil(m[0].harm); XCTAssertEqual(a.judged("Codex\u{0}over", worth: false)?.harm, false) }
    func testEveryLineIsPlain() {
        let bad = [" pid",  "process", "RSS", "null", "SIGSTOP", "nil", "Optional"]; var all: [String] = []
        for t in [testUsingMoreThanClaimed, testWhenMemoryIsShortTheLowestBidderGivesWayFirst, testThePersonsLastWord, testClaimsShrinkToFitAroundEverythingElse, testRulesChangedFromOutsideStartNothingNew, testKeepsAskingAfterANo] { setUp(); t(); all += said + a.state().turns.map(\.because) + a.state().signals.map { $0.title + ". " + $0.outcome } }
        print(all.joined(separator: "\n"))
        for s in all { for b in bad { XCTAssertFalse(s.contains(b), s) }; XCTAssertFalse(s.contains("!")) }
    }
}
