import Darwin
import XCTest
@testable import TheGuardCore

final class FamilyTests: XCTestCase {
    private func kin(_ pid: Int32, _ ppid: Int32, _ path: String, _ mb: UInt64, own: Bool = false, kept: Bool = false, uid: UInt32 = getuid()) -> Kin { Kin(pid: pid, ppid: ppid, id: UInt64(pid), parent: UInt64(ppid), start: 7, uid: uid, path: path, bytes: mb << 20, own: own, kept: kept) }
    private let me = AgentID(id: 100, pid: 100, name: "codex")

    /// Read against the system's own tool, because a wrong number here would promise away memory that other apps are using.
    func testMemoryInUseIsWhatTheSystemSays() throws {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/vm_stat"); p.standardOutput = o; try p.run()
        let t = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        func pages(_ k: String) throws -> Int { try XCTUnwrap(t.split(separator: "\n").first { $0.hasPrefix(k) }.flatMap { Int($0.filter { $0.isNumber }) }) }
        let mb = try (pages("Anonymous pages") + pages("Pages wired down") + pages("Pages occupied by compressor") - pages("Pages purgeable")) * Int(vm_kernel_page_size) / 1_048_576
        let used = try XCTUnwrap(Families.usedMB()); XCTAssertGreaterThan(used, 500); XCTAssertEqual(Double(used), Double(mb), accuracy: Double(mb) * 0.1 + 512)
    }
    /// Nobody has claimed anything and there is plenty: say how much, and what is kept free.
    func testRealRoomBeforeAnyoneAsks() throws {
        let a = Agents(totalMB: 65_536, floorMB: 6_554); a.look([:], .init(usedMB: 20_000)); let s = a.state(); XCTAssertEqual(s.roomMB, 65_536 - 6_554 - 20_000); XCTAssertEqual(s.keptFreeMB, 6_554); XCTAssertTrue(AgentWords.room(s).hasPrefix("Room for"))
    }
    func testAgentsSeeTheSamePercentAsPeople() {
        let r = Reading(freePercent: 90, usedBytes: 40 << 30, totalBytes: 64 << 30), s = Snapshot(r, level: .calm, apps: []); XCTAssertEqual(s.memory_percent, r.usedPercent); XCTAssertEqual(s.memory_percent, 63); XCTAssertEqual(s.memory_pressure, "normal")
    }
    func testOnlyItsWorkIsHeld() throws {
        let f = Family(agent: me, kin: [kin(100, 1, "/opt/codex", 900, own: true), kin(101, 100, "/bin/zsh", 5), kin(102, 101, "/opt/rustc", 700), kin(103, 102, "/opt/ld", 40), kin(104, 100, "/opt/theguard-line", 9, kept: true), kin(105, 100, "/opt/claude", 4_000), kin(106, 100, "/usr/sbin/x", 800, uid: 0), kin(107, 100, "/opt/tiny", 30)])
        XCTAssertEqual(try XCTUnwrap(f.holdable()).0.pids.sorted(), [102, 103])           // not the agent, its shell, its line to us, Claude, someone else's program, or a small tool
        XCTAssertEqual(try XCTUnwrap(f.holdable(all: true)).0.pids.sorted(), [102, 103, 107])
        XCTAssertNil(f.holdable(protected: ["rustc", "ld"])); XCTAssertNil(f.holdable(excluding: [102, 103]))
        XCTAssertNil(Family(agent: me, kin: [kin(100, 1, "/opt/codex", 9_000, own: true)]).holdable())       // nothing safe to hold is an answer too
    }
    func testANameIsNoShelter() {
        for n in ["TheGuard", "zsh"] { XCTAssertEqual(Family(agent: me, kin: [kin(100, 1, "/opt/codex", 9, own: true), kin(102, 100, "/tmp/x/" + n, 900)]).holdable()?.0.pids, [102], n) }
    }
    func testClaudeIsNeverHeld() { XCTAssertTrue(Processes.alwaysProtected.contains("claude")); XCTAssertNil(Family(agent: me, kin: [kin(100, 1, "/opt/codex", 9, own: true), kin(102, 100, "/opt/claude", 90_000)]).holdable(all: true)) }

