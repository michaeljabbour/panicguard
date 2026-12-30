import XCTest
@testable import TheGuardCore

/// What the sessions add up to. Every program, port and session here is made up.
final class InsightTests: XCTestCase {
    let t = 1_800_000_000

    func testTheNewestReportOfALimitStands() {
        func l(_ minutes: Int, _ used: Double, _ resets: Int?, _ seen: Int) -> PlanLimit { PlanLimit(source: "Claude", minutes: minutes, used: used, resets: resets, seen: seen) }
        let x = PlanLimit.latest([l(300, 40, t + 3600, t - 900), l(300, 64, t + 3600, t - 10), l(10_080, 30, t + 86_400, t - 50)], now: t)
        XCTAssertEqual(x.map(\.used), [64, 30]); XCTAssertEqual(PlanLimit.tightest(x, now: t)?.used, 64)
        XCTAssertEqual(PlanLimit.latest([l(300, 99, t - 1, t - 20)], now: t), [], "it has started again since, and nothing is known about the new one")
        XCTAssertEqual(PlanLimit.latest([l(300, 99, nil, t - 4000)], now: t), []); XCTAssertEqual(PlanLimit.latest([l(300, 99, t + 90 * 86_400, t)], now: t), [], "that can't be a time it resets")
    }
    func testAllowancesBecomeLimits() throws {
        func a(_ more: String) throws -> Allowance { try JSONDecoder().decode(Allowance.self, from: Data(#"{"provider":"Codex","slot":"work","bucket":"spark","seen":\#(t),\#(more)}"#.utf8)) }
        let l = try XCTUnwrap(PlanLimit(a(#""minutes":10080,"remaining":20,"reset":\#(t + 400_000),"history":[[\#(t - 1200),30],[\#(t - 2400),40]]"#)))
        XCTAssertEqual(l.source, "Codex · work · spark"); XCTAssertEqual(l.title, "Weekly limit"); XCTAssertEqual(l.used, 80); XCTAssertEqual(l.runsOut, t + 2400)
        XCTAssertEqual(l.words(t), "Resets in 4 days, may run out in 40 min"); XCTAssertTrue(l.ahead(t))
        XCTAssertNil(PlanLimit(try a(#""minutes":0,"spent":4,"history":[]"#)), "credits have no end to measure against")
        let open = try XCTUnwrap(PlanLimit(a(#""minutes":0,"remaining":70,"reset":\#(t + 9_000_000),"history":[]"#)))
        XCTAssertEqual(PlanLimit.latest([open], now: t), [open]); XCTAssertEqual(open.title, "Current limit"); XCTAssertNil(open.elapsed(t)); XCTAssertFalse(open.ahead(t))
    }
    func testALimitUsedFasterThanItsTimeSaysSo() {
        let l = PlanLimit(source: "Claude", minutes: 300, used: 64, resets: t + 9000, seen: t)       // half its time has gone
        XCTAssertEqual(l.elapsed(t)!, 0.5, accuracy: 0.001); XCTAssertTrue(l.ahead(t)); XCTAssertEqual(l.words(t), "Resets in 2 h 30 min, going faster than the time")
        var calm = l; calm.used = 55; XCTAssertFalse(calm.ahead(t)); calm.resets = nil; XCTAssertFalse(calm.ahead(t)); XCTAssertEqual(calm.words(t), "Reset time not reported")
        let week = PlanLimit(source: "Claude", minutes: 10_080, used: 70, resets: t + 86_400, seen: t); XCTAssertEqual(PlanLimit.tightest([l, week], now: t), l, "the one that runs out first")
    }
    func testWhoWaitedLongestComesFirst() {
        let q = AgentNeed.queue([.init(id: "a", name: "a", kind: .failures, since: t - 900), .init(id: "b", name: "b", kind: .approval, since: t - 60), .init(id: "c", name: "c", kind: .approval, since: t - 600)])
        XCTAssertEqual(q.map(\.id), ["c", "b", "a"]); XCTAssertEqual(q[0].words(t), "Waited 10 min for approval"); XCTAssertFalse(AgentNeed(id: "d", name: "d", kind: .limited, since: t).calls)
    }
    func testTheMenuBarSaysBoth() {
        let both = BarSigns.of(.calm, needs: 2, watching: 1, limit: 95, context: 95)
        XCTAssertEqual(both.signs.map(\.symbol), ["bubble.left.fill", "eye.fill"]); XCTAssertEqual(both.signs.map(\.text), ["2", "1"]); XCTAssertEqual(both.says, "2 agents need you. 1 app uses your microphone, camera or screen")
        XCTAssertEqual(BarSigns.of(.calm, needs: 0, watching: 0, limit: 91.6, context: 99).signs.map(\.text), ["91%"]); XCTAssertEqual(BarSigns.of(.calm, needs: 0, watching: 0, limit: 50, context: 92).signs.map(\.text), ["92%"])
        XCTAssertEqual(BarSigns.of(.critical, needs: 3, watching: 2, limit: 99, context: 99).signs, [], "nothing competes with an emergency"); XCTAssertEqual(BarSigns.of(.warning, needs: 12, watching: 0, limit: nil, context: nil).signs[0].text, "9+")
        XCTAssertEqual(BarSigns.of(.calm, needs: 0, watching: 0, limit: 89, context: 89).signs, [])
    }
    func testAProviderIsOnlyBlamedForSeveral() {
        func r(_ s: String, _ state: String, _ ago: Int = 10) -> ProviderState.Report { .init(source: s, state: state, seen: t - ago) }
        let x = ProviderState.of([r("Claude", "limited"), r("Claude", "retry"), r("Claude", "tool"), r("Codex", "limited"), r("Codex", "failure"), r("Amplifier", "done"), r("Claude", "limited", 5000)], now: t)
        XCTAssertEqual(x.map(\.source), ["Claude", "Codex"]); XCTAssertTrue(x[0].trouble); XCTAssertEqual(x[0].sessions, 3); XCTAssertFalse(x[1].trouble, "a failed tool is not the provider's doing")
    }
    func testANightIsSummedUp() {
        func n(_ e: String, _ k: Int, _ mb: Int = 100) -> SessionNote { SessionNote(i: "a", s: "Claude", e: e, k: k, mb: mb, f: "theguard") }
        let states = ["tool", "done", "done", "tool", "approval", "approval", "approval", "failure", "done"], m = states.enumerated().map { SessionMoment(t: t + $0 * 60, x: [n($1, 1000 * ($0 + 1), 100 + $0)]) }
        let s = SessionStory.all(m); XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].name, "theguard · Claude"); XCTAssertEqual(s[0].turns, 2); XCTAssertEqual(s[0].waits, 1); XCTAssertEqual(s[0].waited, 120); XCTAssertEqual(s[0].failures, 1); XCTAssertEqual(s[0].tokens, 8000); XCTAssertEqual(s[0].peakMB, 108)
        XCTAssertEqual(s[0].words, "2 turns finished, waited 2 min for you, 1 failure or retry, 8K tokens, up to 108 MB")
        XCTAssertEqual(SessionStory.summary(s, helpers: 1, crashes: 0), "1 session worked and finished 2 turns. 1 reported failures or retries. 1 helper is still running after its agent closed.")
        XCTAssertEqual(SessionStory.summary([], helpers: 0, crashes: 0), "No agent session reported in this time.")
    }
    func testWhetherALimitStoppedTheWork() {
        let end = t + 1800
        let m = (0..<60).map { i -> SessionMoment in
            let at = t + i * 60, short = at < end ? LimitNote(s: "Claude", m: 300, u: min(100, 80 + i * 2), r: end + i % 3) : LimitNote(s: "Claude", m: 300, u: 3, r: end + 18_000)
            return SessionMoment(t: at, x: [SessionNote(i: "a", s: "Claude", e: (11..<29).contains(i) ? "limited" : "tool"), SessionNote(i: "b", s: "Codex", e: "limited")], l: i % 2 == 1 ? nil : [LimitNote(s: "Claude", m: 10_080, u: 40 + i / 10, r: t + 400_000), short])
        }
        let c = LimitStory.all(m), clock = { "+\(($0 - self.t) / 60)" }; XCTAssertEqual(c.count, 2); XCTAssertEqual(c[0].full, t + 600); XCTAssertEqual(c[0].held, 1, "a Codex session isn't held up by Claude's limit"); XCTAssertEqual(c[0].title, "Claude · 5-hour limit")
        XCTAssertEqual(c[0].words(now: t + 3600, clock: clock), "Used up by +10. Started again at +30. 1 session was rate limited meanwhile."); XCTAssertTrue(c[0].words(now: t + 700, clock: clock).contains("Starts again at"))
        XCTAssertEqual(c[1].minutes, 10_080); XCTAssertEqual(c[1].words(now: t, clock: clock), "Highest recorded use was 45%."); XCTAssertTrue(SessionStory.summary(SessionStory.all(m), limits: c, helpers: 0, crashes: 0).contains("The Claude 5-hour limit was used up."))
    }
    func testACalmReadingEndsASlowdownAndAMissingOneDoesNot() {
        func n(_ v: [(Int, Int)]) -> Int { Slowdown.find(v.map { Sample(t: t + $0.0, m: $0.1, p: 1, s: 0, c: 20, g: 0, h: 0, u: nil) }, []).count }
        XCTAssertEqual(n([(0, 95), (60, 10), (120, 95)]), 0); XCTAssertEqual(n([(0, 95), (120, 95)]), 1)
    }
    func testASlowdownNamesWhatGrewBeforeIt() {
        let v = (0..<30).map { i in Sample(t: t + i * 60, m: i < 20 ? 40 : 92, p: i < 20 ? 1 : 2, s: 0, c: 20, g: 0, h: 0, u: nil) }
        let m = (0..<30).map { i in SessionMoment(t: t + i * 60, x: [SessionNote(i: "a", s: "Claude", e: "tool", mb: i < 15 ? 500 : 4596, f: "site"), SessionNote(i: "b", s: "Codex", e: "done", mb: 3000)]) }
        let s = Slowdown.find(v, m); XCTAssertEqual(s.count, 1); XCTAssertTrue(s[0].memory); XCTAssertEqual(s[0].session, "a"); XCTAssertEqual(s[0].title, "Memory ran low for 9 min"); XCTAssertEqual(s[0].detail, "site · Claude changed most in the ten minutes before: up 4.0 GB, while running a tool.")
        XCTAssertEqual(Slowdown.find(v, [])[0].detail, "Nothing in the record grew much in the ten minutes before.")
    }
    private var programs: [Running] {
        func r(_ p: Int32, _ up: Int32, _ n: String, _ mb: UInt64, _ a: [String] = []) -> Running { Running(pid: p, ppid: up, name: n, bytes: mb << 20, args: a) }
        return [r(10, 1, "claude", 300), r(11, 10, "npm", 40, ["npm", "exec", "@playwright/mcp@latest"]), r(12, 11, "node", 200, ["node", "/x/node_modules/@playwright/mcp/cli.js", "--token=secret"]), r(13, 10, "swift-build", 900), r(14, 13, "swiftc", 500), r(15, 13, "swiftc", 450),
                r(20, 1, "claude", 300), r(21, 20, "npm", 40, ["npm", "exec", "@playwright/mcp@latest"]), r(22, 21, "node", 100, ["node", "/x/node_modules/@playwright/mcp/cli.js"]), r(30, 1, "vim", 5, ["vim", "notes about mcp server.txt"])]
    }
    private let two: [(pid: Int32, name: String)] = [(10, "site · Claude"), (20, "theguard · Claude")]
    func testWorkersAreTracedToTheirSession() {
        let w = WorkerTree.of(two, programs, before: [10: 1890]); XCTAssertEqual(w.map(\.pid), [10, 20]); XCTAssertEqual(w[0].kinds.map(\.name), ["swiftc", "swift-build", "node", "npm"]); XCTAssertEqual(w[0].kinds[0].count, 2); XCTAssertEqual(w[0].totalMB, 2390); XCTAssertEqual(w[0].grewMB, 500); XCTAssertNil(w[1].grewMB)
        XCTAssertEqual(WorkerTree.of(two + [(pid: 10, name: "other · Claude")], programs)[0].name, "site · Claude and 1 more")
    }
    func testTheSameServerTwiceIsCounted() {
        let s = ToolServer.find(programs, sessions: two); XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].name, "@playwright/mcp"); XCTAssertEqual(s[0].copies, 2, "npm and what it starts are one copy"); XCTAssertEqual(s[0].mb, 380); XCTAssertEqual(s[0].spareMB, 140); XCTAssertEqual(s[0].users, ["site · Claude", "theguard · Claude"])
    }
    func testNothingSecretOfACommandIsKept() {
        XCTAssertEqual(ToolServer.name(["python", "-m", "mcp_server_git"]), "mcp_server_git"); XCTAssertEqual(ToolServer.name(["uvx", "mcp-server-fetch@1.2"]), "mcp-server-fetch"); XCTAssertEqual(ToolServer.name(["/opt/bin/github-mcp-server", "stdio"]), "github-mcp-server")
        for a in [["node", "https://mcp.example/secret"], ["node", "KEY=mcp-secret"], ["node", "--header", "x mcp secret"], ["bash"], []] { XCTAssertNil(ToolServer.name(a), "\(a)") }
    }
    func testAPortHeldTwiceIsAClash() {
        let p = OpenPort.parse("p10\ncnode\nf12\nn127.0.0.1:3000\np20\ncpython\nf3\nn*:3000\nf4\nn[::1]:3000\np30\ncpostgres\nf5\nn127.0.0.1:5432\nf6\nn[::1]:5432\nnbroken\n")
        XCTAssertEqual(p.map(\.port), [3000, 5432]); XCTAssertTrue(p[0].clash); XCTAssertFalse(p[1].clash, "one program on two addresses is not a clash"); XCTAssertEqual(p[0].words, "node (10) and python (20)"); XCTAssertEqual(p[1].words, "postgres (30), this computer only")
    }
    func testUseWithoutAskingIsPointedOut() {
        var x = SharedTool(name: "Simulator", users: [.init(name: "Simulator", session: "site · Claude")], holders: ["Codex"], waiting: ["Amplifier"]); XCTAssertTrue(x.outside)
        XCTAssertEqual(x.words, "In use: Simulator, started by site · Claude. Reserved by Codex. Amplifier is waiting."); x.holders = ["Claude"]; XCTAssertFalse(x.outside); x.users = []; XCTAssertFalse(x.outside)
        XCTAssertEqual(SharedTool(name: "Graphics", users: [.init(name: "Ollama", share: 80)]).words, "In use: Ollama (80%). Nobody reserved it.")
    }
    func testTheDiskIsComparedWithLastTime() {
        let d = DiskPlace.compare([.init(name: "A", kind: .cache, mb: 900), .init(name: "B", kind: .build, mb: 5000), .init(name: "C", kind: .log, mb: 0)], [.init(name: "B", kind: .build, mb: 3976)], at: t - 7200)
        XCTAssertEqual(d.map(\.name), ["B", "A"]); XCTAssertEqual(d[0].words(t), "Up 1.0 GB in 2 h"); XCTAssertEqual(d[1].words(t), "First measurement")
    }
    func testAFolderIsANameAndNothingElse() {
        XCTAssertEqual(Insight.folder("theguard"), "theguard"); XCTAssertNil(Insight.folder("/Users/someone/theguard")); XCTAssertNil(Insight.folder("C:\\x")); XCTAssertNil(Insight.folder(" \n")); XCTAssertEqual(Insight.folder("a\u{202E}b\n"), "ab"); XCTAssertEqual(Insight.folder(String(repeating: "x", count: 90))?.count, 48)
        XCTAssertEqual([5, 125, 3700, 7200, 90_000, 400_000].map(Insight.span), ["5 s", "2 min", "1 h 1 min", "2 h", "25 h", "4 days"])
    }
}

extension InsightTests {
    func testWhoIsOnTheSimulatorAndTheGraphics() {
        let all = [Running(pid: 10, ppid: 1, name: "claude", bytes: 0), Running(pid: 11, ppid: 10, name: "simctl", bytes: 0), Running(pid: 12, ppid: 1, name: "Simulator", bytes: 0), Running(pid: 13, ppid: 1, name: "ollama", bytes: 0)]
        var t = AgentTurn(id: 1, agent: "Codex", why: "", mb: 1, state: .running), w = AgentTurn(id: 2, agent: "Gemini", why: "", mb: 1, state: .waiting); t.tools = ["the simulator"]; w.tools = ["gpu"]
        let x = SharedTool.find(all, gpu: [13: 70, 10: 2], sessions: [(10, "site · Claude")], turns: [t, w])
        XCTAssertEqual(x.map(\.words), ["In use: Simulator, started by site · Claude. Reserved by Codex.", "In use: ollama (70%). Nobody reserved it. Gemini is waiting."]); XCTAssertEqual(x.map(\.outside), [true, true])
    }
    func testWhichFoldersAreMeasured() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent("tg-disk-\(UUID().uuidString)").path; defer { try? fm.removeItem(atPath: home) }
        for d in ["work/site/node_modules", "work/site/src", "work/site/.git/worktrees/a", "work/site-a", ".cache", "other/node_modules"] { try fm.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        try (home + "/work/site-a/.git\n").write(toFile: home + "/work/site/.git/worktrees/a/gitdir", atomically: true, encoding: .utf8); try "gitdir: \(home)/work/site/.git/worktrees/a\n".write(toFile: home + "/work/site-a/.git", atomically: true, encoding: .utf8)
        XCTAssertEqual(DiskPlaces.list(home: home, folders: [home + "/work/site/src", home, "/"]).map(\.name), ["Tool caches", "site · node_modules", "site-a · worktree of site"], "the home folder itself is never taken for a project")
        XCTAssertEqual(DiskPlaces.trees(home + "/work/site-a", fm), [home + "/work/site-a"])
    }
}

extension InsightTests {
    func testOnlyWhatCanSlowAgentsIsMarked() {
        let calm = Conditions(power: .plugged, saving: false, virtualMachine: false, processors: .init(8, of: 8), diskMB: .init(200_000, of: 500_000), proxy: false, translated: [], clock: -40, moved: [], up: 3 * 86_400); XCTAssertFalse(calm.rows.contains { $0.matters || !$0.why.isEmpty })
        let bad = Conditions(power: .battery, saving: true, virtualMachine: true, processors: .init(2, of: 8), diskMB: .init(3_000, of: 500_000), proxy: true, translated: ["Codex"], clock: -7200, moved: ["OpenAI"], up: 20 * 86_400).rows; XCTAssertTrue(bad.allSatisfy { $0.matters && !$0.why.isEmpty }); XCTAssertEqual(bad[1].is, "2 of 8"); XCTAssertEqual(bad.map(\.is).suffix(4), ["OpenAI changed", "2 hours behind", "Codex", "20 days ago"])
        XCTAssertTrue(Conditions(power: .unknown, saving: nil, virtualMachine: nil, processors: nil, diskMB: nil, proxy: nil).rows.allSatisfy { ["Unknown", "Not compared yet"].contains($0.is) && !$0.matters }, "not knowing is said, and isn't a no")
        let found = Conditions.look(), here = found.all; XCTAssertEqual(found.rows.count, found.translated == nil ? 8 : 9); XCTAssertNotNil(found.up); XCTAssertEqual(Set(here.map(\.id)).count, here.count);
        for n in ["Model", "System", "Cores", "Installed", "Available now"] { XCTAssertTrue(found.parts.contains { $0.name == n }, n) }
        XCTAssertNotEqual(here.first { $0.name == "Free disk space" }?.is, "Unknown"); XCTAssertFalse(here.contains { $0.is.contains("://") })
    }
    func testProvidersInTheHostsFile() {
        XCTAssertEqual(Conditions.moved("127.0.0.1 localhost\n# 1.2.3.4 api.openai.com\n10.0.0.1\tproxy API.Anthropic.com. claude.ai # api.x.ai\r\n::1 api.openai.com.example.org\n10.0.0.2 api.x.ai"), ["Anthropic", "xAI"])
        XCTAssertEqual(Conditions.moved(""), [])
    }
    func testTheClockIsComparedWithAnAnswer() {
        XCTAssertEqual(Clock.moment("Thu, 01 Jan 1970 00:01:00 GMT"), 60); XCTAssertEqual(Clock.moment("Wed, 30 Dec 2026 17:20:26 GMT"), 1_798_651_226); XCTAssertNil(Clock.moment("yesterday"))
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        Clock.hear(f.string(from: Date().addingTimeInterval(-600))); XCTAssertEqual(Double(Clock.ahead() ?? 0), 600, accuracy: 3); Clock.hear(nil); Clock.hear("nonsense"); XCTAssertEqual(Double(Clock.ahead() ?? 0), 600, accuracy: 3)
        Clock.hear(f.string(from: Date())); XCTAssertEqual(Double(Clock.ahead() ?? 99), 0, accuracy: 3)
    }
    func testWhichProgramIsAnAgent() {
        XCTAssertEqual(Inside.agent("claude", []), "Claude"); XCTAssertEqual(Inside.agent("node", ["node", "--no-warnings", "/opt/homebrew/bin/gemini"]), "Gemini"); XCTAssertEqual(Inside.agent("node", ["node", "/u/lib/node_modules/@openai/codex/bin/run.js"]), "Codex")
        XCTAssertNil(Inside.agent("node", ["node", "/Users/me/codex/server.js"]), "a project named after one isn't one"); XCTAssertNil(Inside.agent("vim", ["vim", "claude"])); XCTAssertNil(Inside.agent("node", ["node"]))
        XCTAssertEqual(Inside.tidy("Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz"), "Intel Core i9-9980HK")
    }
}