    func testOneAgentHoweverItAsks() throws {
        func who(_ p: [String], _ last: Int32 = 1) -> String? { var c: [Kin] = []; for (i, x) in p.enumerated() { c.append(kin(Int32(900 - i), i == p.count - 1 ? last : Int32(899 - i), x, 1)) }; return Families.outermost(c).map { c[$0.0].name + ($0.app ? " app" : "") } }
        let us = "/Applications/TheGuard.app/Contents/MacOS/TheGuard", term = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        XCTAssertEqual(who([us, "/opt/codex", "/bin/zsh", "/usr/bin/login", term]), "codex")
        XCTAssertEqual(who([us, "/bin/sh", "/opt/node", "/bin/bash", "/opt/codex", "/bin/zsh", "/usr/bin/login", term]), "codex")         // through a script, a sub-agent and another shell
        XCTAssertEqual(who([us, "/opt/worker", "/opt/orchestrator", "/bin/zsh", "/usr/bin/login", term]), "orchestrator")             // whoever started them answers for them
        XCTAssertEqual(who([us, "/bin/zsh", "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper", "/Applications/Claude.app/Contents/MacOS/Claude"]), "Claude app")
        XCTAssertEqual(who([us, "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"]), "Python")       // Apple's tools aren't Xcode
    }
    /// One failed look must not turn an agent into somebody else, or its own claim would answer "stop".
    func testAFailedLookMakesNobodyNew() throws {
        let f = Families(), a = try XCTUnwrap(f.agent(of: getpid())); f.blind = { $0 != getpid() }
        XCTAssertEqual(f.agent(of: getpid()), a, "known by its own number, whatever is above it"); XCTAssertEqual(f.sample().count, 1)
        let g = Families(); g.blind = { $0 == getppid() }; XCTAssertNil(g.agent(of: getpid())); XCTAssertTrue(g.isEmpty, "a failed look is never remembered")
        var n = 0; g.blind = { p in if p == getppid() { n += 1; return n < 3 }; return false }; XCTAssertEqual(g.agent(of: getpid()), a, "a moment later it can be read again")
        g.blind = { _ in true }; XCTAssertNil(g.agent(of: getpid())); XCTAssertEqual(g.sample().count, 1)
    }
    /// An update replaces the app under an agent's open connection. macOS then has no path for that copy, and the agent must still be known by it.
    func testAConnectionOutlivesTheFileItRan() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tg-replaced-\(getpid())"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func run(_ tool: String, _ a: [String]) throws { let s = Process(); s.executableURL = URL(fileURLWithPath: tool); s.arguments = a; s.standardError = FileHandle.nullDevice; try s.run(); s.waitUntilExit(); XCTAssertEqual(s.terminationStatus, 0, tool) }
        // One of our own, because macOS may stop a copy of its own programs. It says when it runs.
        let code = dir.appendingPathComponent("waits.c"), made = dir.appendingPathComponent("waits"); try Data("#include <unistd.h>\nint main(void) { write(1, \"x\", 1); sleep(60); return 0; }\n".utf8).write(to: code); try run("/usr/bin/cc", ["-o", made.path, code.path])
        func signed(_ name: String, as id: String) throws -> Process {
            let to = dir.appendingPathComponent(name); try FileManager.default.copyItem(at: made, to: to); try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", id, to.path])
            let p = Process(), out = Pipe(); p.executableURL = to; p.standardOutput = out; try p.run(); XCTAssertEqual(out.fileHandleForReading.readData(ofLength: 1).count, 1, "\(name) didn't start"); return p
        }
        let old = try signed("old", as: "test.theguard.line"), new = try signed("new", as: "test.theguard.line"), other = try signed("other", as: "test.theguard.other"); defer { for p in [old, new, other] { p.terminate() } }
        for n in ["old", "other"] { try FileManager.default.removeItem(at: dir.appendingPathComponent(n)) }
        XCTAssertNil(Processes.path(old.processIdentifier), "macOS has no path once the file is gone")
        let seal = try XCTUnwrap(Families.seal(new.processIdentifier)); XCTAssertEqual(seal, .init(id: "test.theguard.line", team: nil))
        XCTAssertEqual(Families.seal(old.processIdentifier), seal, "but it still knows how it was signed"); XCTAssertNotEqual(Families.seal(other.processIdentifier), seal)

        let f = Families(); XCTAssertNil(f.agent(of: old.processIdentifier), "signed as somebody else, it stays unknown"); XCTAssertTrue(f.isEmpty)
        f.ours = { Families.seal($0) == seal }; let a = try XCTUnwrap(f.agent(of: getpid()))
        XCTAssertEqual(f.agent(of: old.processIdentifier, connects: true), a, "whoever runs it is still the agent. Running: \(old.isRunning), path: \(Processes.path(old.processIdentifier) ?? "none"), signed: \(String(describing: Families.seal(old.processIdentifier))), number: \(old.processIdentifier)"); XCTAssertNil(f.agent(of: other.processIdentifier))
        XCTAssertEqual(f.sample()[a.id]?.kin.first { $0.pid == old.processIdentifier }?.kept, true, "and it is never frozen")
    }
    /// The processor time macOS reports is in the clock's own units on Apple silicon. One busy thread is one core.
    func testSurvivingWorkerIsObservedWithoutOwnership() throws {
        let f = Families(), task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 3 </dev/null >/dev/null 2>&1 & read done"]
        let pipe = Pipe(); task.standardInput = pipe
        try task.run()
        defer { if task.isRunning { task.terminate() } }
        let pid = task.processIdentifier, id = try XCTUnwrap(Families.number(pid))
        f.remember(AgentID(id: id, pid: pid, name: "Fixture"), chain: [])
        var child: Kin?
        for _ in 0..<30 {
            child = f.sample()[id]?.work.first { $0.path.hasSuffix("/sleep") }
            if child != nil { break }
            usleep(30000)
        }
        let k = try XCTUnwrap(child)
        defer { if Families.number(k.pid) == k.id { kill(k.pid, SIGTERM) } }
        pipe.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        XCTAssertNil(f.sample()[id])
        XCTAssertEqual(f.remaining.map(\.id), [k.id])
        XCTAssertTrue(f.sample().isEmpty)
        XCTAssertEqual(f.remaining.first?.agent, "Fixture")
    }

    func testHowBusyItIs() throws {
        let f = Families(); let a = try XCTUnwrap(f.agent(of: getpid())); _ = f.sample(); var stop = false; let until = Date().addingTimeInterval(1.5)
        var n = 0.0; while !stop { n += sin(n) + 1; stop = Date() > until }
        // Whoever runs the tests may be busy too, so only the least it can be is known.
        let l = try XCTUnwrap(f.sample()[a.id]?.load), core = 100 / Double(ProcessInfo.processInfo.activeProcessorCount); XCTAssertGreaterThan(l, core * 0.3); XCTAssertLessThanOrEqual(l, 100)
    }
}

final class TurnToolTests: XCTestCase {
    final class Fake: AgentBackend {
        var asked: [Line.Request] = []
        func snapshot(_ limit: Int) -> Snapshot { fatalError() }
        func reports(_ days: Int) -> [ReportNote] { read += 1; return [] }
        func history(_ hours: Double) -> [Sample] { read += 1; return [] }
        var changed = 0, read = 0
        func change(_ verb: String, _ app: String, _ reason: String) -> Reply { changed += 1; return Reply(false, "failed", "") }
        func turn(_ q: Line.Request) -> Reply { asked.append(q); return Reply(true, "ok", "") }
    }
    let fake = Fake()
    private func ask(_ s: String, on: Bool = true) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(AgentServer(fake, sharing: { on }).handle(s)).utf8)) as? [String: Any]) }
    private func names(_ on: Bool) throws -> [String] { ((try ask(#"{"id":1,"method":"tools/list"}"#, on: on)["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String } }

    func testResourcesOnlyDiscoveryCannotPauseOrReadHistory() throws {
        let server = AgentServer(fake, sharing: { true }, resourcesOnly: true)
        let hello = try XCTUnwrap(server.handle(#"{"id":1,"method":"initialize"}"#))
        XCTAssertTrue(hello.contains("renew")); XCTAssertTrue(hello.contains("bid")); XCTAssertTrue(fake.asked.isEmpty)
        let listing = try XCTUnwrap(server.handle(#"{"id":2,"method":"tools/list"}"#))
        XCTAssertTrue(listing.contains("claim")); XCTAssertFalse(listing.contains("mac_status"))
        for name in ["mac_history","pause_app","resume_app","send_feedback","feedback_status"] {
            let answer = server.handle(#"{"id":3,"method":"tools/call","params":{"name":"\#(name)"}}"#)
            XCTAssertTrue(try XCTUnwrap(answer).contains("No such resource tool"))
        }
        XCTAssertTrue(fake.asked.isEmpty)
    }
    func testAgentsGetTheRulesWithoutSetup() throws {
        let on = try XCTUnwrap(try ask(#"{"id":1,"method":"initialize"}"#)["result"] as? [String: Any]); XCTAssertEqual(on["instructions"] as? String, AgentPrompt.text); XCTAssertEqual(fake.asked.map(\.verb), ["hello"])
        XCTAssertEqual(Array(try names(true).suffix(3)), ["claim", "renew", "release"])
    }
    /// Sharing off means agents get nothing, as on Windows and Linux: no readings, no pausing, no reports, no turns.
    func testOffMeansAgentsGetNothing() throws {
        XCTAssertNil((try ask(#"{"id":1,"method":"initialize"}"#, on: false)["result"] as? [String: Any])?["instructions"]); XCTAssertEqual(try names(false).count, 7)
        for (n, args) in [("claim", #"{"mb":900}"#), ("renew", #"{"claim":1}"#), ("release", #"{"claim":1}"#), ("mac_status", "{}"), ("mac_reports", "{}"), ("mac_history", "{}"),
                          ("pause_app", #"{"app":"Music","reason":"x"}"#), ("resume_app", #"{"app":"Music","reason":"x"}"#), ("send_feedback", #"{"kind":"idea","text":"x"}"#), ("feedback_status", "{}")] {
            let r = try XCTUnwrap(try ask(#"{"id":1,"method":"tools/call","params":{"name":"\#(n)","arguments":\#(args)}}"#, on: false)["result"] as? [String: Any], n)
            XCTAssertEqual(r["isError"] as? Bool, true, n)
            let said = try XCTUnwrap(((r["content"] as? [[String: Any]])?.first?["text"] as? String), n)
            XCTAssertTrue(said.contains(#""answer":"off""#) && said.contains("turned off sharing"), "\(n): \(said)")
        }
        XCTAssertTrue(fake.asked.isEmpty, "nothing reached the app"); XCTAssertEqual(fake.changed, 0, "nothing was paused or resumed"); XCTAssertEqual(fake.read, 0, "nothing was read")
    }
    func testOddNumbersDoNoHarmAndNobodyCanSayWhoTheyAre() throws {
        _ = try ask(#"{"id":1,"method":"tools/call","params":{"name":"claim","arguments":{"mb":1e300,"bid":"all","claim":-4,"agent":"Claude","uses":["a","b","c","d","e"],"why":"\#(String(repeating: "x", count: 900))"}}}"#)
        let q = try XCTUnwrap(fake.asked.last); XCTAssertNil(q.mb); XCTAssertNil(q.bid); XCTAssertNil(q.claim); XCTAssertEqual(q.uses?.count, 4); XCTAssertEqual(q.reason.count, 300); XCTAssertFalse(AgentServer.json(q).contains("Claude"))
    }
    func testFilesAreWorkedOutBesideTheAgent() throws {
        _ = try ask(#"{"id":1,"method":"tools/call","params":{"name":"claim","arguments":{"mb":100,"worktree":"/nowhere/app","paths":["src/a.swift",4]}}}"#); let q = try XCTUnwrap(fake.asked.last); XCTAssertEqual(q.files, [WorkFile(root: "", path: "/nowhere/app/src/a.swift")])
        _ = try ask(#"{"id":1,"method":"tools/call","params":{"name":"claim","arguments":{"mb":100}}}"#); XCTAssertNil(fake.asked.last?.files)
        var r = TurnReply("go", "Go.", claim: 1); r.missed(0); XCTAssertNil(r.warning); r.missed(2); XCTAssertEqual(r.warning?.hasPrefix("2 of your paths couldn't be checked."), true); XCTAssertEqual(try JSONDecoder().decode(TurnReply.self, from: Data(AgentServer.json(r).utf8)), r)
    }
}

final class DeskTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)")
    override func setUp() { try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    /// Who may pause what: not what you are using, not again within ten minutes of your undoing it, and only its own to resume.
    func testAgentsAndOtherPeoplesApps() throws {
        let p = Pauser(file: dir.appendingPathComponent("p.json")), d = Desk(agents: Agents(totalMB: 65_536), seal: Seal(folder: dir, settings: { [:] }), pauser: { p }), a = AgentID(id: 1, pid: 1, name: "codex"), b = AgentID(id: 2, pid: 2, name: "gemini")
        d.agents.meet(a); d.agents.meet(b); let c = Candidate(name: "Big", bundlePath: nil, pids: [999_999], mainPid: 999_999, memory: 3 << 30, startedBy: nil)
        XCTAssertNil(d.objection(a, c, secondsSinceUsed: nil, now: 1_000)); XCTAssertNil(d.objection(a, c, secondsSinceUsed: 700, now: 1_000))
        XCTAssertEqual(d.objection(a, c, secondsSinceUsed: 0, now: 1_000)?.status, "refused"); XCTAssertEqual(d.objection(a, c, secondsSinceUsed: 300, now: 1_000)?.status, "refused")
        let app = PausedApp(name: "Big", bundlePath: nil, startedBy: nil, mainPid: 999_999, members: [:], memory: 3 << 30)
        d.paused(app, by: a, why: "", now: 1_000); XCTAssertTrue(d.mayResume(app, a)); XCTAssertFalse(d.mayResume(app, b))
        XCTAssertFalse(d.mayResume(PausedApp(name: "Big", bundlePath: nil, startedBy: nil, mainPid: 999_999, members: [:], memory: 1), a))       // an emergency paused that one
        d.personResumed(app, now: 1_100); XCTAssertFalse(d.mayResume(app, a))
        XCTAssertEqual(d.objection(a, c, secondsSinceUsed: nil, now: 1_600)?.status, "refused"); XCTAssertNil(d.objection(b, c, secondsSinceUsed: nil, now: 1_600)); XCTAssertNil(d.objection(a, c, secondsSinceUsed: nil, now: 1_701))
    }
}
