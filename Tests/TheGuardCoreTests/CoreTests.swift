import XCTest
@testable import TheGuardCore

final class PolicyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func play(_ p: inout Policy, seconds: ClosedRange<Int>, step: Int = 2, _ make: (Int) -> Reading) -> [(Int, Signal)] {
        stride(from: seconds.lowerBound, through: seconds.upperBound, by: step).flatMap { s -> [(Int, Signal)] in
            var r = make(s); r.time = t0.addingTimeInterval(Double(s)); return p.step(r).map { (s, $0) }
        }
    }
    func testCalmMacIsNeverInterrupted() {
        var p = Policy()
        XCTAssertTrue(play(&p, seconds: 0...3600) { _ in Reading(freePercent: 60, cpu: 70, gpu: 80) }.isEmpty)
    }
    func testShortSpikesAreIgnored() {
        var p = Policy()
        XCTAssertTrue(play(&p, seconds: 0...300) { s in Reading(freePercent: s % 20 < 6 ? 5 : 60, cpu: s % 60 < 40 ? 100 : 10) }.isEmpty)
    }
    func testCriticalFiresQuicklyThenWaitsForThePauseToWork() {
        var p = Policy()
        let e = play(&p, seconds: 0...40) { _ in Reading(freePercent: 4) }.filter { $0.1 == .memoryCritical }.map(\.0)
        XCTAssertEqual(e, [8, 34])
    }
    func testSystemPressureAloneIsEnough() {
        var p = Policy()
        XCTAssertTrue(play(&p, seconds: 0...10) { _ in Reading(freePercent: 50, pressure: 4) }.contains { $0.1 == .memoryCritical })
    }
    func testRecoveryIsAnnouncedOnceAndRearms() {
        var p = Policy()
        _ = play(&p, seconds: 0...10) { _ in Reading(freePercent: 4) }
        let e = play(&p, seconds: 12...100) { _ in Reading(freePercent: 45) }
        XCTAssertEqual(e.map(\.1), [.memoryRecovered])
        XCTAssertTrue(play(&p, seconds: 102...112) { _ in Reading(freePercent: 4) }.contains { $0.1 == .memoryCritical })
    }
    func testForecastWarnsBeforeCritical() {
        var p = Policy()
        let e = play(&p, seconds: 0...80) { s in Reading(freePercent: max(3, 60 - s)) }
        guard case .memoryRunningOut(let left)? = e.first?.1 else { return XCTFail("expected a forecast first, got \(e)") }
        XCTAssertLessThan(e.first!.0, e.first { $0.1 == .memoryCritical }!.0 - 20)
        XCTAssertEqual(Double(left), Double(54 - e.first!.0), accuracy: 4)
    }
    func testSteadyLowMemoryIsNotAForecast() {
        var p = Policy()
        XCTAssertTrue(play(&p, seconds: 0...600) { s in Reading(freePercent: 30 + (s / 2) % 2) }.isEmpty)
    }
    func testWarningsKeepTheirDistance() {
        var p = Policy()
        let e = play(&p, seconds: 0...3000) { _ in Reading(cpu: 100) }
        XCTAssertEqual(e.count, 2)
        XCTAssertGreaterThanOrEqual(e[1].0 - e[0].0, 1800)
    }
    func testSleepResetsTimers() {
        var p = Policy()
        _ = play(&p, seconds: 0...50) { _ in Reading(cpu: 100) }
        XCTAssertTrue(play(&p, seconds: 5000...5040) { _ in Reading(cpu: 100) }.isEmpty)
    }
}

final class ProcessTests: XCTestCase {
    let gb: UInt64 = 1 << 30
    lazy var table: ProcessTable = Dictionary(uniqueKeysWithValues: [
        Proc(pid: 10, ppid: 1, uid: 501, path: "/Applications/Chat.app/Contents/MacOS/Chat", memory: 1 * gb),
        Proc(pid: 11, ppid: 10, uid: 501, path: "/Applications/Blender.app/Contents/MacOS/Blender", memory: 14 * gb),
        Proc(pid: 20, ppid: 1, uid: 501, path: "/Applications/Edge.app/Contents/MacOS/Edge", memory: 2 * gb),
        Proc(pid: 19, ppid: 20, uid: 501, path: "/Applications/Edge.app/Contents/Frameworks/X.framework/Helpers/Tab.app/Contents/MacOS/Tab", memory: 5 * gb),
        Proc(pid: 30, ppid: 1, uid: 501, path: "/Applications/Warp.app/Contents/MacOS/stable", memory: 30 * gb),
        Proc(pid: 31, ppid: 30, uid: 501, path: "/bin/zsh"),
        Proc(pid: 32, ppid: 31, uid: 501, path: "/opt/homebrew/bin/python3.12", memory: 40 * gb),
        Proc(pid: 40, ppid: 1, uid: 0, path: "/Applications/Agent.app/Contents/MacOS/Agent", memory: 50 * gb, cpu: 10),
        Proc(pid: 41, ppid: 40, uid: 0, path: "/usr/bin/find", cpu: 600),
        Proc(pid: 50, ppid: 1, uid: 501, path: "/System/Library/CoreServices/Thing.app/Contents/MacOS/Thing", memory: 60 * gb),
    ].map { ($0.pid, $0) })

    func testChoosesTheBiggestSafeThing() {
        let c = Processes.candidates(table, me: 501, selfPid: 999)
        XCTAssertEqual(c.map(\.name), ["python3.12", "Blender", "Edge"])   // never Warp, the system, or root's Agent
        XCTAssertEqual(c[0].startedBy, "Warp")
        XCTAssertNil(c[1].startedBy)
    }
    func testAppIsPausedAsAWhole() {
        let e = Processes.candidates(table, me: 501, selfPid: 999).first { $0.name == "Edge" }!
        XCTAssertEqual(Set(e.pids), [19, 20]); XCTAssertEqual(e.mainPid, 20); XCTAssertEqual(e.memory, 7 * gb)
    }
    func testPeopleCanProtectTheirOwnApps() {
        XCTAssertFalse(Processes.candidates(table, me: 501, selfPid: 999, protected: ["BLENDER"]).contains { $0.name == "Blender" })
    }
    func testBackgroundWorkIsBlamedOnWhoeverStartedIt() {
        let top = Processes.usage(table).max { $0.cpu < $1.cpu }!
        XCTAssertEqual(top.name, "Agent"); XCTAssertEqual(top.cpu, 610)
    }
    func testVersionedToolsKeepTheirName() {
        XCTAssertEqual(Processes.name("/Users/x/.local/share/claude/versions/2.1.0"), "claude")
        XCTAssertEqual(Processes.name("/x/com.maker.product.engine"), "Product Engine")
        XCTAssertFalse(Processes.candidates([5: Proc(pid: 5, ppid: 1, uid: 501, path: "/Users/x/.local/share/claude/versions/2.1.0", memory: 9 * gb)], me: 501).contains { $0.name == "claude" })
    }
    func testLiveSnapshotSeesThisProcess() {
        XCTAssertGreaterThan(Processes.snapshot(cpu: false)[getpid()]?.memory ?? 0, 0)
    }
}

/// Each of these was a real fault, found by an outside review.
final class ReviewTests: XCTestCase {
    let gb: UInt64 = 1 << 30
    func table(_ p: [Proc]) -> ProcessTable { Dictionary(uniqueKeysWithValues: p.map { ($0.pid, $0) }) }
    func p(_ pid: Int32, _ up: Int32, _ path: String, _ g: Double = 0, uid: UInt32 = 501) -> Proc { Proc(pid: pid, ppid: up, uid: uid, path: path, memory: UInt64(g * Double(gb))) }
    let warp = "/Applications/Warp.app/Contents/MacOS/stable", editor = "/Applications/Editor.app/Contents/MacOS/Editor"

    func testAPausedTerminalProgramCanAlwaysBeSeenAndResumed() {
        let t = table([p(1, 0, "/sbin/launchd"), p(30, 1, warp, 1), p(31, 30, "/bin/zsh"), p(32, 31, "/opt/homebrew/bin/python3.12", 10)])
        let c = Processes.candidates(t, me: 501, selfPid: 9)[0]; XCTAssertEqual(c.name, "python3.12")
        let a = PausedApp(name: c.name, bundlePath: nil, startedBy: "Warp", mainPid: 32, members: [32: 1], memory: 10 * gb)
        let l = Loads.list(t, me: 501, selfPid: 9, paused: [a]); XCTAssertEqual(l.filter(\.paused).map(\.name), ["python3.12"]); XCTAssertEqual(l.first { $0.name == "Warp" }?.memory_mb, 1024)
        XCTAssertEqual(Loads.list(t, me: 501, selfPid: 9).first { $0.name == "python3.12" }?.can_pause, true)         // and before it's paused, too
    }
    func testToolsAnAppStartedArePausedWithIt() {
        let t = table([p(40, 1, editor, 1), p(41, 40, "/opt/homebrew/bin/node", 10)]), c = Processes.candidates(t, me: 501, selfPid: 9)
        XCTAssertEqual(c.map(\.name), ["Editor"]); XCTAssertEqual(Set(c[0].pids), [40, 41]); XCTAssertEqual(c[0].mainPid, 40)
    }
    func testManyWorkersCountAsOneBuild() {
        let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(50, 31, "/opt/homebrew/bin/cargo", 0.1)] + (60..<76).map { p($0, 50, "/opt/homebrew/bin/rustc", 1.5) })
        let c = Processes.candidates(t, me: 501, selfPid: 9); XCTAssertEqual(c.first?.pids.count, 16); XCTAssertEqual(c.first?.memory, 24 * gb)
    }
    func testUnrelatedProgramsWithOneNameStayApart() {
        let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(32, 31, "/opt/homebrew/bin/node", 3), p(33, 31, "/opt/homebrew/bin/node", 4)])
        XCTAssertEqual(Processes.candidates(t, me: 501, selfPid: 9).map(\.name), ["node (33)", "node (32)"])
    }
    func testUsrLocalIsYours() {
        let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(32, 31, "/usr/local/bin/node", 3), p(34, 31, "/usr/bin/python3", 3)]); XCTAssertEqual(Processes.candidates(t, me: 501, selfPid: 9).map(\.name), ["node"])
    }
    /// A program that only calls itself something protected is still paused in an emergency. Each of these escaped before.
    func testANameAloneSparesNobody() {
        for path in ["/tmp/x/zsh", "/Users/x/Downloads/Docker", "/private/var/folders/q/T/Claude", "/Users/x/work/bin/1Password", "/Users/x/zoom.us"] {
            let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(32, 31, path, 6)])
            XCTAssertEqual(Processes.candidates(t, me: 501, selfPid: 9).map(\.pids), [[32]], path)
            guard case .pause(let c) = Processes.rescue(t, before: [:], me: 501, selfPid: 9) else { return XCTFail(path) }
            XCTAssertEqual(c.first?.pids, [32], path)
            XCTAssertTrue(Processes.candidates(t, me: 501, selfPid: 9, protected: [Processes.name(path)]).isEmpty, "unless the person said never: \(path)")
        }
        // The real ones, where they are installed, are still never paused.
        for path in ["/Applications/Docker.app/Contents/MacOS/Docker", "/Users/x/Applications/1Password.app/Contents/MacOS/1Password",
                     "/Users/x/.local/share/claude/versions/2.1.0", "/Users/x/.claude/local/claude"] {
            XCTAssertTrue(Processes.candidates(table([p(32, 1, path, 6)]), me: 501, selfPid: 9).isEmpty, path)
        }
        for path in ["/opt/homebrew/bin/tmux", "/usr/local/bin/fish"] { XCTAssertTrue(Processes.spared(p(32, 1, path, 0.1)), path) }
        // Something that big is only called a shell, wherever it is.
        XCTAssertEqual(Processes.candidates(table([p(32, 1, "/opt/homebrew/bin/zsh", 6)]), me: 501, selfPid: 9).map(\.pids), [[32]])
        XCTAssertTrue(Processes.spared(p(32, 1, "/opt/homebrew/bin/zsh", 0.1)))
    }
    func testNeverPausePickerIncludesAnUnprotectedCopy() {
        let path = "/Volumes/Work/Tools/Docker.app/Contents/MacOS/Docker"
        let app = p(32, 1, path, 6)
        XCTAssertFalse(Processes.alwaysSparedApplication(path))
        XCTAssertFalse(Processes.spared(app))
        XCTAssertTrue(Processes.spared(app, extra: ["docker"]))
        XCTAssertTrue(Processes.alwaysSparedApplication("/Applications/Docker.app/Contents/MacOS/Docker"))
        XCTAssertTrue(Processes.alwaysSparedApplication("/Users/x/Applications/Docker.app/Contents/MacOS/Docker"))
        XCTAssertFalse(Processes.alwaysSparedApplication("/opt/homebrew/bin/zsh"))
        XCTAssertTrue(Processes.alwaysSparedApplication("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"))
    }

    func testRescuePicksWhatIsGrowing() {
        let t = table([p(10, 1, "/Applications/Steady.app/Contents/MacOS/Steady", 12), p(11, 1, "/Applications/Leak.app/Contents/MacOS/Leak", 5)])
        guard case .pause(let c) = Processes.rescue(t, before: [10: 12 * gb, 11: 1 * gb], me: 501, selfPid: 9) else { return XCTFail() }; XCTAssertEqual(c.map(\.name), ["Leak", "Steady"])
        guard case .pause(let d) = Processes.rescue(t, before: [:], me: 501, selfPid: 9) else { return XCTFail() }; XCTAssertEqual(d[0].name, "Steady")
    }
    func testRescueNeverFreezesABystander() {
        let t = table([p(10, 1, "/Applications/Small.app/Contents/MacOS/Small", 2.5), p(20, 1, "/System/Library/WebKit/WebContent", 30)])
        XCTAssertEqual(Processes.rescue(t, before: [10: 5 * gb / 2, 20: 20 * gb], me: 501, selfPid: 9), .blame("WebContent"))        // seen to grow
        guard case .pause = Processes.rescue(t, before: [:], me: 501, selfPid: 9) else { return XCTFail("with no evidence, a pause beats running out") }
    }
    func testSteadyVirtualMachineDoesNotStopTheRescue() {
        let t = table([p(10, 1, "/Applications/Runaway.app/Contents/MacOS/Runaway", 3.5), p(20, 1, "/Applications/Docker.app/Contents/MacOS/Docker", 8)])
        for before in [[:], [10: 7 * gb / 2, 20: 8 * gb]] as [[Int32: UInt64]] { guard case .pause(let c) = Processes.rescue(t, before: before, me: 501, selfPid: 9) else { return XCTFail() }; XCTAssertEqual(c[0].name, "Runaway") }
    }
    func testANewTabIsNotALeak() {
        let t = table([p(10, 1, "/Applications/Blender.app/Contents/MacOS/Blender", 6.4), p(21, 1, "/System/Library/WebKit/WebContent", 1.1)])
        guard case .pause(let c) = Processes.rescue(t, before: [10: 6 * gb], me: 501, selfPid: 9) else { return XCTFail() }; XCTAssertEqual(c[0].name, "Blender")
    }
    func testWorkersStartedThroughAShellCountAsOneBuild() {
        let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(50, 31, "/opt/homebrew/bin/gmake")] + (0..<16).flatMap { [p(100 + $0, 50, "/bin/sh"), p(200 + $0, 100 + $0, "/opt/llvm/bin/clang", 0.75)] })
        guard case .pause(let c) = Processes.rescue(t, before: [:], me: 501, selfPid: 9) else { return XCTFail() }; XCTAssertEqual(c[0].name, "clang"); XCTAssertEqual(c[0].pids.count, 16)
    }
    func testAStallDoesNotCancelTheRescue() {
        var q = Policy(); let t0 = Date(timeIntervalSince1970: 0); func r(_ s: Double, _ f: Int) -> Reading { Reading(time: t0.addingTimeInterval(s), freePercent: f) }
        _ = q.step(r(0, 4)); XCTAssertEqual(q.step(r(45, 3)), [.memoryCritical])                  // the Mac froze for 45 seconds, and it's still critical
        var w = Policy(); _ = w.step(r(0, 60)); XCTAssertEqual(w.step(r(9000, 4)), [])             // but waking from sleep starts afresh
    }
    func testTheAgentIsNamedNotItsTerminal() {
        let t = table([p(30, 1, warp), p(31, 30, "/bin/zsh"), p(32, 31, "/Users/x/.local/share/claude/versions/2.1.0"), p(33, 32, "/Users/x/Applications/TheGuard.app/Contents/MacOS/TheGuard")])
        XCTAssertEqual(Processes.caller(t[33]!, t), "claude, in Warp,")
        let f = table([p(5, 1, "/tmp/System Settings.app/Contents/MacOS/x")]); XCTAssertEqual(Processes.caller(f[5]!, f), "\u{201C}System Settings\u{201D} from /tmp")
    }
    func testAnAgentCannotDressUpItsReason() {
        XCTAssertEqual(Words.clean("ok\u{201D} Click\nPause\u{202E} now"), "ok' Click Pause now"); XCTAssertEqual(Words.clean(String(repeating: "x", count: 9000)).count, 140)
    }
    func testTwoWatchersLookLikeTwo() {
        var l: [String] = []; func see(_ a: [(Sense, String)], _ c: String? = nil) -> [String] { Privacy.resolve(a, capturer: c, learned: &l, name: { $0 }).map(\.1) }
        let u = (Sense.screen, "Unknown")
        XCTAssertEqual(see([(.screen, "A"), u]), ["A", "A background program"])
        XCTAssertEqual(see([u, (.microphone, "Unknown")], "Tool"), ["Tool", "A background program"])          // a screen capturer isn't blamed for the microphone
        XCTAssertEqual(see([u]), ["Tool"]); XCTAssertEqual(see([u, u], "Second"), ["Tool", "Second"]); XCTAssertEqual(see([u, u]), ["Tool", "Second"])
        XCTAssertEqual(see([u]), ["A background program"])                                                      // one left, and there's no telling which
        _ = see([]); XCTAssertTrue(l.isEmpty)
    }
    func testCriticalIsNeverPlayedDown() { XCTAssertEqual(Words.headline(.critical, paused: 1).title, "Your Mac needs help now") }
    func testOldReadingsDontExplainACrash() {
        let boot = Date(timeIntervalSince1970: 5000), r = PanicReport(file: "f", date: boot, process: nil, summary: "")
        XCTAssertFalse(Words.crashed(r, before: Sample(Reading(time: boot.addingTimeInterval(-600), freePercent: 70))).body.contains("Memory was fine"))
    }
    func testNothingPromisesNothingIsLost() throws {
        let a = PausedApp(name: "X", bundlePath: nil, startedBy: nil, mainPid: 1, members: [:], memory: 1); for m in [Words.paused(a), Words.asks("A", "pause", "X", reason: "")] { XCTAssertTrue(m.body.contains("may drop"), m.body) }
    }
    func testOneSilentCallerCannotBlockTheRest() {
        let path = "/tmp/pg-q\(getpid()).sock"; defer { unlink(path) }; XCTAssertNotNil(Line.listen(path) { _, _ in Reply(true, "asked", "") })
        let quiet = (0..<4).map { _ -> Int32 in let fd = socket(AF_UNIX, SOCK_STREAM, 0); var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX); withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
            withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }; return fd }
        let t = Date(); XCTAssertEqual(Line.send(path, "pause", "X", "").status, "asked"); XCTAssertLessThan(Date().timeIntervalSince(t), 1); quiet.forEach { close($0) }
    }
}

final class PauserTests: XCTestCase {
    func testADamagedRecordIsKeptAndReported() throws {
        try Data("{not json".utf8).write(to: file); let g = Pauser(file: file); XCTAssertTrue(g.unreadable); XCTAssertFalse(Pauser(file: file).unreadable)
        let d = file.deletingLastPathComponent(); XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: d.path).contains { $0.hasPrefix(file.deletingPathExtension().lastPathComponent) && $0.contains("unreadable") })
    }
    func testAYesCoversOnlyWhatWasShown() throws {
        let (a, c) = try dummy(), (b, d) = try dummy(); defer { a.terminate(); b.terminate() }; let g = Pauser(file: file), agreed = Pauser.exactly(c)
        XCTAssertNil(g.pause(d, only: agreed)); XCTAssertFalse(state(b).hasPrefix("T"))
        let both = Candidate(name: "sleep", bundlePath: nil, pids: c.pids + d.pids, mainPid: c.mainPid, memory: 1, startedBy: nil); let q = try XCTUnwrap(g.pause(Candidate(name: "sleep", bundlePath: nil, pids: both.pids, mainPid: d.mainPid, memory: 1, startedBy: nil), only: agreed)); XCTAssertEqual(q.mainPid, c.mainPid, "Quit must never reach a process nobody agreed to"); XCTAssertTrue(state(a).hasPrefix("T")); XCTAssertFalse(state(b).hasPrefix("T")); g.resumeAll()
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString).json")
    func state(_ p: Process) -> String { Processes.run("/bin/ps", ["-o", "state=", "-p", "\(p.processIdentifier)"]).trimmingCharacters(in: .whitespacesAndNewlines) }
    func dummy() throws -> (Process, Candidate) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["60"]; try p.run()
        return (p, Candidate(name: "sleep", bundlePath: nil, pids: [p.processIdentifier], mainPid: p.processIdentifier, memory: 1, startedBy: nil))
    }
    func testPauseThenResume() throws {
        let (p, c) = try dummy(); defer { p.terminate() }
        let g = Pauser(file: file), a = try XCTUnwrap(g.pause(c))
        XCTAssertTrue(state(p).hasPrefix("T")); g.resume(a)
        XCTAssertFalse(state(p).hasPrefix("T")); XCTAssertTrue(g.paused.isEmpty)
    }
    func testAppsAreFreedAfterACrash() throws {
        let (p, c) = try dummy(); defer { p.terminate() }
        Pauser(file: file).pause(c)                       // this guard vanishes without cleaning up
        XCTAssertTrue(state(p).hasPrefix("T"))
        _ = Pauser(file: file)                            // the next launch
        XCTAssertFalse(state(p).hasPrefix("T"))
    }
    func testNeverSignalsAReusedPid() throws {
        let (p, c) = try dummy(); defer { p.terminate() }
        let g = Pauser(file: file); var a = try XCTUnwrap(g.pause(c)); g.resume(a)
        a.members[p.processIdentifier]! += 1
        g.terminate(a, force: true)
        XCTAssertTrue(p.isRunning)
    }
    /// An emergency chooses on one lane and pauses on another. If the chosen program ends meanwhile and its pid is given to a new one, the new one is left alone.
    func testAChoiceReachesOnlyWhatWasSeen() throws {
        let (p, _) = try dummy(), (q, _) = try dummy(); defer { p.terminate(); q.terminate() }
        let pid = p.processIdentifier, now = Processes.startTime(pid); XCTAssertNotEqual(now, 0)
        // What was seen when it was chosen is read with the rest of the list.
        let seen = Processes.snapshot(cpu: false); XCTAssertEqual(seen[pid]?.start, now)
        var mine = seen.filter { $0.key == pid }; mine[pid]?.path = "/opt/tools/sleep"        // where something that can be paused would be
        let chosen = try XCTUnwrap(Processes.candidates(mine, atLeast: 0).first)
        XCTAssertEqual(chosen.starts, [pid: now])
        // A failed snapshot read is not permission to use a later process with this number.
        var unknown = mine
        unknown[pid]?.start = 0
        let missing = try XCTUnwrap(Processes.candidates(unknown, atLeast: 0).first)
        XCTAssertTrue(Pauser.exactly(missing).isEmpty)
        // The same pid, now belonging to a program that started later than the one chosen.
        var reused = chosen; reused.starts = [pid: now - 1]
        let g = Pauser(file: file)
        XCTAssertNil(g.pause(reused), "a different program with the same number is never paused")
        XCTAssertFalse(state(p).hasPrefix("T")); XCTAssertTrue(g.paused.isEmpty)
        // Part of an app reused that way is left out, and the rest is paused.
        let both = Candidate(name: "sleep", bundlePath: nil, pids: [pid, q.processIdentifier], mainPid: pid, memory: 1, startedBy: nil,
                             starts: [pid: now - 1, q.processIdentifier: Processes.startTime(q.processIdentifier)])
        let a = try XCTUnwrap(g.pause(both)); XCTAssertEqual(Set(a.members.keys), [q.processIdentifier])
        XCTAssertFalse(state(p).hasPrefix("T")); XCTAssertTrue(state(q).hasPrefix("T")); g.resumeAll()
        // And what was seen is paused as before.
        XCTAssertNotNil(g.pause(chosen)); XCTAssertTrue(state(p).hasPrefix("T")); g.resumeAll()
    }
    func testQuit() throws {
        let (p, c) = try dummy(); let g = Pauser(file: file), a = try XCTUnwrap(g.pause(c))
        g.terminate(a, force: false); g.resume(a); p.waitUntilExit()
        XCTAssertFalse(p.isRunning)
    }
    func testWillNotPauseWithoutARecoveryRecord() throws {
        let (p, c) = try dummy(); defer { p.terminate() }
        XCTAssertNil(Pauser(file: URL(fileURLWithPath: "/dev/null/nope/x.json")).pause(c))
        XCTAssertFalse(state(p).hasPrefix("T"))
    }
}

final class PrivacyTests: XCTestCase {
    let head = "2026-01-01 10:00:00.000 Df ControlCenter[1:2] [com.apple.controlcenter:sensor-indicators] Active activity attributions changed to "
    func testReadsWhatMacOSSays() {
        let a = Privacy.parse(head + #"["loc:System Services", "mic:com.example.talk", "scr:Unknown", "cam:com.example.see"]"#)!
        XCTAssertEqual(a.map(\.sense), [.microphone, .screen, .camera]); XCTAssertEqual(a.map(\.id), ["com.example.talk", "Unknown", "com.example.see"])
        XCTAssertEqual(Privacy.parse(head + "[]")?.count, 0)              // finished
        XCTAssertNil(Privacy.parse("something else")); XCTAssertNil(Privacy.parse(head + "[\"mic:cut sho"))
        XCTAssertEqual(Privacy.capturePid("-[X processNewConnection:]:234 accepted client connection PID: 4321"), 4321)
    }
    func testOwnScreenshotsAreExpectedButRecorded() {
        XCTAssertTrue(Privacy.isOwnScreenshot(.screen, "com.apple.systemuiserver"))
        XCTAssertFalse(Privacy.isOwnScreenshot(.microphone, "com.apple.systemuiserver")); XCTAssertFalse(Privacy.isOwnScreenshot(.screen, "com.apple.Terminal"))     // the command line tool can be run by anyone
        XCTAssertEqual(Words.used(Visit(Access(app: Privacy.ownScreenshot, uses: .screen, ai: false, since: 0), at: Date())), "A Mac screenshot was taken")
        for p in ["/System/Library/CoreServices/ControlCenter.app", "/usr/libexec/replayd"] { XCTAssertTrue(Privacy.filter.contains("processImagePath == \"" + p)) }     // a label alone could be faked
    }
    func testBusyIsNotFine() { XCTAssertEqual(Words.headline(.calm, paused: 0, busy: true).title, "Your Mac is busy"); XCTAssertEqual(Words.headline(.critical, paused: 0, busy: true).title, "Your Mac needs help now") }
    func testFineNeverHidesAnAgentThatWaits() {
        XCTAssertEqual(Words.headline(.calm, paused: 0, needs: 2).title, "2 agents need you"); XCTAssertEqual(Words.headline(.calm, paused: 0, busy: true, needs: 1), Message("1 agent needs you", "Your Mac is busy, but work is waiting for you."))
        XCTAssertEqual(Words.headline(.warning, paused: 0, needs: 2).title, "Your Mac is under strain"); XCTAssertEqual(Words.headline(.calm, paused: 1, needs: 2).title, "One app is paused"); XCTAssertEqual(Words.headline(.calm, paused: 0).title, "Your Mac is fine")
    }
    func testKnowsAIApps() {
        for (n, i) in [("Claude", "com.anthropic.claudefordesktop"), ("Wispr Flow", "com.electron.wispr-flow"), ("ChatGPT", "com.openai.codex"), ("TandemClick", "com.paulkasten.shadowcursor")] { XCTAssertTrue(Privacy.isAI(n, i), n) }
        for (n, i) in [("Photo Booth", "com.apple.PhotoBooth"), ("zoom.us", "us.zoom.xos"), ("Museum Guide", "org.museum"), ("Pokemon", "x.pokemon")] { XCTAssertFalse(Privacy.isAI(n, i), n) }
    }
    func testWords() {
        let a = Access(app: "Claude", uses: .screen, ai: true, since: 0)
        XCTAssertEqual(Words.access(a, first: true).title, "Claude is looking at your screen"); 
        var v = Visits(); let t = Date(timeIntervalSince1970: 100)
        for i in 0..<12 { v.began(a, t.addingTimeInterval(Double(i))); v.ended(Access(app: "Claude", uses: .screen, ai: true, since: 100 + i), t.addingTimeInterval(Double(i))) }
        XCTAssertTrue(v.finished(t.addingTimeInterval(30), active: []).isEmpty)                       // it may not be done yet
        XCTAssertTrue(v.finished(t.addingTimeInterval(99), active: [a.id]).isEmpty)                    // still going
        XCTAssertEqual(v.finished(t.addingTimeInterval(99), active: []).map(Words.used), ["Claude looked at your screen 12 times"]); XCTAssertTrue(v.open.isEmpty)
    }
}

final class TrendTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func day(_ n: Int = 240, _ f: (Int) -> (Reading, [String: Int])) -> [Sample] { (0..<n).map { i in var (r, a) = f(i); r.time = t0.addingTimeInterval(Double(i) * 60); return Sample(r, apps: a.map { Usage(name: $0.key, bundlePath: nil, memory: UInt64($0.value) << 20) }) } }
    func testOrdinaryDayIsOneLine() { let t = Trend.find(day { _ in (Reading(freePercent: 70, cpu: 30), ["A": 4000]) }); XCTAssertEqual(t.map(\.kind), [.calm]) }
    func testFindsAnAppThatKeepsGrowing() {
        let t = Trend.find(day { i in (Reading(freePercent: 70), ["Leak": 2000 + i * 20, "Steady": 9000 + (i % 7) * 100, "Spike": i == 100 ? 20_000 : 1500]) }); XCTAssertEqual(t.map(\.app), ["Leak"]); XCTAssertTrue(t[0].detail.contains("4 hours"), t[0].detail)
    }
    func testBusyStretchIgnoresShortDips() { let t = Trend.find(day { i in (Reading(freePercent: 70, cpu: i > 50 && i < 90 && i != 70 ? 95 : 10), [:]) }); XCTAssertEqual(t.map(\.kind), [.cpu]); XCTAssertEqual(t[0].to.timeIntervalSince(t[0].from), 38 * 60, accuracy: 61) }
    func testCrashComesFirstAndClearsMemory() { let t = Trend.find(day { _ in (Reading(freePercent: 93), [:]) }, crashes: [t0.addingTimeInterval(6000)]); XCTAssertEqual(t.first?.kind, .crash); XCTAssertTrue(t[0].detail.contains("only 7%")) }
    func testSameCrashIsRecognised() {
        func p(_ slide: UInt64, _ x: UInt64 = 0) -> String {
            var o = "Kernel text exec slide: 0x" + String(slide, radix: 16) + "\\nPanicked thread: 0x1\\n"
            for i in 0..<8 { let a: UInt64 = 0xfffffe0007000000 + UInt64(i) * 64 + slide + x; o += "  lr: 0x" + String(a, radix: 16) + "  fp: 0x1\\n" }
            return o
        }
        let a = PanicReport.fingerprint(p(0x4000)), b = PanicReport.fingerprint(p(0x99000)), c = PanicReport.fingerprint(p(0x4000, 8)); XCTAssertNotNil(a); XCTAssertEqual(a, b); XCTAssertNotEqual(a, c)
        XCTAssertTrue(PanicReport.compare([a, b])!.contains("same path")); XCTAssertTrue(PanicReport.compare([a, c])!.contains("different")); XCTAssertNil(PanicReport.compare([a, nil]))
    }
    func testVersions() {
        XCTAssertTrue(Updates.isNewer("v0.10.0", than: "0.9.3")); XCTAssertFalse(Updates.isNewer("0.4", than: "0.4.0")); XCTAssertFalse(Updates.isNewer("latest", than: "0.1")); XCTAssertFalse(Updates.isNewer("0.3.9", than: "0.4.0"))
        XCTAssertEqual(Updates.version(in: Data(#"{"tag_name":"v1.2.3"}"#.utf8)), "1.2.3"); XCTAssertNil(Updates.version(in: Data(#"{"tag_name":"<b>9</b>"}"#.utf8))); XCTAssertNil(Updates.version(in: Data("oops".utf8)))
    }
}

final class GroupTests: XCTestCase {
    func testShelves() {
        for (n, c, g) in [("Claude", "public.app-category.productivity", AppGroup.ai), ("Microsoft Word", "public.app-category.productivity", .work), ("Microsoft Defender", "public.app-category.utilities", .security), ("Microsoft Edge", "", .web), ("Blender", "public.app-category.graphics-design", .creative), ("node (412)", "", .developer), ("Slack", "public.app-category.business", .chat), ("Gizmo", "", .other)] { XCTAssertEqual(AppGroup.of(n, path: "/Applications/X.app", category: c), g, n) }
        XCTAssertEqual(AppGroup.of("mds_stores", path: nil), .system); XCTAssertEqual(AppGroup.of("Dock", path: "/System/Library/CoreServices/Dock.app", category: ""), .system)
    }
}

final class TodayTests: XCTestCase {
    let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    func a(_ n: String, _ s: Sense, _ since: Date) -> Access { Access(app: n, uses: s, ai: false, since: Int(since.timeIntervalSince1970)) }
    func testLastUseOfEachStays() {
        var d = DayLog(); for i in 0..<3 { let t = noon.addingTimeInterval(Double(i) * 60); d.began(a("Clicker", .screen, t), t); d.ended(a("Clicker", .screen, t), t.addingTimeInterval(2)) }
        d.began(a("Talk", .microphone, noon), noon); d.ended(a("Talk", .microphone, noon), noon.addingTimeInterval(30))
        XCTAssertEqual(d.users(.screen).first?.count, 3); XCTAssertEqual(d.users(.screen).first?.seconds, 6); XCTAssertEqual(d.users(.microphone).first?.seconds, 30); XCTAssertTrue(d.users(.camera).isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(DayLog.self, from: JSONEncoder().encode(d)), d)
    }
    func testEachDayStartsEmpty() { var d = DayLog(); d.began(a("Old", .camera, noon), noon); d.roll(noon.addingTimeInterval(86_400)); XCTAssertTrue(d.items.isEmpty) }
    func testTheRecordKeepsEveryUseForAWeek() {
        var d = DayLog(); let then = noon.addingTimeInterval(-86_400)
        for (n, s) in [("Zoom", Sense.camera), ("Claude", .screen), ("Zoom", .microphone)] { d.began(a(n, s, then), then); d.ended(a(n, s, then), then.addingTimeInterval(600)) }
        d.roll(noon); XCTAssertTrue(d.items.isEmpty); let t = Int(then.timeIntervalSince1970)
        XCTAssertEqual(d.stretches(.camera, until: noon), [Span(app: "Zoom", uses: .camera, from: t, to: t + 600)]); XCTAssertEqual(d.who(.screen, at: then.addingTimeInterval(300)), ["Claude"]); XCTAssertEqual(d.who(.screen, at: noon), [])
        d.roll(noon.addingTimeInterval(8 * 86_400)); XCTAssertTrue(d.spans.isEmpty)
    }
    func testWhatIsStillGoingOnReachesNow() {
        let t = Int(noon.timeIntervalSince1970); XCTAssertEqual(DayLog().stretches(.camera, now: [a("Zoom", .camera, noon.addingTimeInterval(-900)), a("Talk", .microphone, noon)], until: noon), [Span(app: "Zoom", uses: .camera, from: t - 900, to: t)])
    }
    func testManyScreenshotsLeaveTheCameraAlone() {
        var d = DayLog(); d.began(a("Zoom", .camera, noon), noon); for i in 0..<(DayLog.most + 50) { let t = noon.addingTimeInterval(Double(i) * 0.001 + Double(i % 2)); d.began(a("Shot \(i)", .screen, t), t) }
        XCTAssertEqual(d.spans.filter { $0.uses == .screen }.count, DayLog.most); XCTAssertEqual(d.spans.filter { $0.uses == .camera }.count, 1)
    }
    func testAFirstStartKeepsTheDaysBefore() {
        var d = DayLog(), new = DayLog(); let then = noon.addingTimeInterval(-86_400); d.began(a("Zoom", .camera, then), then); d.roll(noon); new.began(a("Talk", .microphone, noon), noon); d.take(new)
        XCTAssertEqual(d.items.map(\.app), ["Talk"]); XCTAssertEqual(d.spans.map(\.app), ["Zoom", "Talk"])
    }
    func testLinesTakeAColorOnlyUnderStrain() {
        func s(_ m: Int, _ c: Int, _ p: Int = 1) -> Sample { try! JSONDecoder().decode(Sample.self, from: Data("{\"t\":0,\"m\":\(m),\"p\":\(p),\"s\":0,\"c\":\(c),\"g\":0,\"h\":0}".utf8)) }
        XCTAssertEqual(Track.allCases.map { s(60, 50).strain($0) }, [.green, .green, .green]); XCTAssertEqual(Track.allCases.map { s(85, 90).strain($0) }, [.amber, .green, .amber]); XCTAssertEqual(s(60, 0, 4).strain(.memory), .red)
    }
    func testRebuildsTheDayFromTheLog() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; func l(_ s: Double, _ x: String) -> String { "\(f.string(from: noon.addingTimeInterval(s))) Df ControlCenter[1:2] [x:y] Active activity attributions changed to [\(x)]" }
        let d = DayLog.replay([l(-86_400, #""cam:yesterday""#), l(0, #""mic:talk", "loc:System Services""#), l(5, #""mic:talk", "scr:com.apple.systemuiserver""#), l(9, ""), "noise"].joined(separator: "\n"), now: noon) { $0 }
        XCTAssertEqual(d.users(.microphone).map(\.seconds), [9]); XCTAssertEqual(d.users(.screen).map(\.app), ["Mac screenshot"]); XCTAssertTrue(d.users(.camera).isEmpty)
    }
    func testKeyboardFollowersAreNamedOnce() {
        let p: [Int32: String] = [1: "/Applications/Talk.app/Contents/MacOS/Talk", 2: "/Applications/Talk.app/Contents/Helpers/H.app/Contents/MacOS/H", 3: "/usr/sbin/universalaccessd", 4: "/System/Library/X.app/Contents/MacOS/X", 5: "/Applications/TheGuard.app/Contents/MacOS/TheGuard"]
        XCTAssertEqual(Keyboard.apps([1, 2, 3, 4, 5, 6]) { p[$0] }.map(\.app), ["Talk"]); _ = Keyboard.followers()
    }
    func testListenerFilters() { XCTAssertTrue(Privacy.filter.contains(Privacy.stuck)); XCTAssertFalse(Privacy.filterWithoutStuck.contains(Privacy.stuck)); XCTAssertEqual(Privacy.filterWithoutStuck.filter { $0 == "(" }.count, Privacy.filterWithoutStuck.filter { $0 == ")" }.count) }
}

final class LoadTests: XCTestCase {
    let gb: UInt64 = 1 << 30
    func list(_ keep: Set<String> = []) -> [AppLoad] {
        let t: ProcessTable = Dictionary(uniqueKeysWithValues: [
            Proc(pid: 10, ppid: 1, uid: 501, path: "/Applications/Big.app/Contents/MacOS/Big", memory: 9 * gb),
            Proc(pid: 11, ppid: 1, uid: 501, path: "/Applications/Busy.app/Contents/MacOS/Busy", memory: gb, cpu: 600),
            Proc(pid: 12, ppid: 1, uid: 501, path: "/Applications/Small.app/Contents/MacOS/Small", memory: gb / 4),
            Proc(pid: 13, ppid: 1, uid: 0, path: "/Applications/Boss.app/Contents/MacOS/Boss", memory: gb),
            Proc(pid: 14, ppid: 1, uid: 501, path: "/Applications/Warp.app/Contents/MacOS/stable", memory: gb),
        ].map { ($0.pid, $0) })
        return Loads.list(t, gpu: [12: 60], total: 16 * gb, cores: 10, me: 501, selfPid: 999, protected: keep)
    }
    func testColours() {
        let l = Dictionary(uniqueKeysWithValues: list().map { ($0.name, $0) })
        XCTAssertEqual(l["Big"]?.rag, .red); XCTAssertEqual(l["Busy"]?.rag, .amber); XCTAssertEqual(l["Busy"]?.cpu_percent, 60)
        XCTAssertEqual(l["Small"]?.rag, .amber); XCTAssertEqual(l["Small"]?.gpu_percent, 60); XCTAssertEqual(l["Boss"]?.rag, .green)
    }
    func testWhatCanBePausedAndWhyNot() {
        let l = Dictionary(uniqueKeysWithValues: list(["Small"]).map { ($0.name, $0) })
        XCTAssertTrue(l["Big"]!.can_pause); for n in ["Boss", "Warp", "Small"] { XCTAssertFalse(l[n]!.can_pause); XCTAssertNotNil(l[n]!.why_not) }
        XCTAssertTrue(l["Boss"]!.why_not!.contains("administrator")); XCTAssertTrue(l["Small"]!.why_not!.contains("You asked"))
    }
    func testHeaviestFirst() { XCTAssertEqual(list().map(\.name).prefix(3).map { $0 }, ["Busy", "Small", "Big"]); XCTAssertEqual(list().count, 5) }
    func testNoPathsLeaveTheApp() { XCTAssertFalse(AgentServer.json(list()).contains("/Applications")) }
}

final class AgentTests: XCTestCase {
    final class Fake: AgentBackend {
        var changes: [[String]] = []
        func snapshot(_ n: Int) -> Snapshot { Snapshot(Reading(freePercent: 4), level: .critical, apps: Array(LoadTests().list().prefix(n))) }
        func reports(_ d: Int) -> [ReportNote] { [] }
        func history(_ h: Double) -> [Sample] { (0..<900).map { _ in Sample(Reading()) } }
        func change(_ v: String, _ a: String, _ r: String) -> Reply { changes.append([v, a, r]); return Reply(true, "asked", "ok") }
    }
    let fake = Fake()
    func call(_ s: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(AgentServer(fake, sharing: { true }).handle(s)).utf8)) as? [String: Any]) }
    func text(_ s: String) throws -> String { let r = try XCTUnwrap(try call(s)["result"] as? [String: Any]); return try XCTUnwrap((r["content"] as? [[String: Any]])?.first?["text"] as? String) }

    func testHandshakeAndTools() throws {
        let i = try XCTUnwrap(try call(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)["result"] as? [String: Any])
        XCTAssertEqual(i["protocolVersion"] as? String, "2025-03-26")
        XCTAssertNil(AgentServer(fake, sharing: { true }).handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let t = try XCTUnwrap((try call(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(t.map { $0["name"] as! String }, ["mac_status", "mac_reports", "mac_history", "pause_app", "resume_app", "send_feedback", "feedback_status", "claim", "renew", "release"])     // and no way to quit anything
    }
    /// What agents read about pausing says what happens: by default the person is told, not asked. The same words as on Windows and Linux.
    func testPausingIsDescribedAsItHappens() throws {
        let t = try XCTUnwrap((try call(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        func about(_ n: String) -> String { t.first { $0["name"] as? String == n }?["description"] as? String ?? "" }
        XCTAssertFalse(about("pause_app").contains("normally asked"), about("pause_app")); XCTAssertFalse(about("resume_app").contains("asked"), about("resume_app"))
        XCTAssertTrue(about("pause_app").contains("told at once, or asked first if they prefer"), about("pause_app"))
        XCTAssertTrue(about("pause_app").contains("isn't using"), about("pause_app")); XCTAssertEqual(about("resume_app"), "Let an app you paused carry on.")
    }
    func testFeedbackGoesThroughTheRunningApp() throws {
        final class Desk: AgentBackend {
            func snapshot(_ n: Int) -> Snapshot { fatalError() }; func reports(_ d: Int) -> [ReportNote] { [] }; func history(_ h: Double) -> [Sample] { [] }; func change(_ v: String, _ a: String, _ r: String) -> Reply { fatalError() }
            var got: [Line.Request] = []; func turn(_ q: Line.Request) -> Reply { got.append(q); return Reply(true, "asked", "ok") }
        }
        let d = Desk(), s = AgentServer(d, sharing: { true }); func ask(_ n: String, _ a: String) -> String { s.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(n)","arguments":\#(a)}}"#)! }
        XCTAssertTrue(ask("send_feedback", #"{"kind":"idea","text":"One\nTwo"}"#).contains("asked")); XCTAssertEqual(d.got[0].verb, "feedback"); XCTAssertEqual(d.got[0].kind, "idea"); XCTAssertEqual(d.got[0].text, "One\nTwo")
        XCTAssertTrue(ask("send_feedback", #"{"kind":"rant","text":"x"}"#).contains("invalid")); XCTAssertEqual(d.got.count, 1); _ = ask("feedback_status", "{}"); XCTAssertEqual(d.got[1].verb, "feedback_status")
        XCTAssertTrue(try text(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"feedback_status"}}"#).contains("not_running"))
        // The longest text there can be, with everything in it that grows on the way, still arrives whole.
        let p = "/tmp/pgf-\(getpid()).sock", t = String(repeating: "\"\n", count: Feedback.mostBytes / 2 - 1) + "x"; defer { unlink(p) }; XCTAssertNotNil(Line.listen(p) { q, _ in Reply(q.text == t, "asked", "") }); XCTAssertTrue(Line.send(p, .feedback(.problem, t)).ok)
    }
    func testStatusIsTheContract() throws {
        let s = try JSONDecoder().decode(Snapshot.self, from: Data(try text(#"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"mac_status","arguments":{"limit":2}}}"#).utf8))
        XCTAssertEqual(s.schema, 1); XCTAssertEqual(s.rag, .red); XCTAssertEqual(s.memory_percent, 96); XCTAssertEqual(s.apps.count, 2)
    }
    func testHistoryStaysShort() throws { XCTAssertLessThan(try JSONDecoder().decode([Sample].self, from: Data(try text(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"mac_history"}}"#).utf8)).count, 250) }
    func testPausePassesTheReasonAndTrimsIt() throws {
        _ = try text(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"pause_app","arguments":{"app":"Big","reason":"\#(String(repeating: "x", count: 900))"}}}"#)
        XCTAssertEqual(fake.changes.first?.prefix(2).map { $0 }, ["pause", "Big"]); XCTAssertEqual(fake.changes.first?[2].count, 140)
    }
    func testNonsenseGetsAnError() throws {
        for s in ["hello", #"{"jsonrpc":"2.0","id":1,"method":"nope"}"#, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"quit_app"}}"#] { XCTAssertNotNil(try call(s)["error"]) }
    }
    func testPrivateLine() throws {
        let p = "/tmp/pg-\(getpid()).sock"; defer { unlink(p) }
        XCTAssertEqual(Line.send(p, "pause", "X", "").status, "not_running")
        XCTAssertNotNil(Line.listen(p) { q, pid in Reply(true, "asked", "\(q.app) \(pid)") })
        XCTAssertEqual(Line.send(p, "pause", "X", "because").message, "X \(getpid())")        // the caller's identity comes from macOS
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as? Int, 0o600)
    }
}

final class KeepTests: XCTestCase {
    func testCrashReportsSurviveACleaner() throws {
        let t = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)").path, a = t + "/system", k = t + "/kept"; try FileManager.default.createDirectory(atPath: a, withIntermediateDirectories: true)
        try #"{"bug_type":"210"}"#.write(toFile: a + "/panic-1.panic", atomically: true, encoding: .utf8); try "x".write(toFile: a + "/other.diag", atomically: true, encoding: .utf8)
        XCTAssertEqual(Diagnostic.keep(from: a, to: k), 1); XCTAssertEqual(Diagnostic.keep(from: a, to: k), 0); XCTAssertEqual(Diagnostic.all(in: [a, k]).filter { $0.kind == .macCrash }.count, 1, "a copy isn't a second crash")
        try FileManager.default.removeItem(atPath: a + "/panic-1.panic"); XCTAssertEqual(Diagnostic.all(in: [a, k]).filter { $0.kind == .macCrash }.count, 1)
    }
}

final class DiagnosticTests: XCTestCase {
    func d(_ t: String, _ f: String = "/x/a_2026.diag", ago: Double = 0) -> Diagnostic { Diagnostic.parse(t, file: f, date: Date(timeIntervalSince1970: 1e9 - ago)) }
    let disk = "Date/Time:  x\nCommand:          helperd\nPath:             /Applications/Guard.app/Contents/Frameworks/helperd\nEvent:            disk writes\nAction taken:     none\nWrites caused:    2147.48 MB\nDuration:         4338.40s\n"
    func testBusyDiskIsANoteNotACrash() {
        let r = d(disk); XCTAssertEqual(r.kind, .heavyDisk); XCTAssertFalse(r.kind.matters); XCTAssertEqual(r.name, "Guard")
        let m = Words.explain(DiagnosticGroup(all: [r])); XCTAssertTrue(m.body.contains("2.1 GB in 72 minutes")); XCTAssertTrue(m.body.contains("nothing is broken"))
    }
    func testSimulatedCrashIsNotACrash() {
        XCTAssertEqual(d(#"{"bug_type":"309","is_simulated":1,"app_name":"Edge"}"#).kind, .hiccup)
        XCTAssertEqual(d(#"{"bug_type":"309","app_name":"Edge"}"#).kind, .appCrash)
        XCTAssertEqual(d(#"{"bug_type":"210"}"#).kind, .macCrash)
    }
    func testSummaryCountsOnlyRealCrashes() {
        let s = Words.summary([d(#"{"bug_type":"210"}"#), d(disk), d(disk)])
        XCTAssertEqual(s.title, "Your Mac crashed once"); XCTAssertTrue(s.body.contains("2 reports are routine"))
        XCTAssertEqual(Words.summary([d(disk)]).title, "Your Mac hasn't crashed")
    }
    func testARestartNobodyAskedForCountsOnlyWithoutACrashReport() {
        func reset(_ faults: String, _ at: String) -> Diagnostic { d(#"{"bug_type":"115","timestamp":"\#(at)","name":"Reset count"}"# + "\nReset count: 1\nBoot faults: \(faults)\nBoot stage: 0x0") }
        let r = reset("wdog,reset_in_1", "2026-12-27 07:36:55.00 -0500"); XCTAssertEqual(r.date.timeIntervalSince1970, 1_798_375_015)
        // The crash report is written after the restart too, so the two are minutes apart however long the Mac was off.
        let crash = Diagnostic(file: "/p.panic", date: r.date.addingTimeInterval(20), kind: .macCrash, name: "macOS", program: "p")
        XCTAssertEqual(Diagnostic.sudden([r, crash]).map(\.kind), [.restart, .macCrash])
        var old = crash; old.date = r.date.addingTimeInterval(-7200); XCTAssertEqual(Diagnostic.sudden([r, old]).map(\.kind), [.suddenRestart, .macCrash])
        XCTAssertEqual(Diagnostic.sudden([reset("", "2026-12-27 07:36:55.00 -0500")])[0].kind, .restart)
        let s = Words.summary(Diagnostic.sudden([r])); XCTAssertEqual(s.title, "Your Mac restarted without warning once")
        XCTAssertEqual(Words.summary(Diagnostic.sudden([r, old])).title, "Your Mac crashed once"); XCTAssertTrue(Words.summary(Diagnostic.sudden([r, old])).body.contains("also restarted without warning once"))
    }
    func testAnAppCrashKeepsItsOwnTimeWhenItsFileIsTouchedLater() {
        XCTAssertEqual(d(#"{"bug_type":"309","app_name":"X","timestamp":"2026-12-27 09:59:59.00 -0500"}"#).date.timeIntervalSince1970, 1_798_383_599)
        XCTAssertEqual(d(#"{"bug_type":"309","app_name":"X","timestamp":"soon"}"#).date.timeIntervalSince1970, 1e9)
    }
    func testOnlyTheWholeMacBreaksADay() {
        let w = CrashDay.week([(.macCrash, 3), (.appCrash, 3), (.appCrash, 2), (.appCrash, 2), (.suddenRestart, 1), (.outOfMemory, 0), (.heavyDisk, 0), (.appCrash, 7)])
        XCTAssertEqual(w, [3: CrashDay(mac: 1, apps: 1), 2: CrashDay(apps: 2), 1: CrashDay(sudden: 1)])
        XCTAssertEqual([3, 2, 1].map { w[$0]!.whole }, [true, false, true]); XCTAssertEqual(w[2]!.words, "2 app crashes"); XCTAssertNil(w[2]!.macWords)
        XCTAssertEqual(w[3]!.words, "your Mac crashed, 1 app crash"); XCTAssertEqual(w[1]!.macWords, "Mac restarted"); XCTAssertEqual(CrashDay().words, "no crashes")
    }
    func testRepeatsAreToldOnce() {
        let g = DiagnosticGroup.from([d(disk, ago: 9), d(disk), d(disk, ago: 5)])
        XCTAssertEqual(g.count, 1); XCTAssertEqual(g[0].all.count, 3); XCTAssertEqual(g[0].latest.date.timeIntervalSince1970, 1e9)
    }
    func testUnitsAreRead() {
        XCTAssertEqual(Diagnostic.bytes("34.36 GB"), "34 GB"); XCTAssertEqual(Diagnostic.bytes("2147.48 MB"), "2.1 GB"); XCTAssertNil(Diagnostic.bytes("lots"))
    }
    func testOneProgramOverItsLimitIsNotAShortage() {
        XCTAssertEqual(d("{\"bug_type\":\"298\"}\n\"reason\" : \"per-process-limit\"").kind, .overLimit)
        XCTAssertEqual(d("{\"bug_type\":\"298\"}\n\"reason\" : \"vm-pageshortage\"").kind, .outOfMemory)
    }
    func testNonsenseIsHandled() { XCTAssertEqual(d("").kind, .other); XCTAssertEqual(d("{{{", "/x/what.ips").kind, .other) }
}

final class RecorderTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)")
    let boot = Date(timeIntervalSince1970: 2_000_000)
    func r(_ ago: Double, _ free: Int) -> Reading { Reading(time: boot.addingTimeInterval(-ago), freePercent: free) }
    let big = [Usage(name: "Blender", bundlePath: "/Users/someone/Blender.app", memory: 9 << 30)]

    func testExplainsWhatCameBeforeACrash() throws {
        let rec = Recorder(folder: dir), p = PanicReport(file: "f", date: boot, process: nil, summary: "")
        rec.add(Sample(r(60, 9), apps: big)); rec.add(Sample(r(5, 3))); rec.add(Sample(r(-60, 80)))
        let s = try XCTUnwrap(rec.before(boot))
        XCTAssertEqual(s.m, 97); XCTAssertEqual(s.biggest?.name, "Blender")
        XCTAssertTrue(Words.crashed(p, before: s).body.contains("almost gone just before, and Blender"))
        XCTAssertTrue(Words.crashed(p, before: Sample(r(5, 70))).body.contains("Memory was fine"))
    }
    func testSurvivesALineCutShortByACrash() throws {
        let rec = Recorder(folder: dir); rec.add(Sample(r(9, 50)))
        rec.flush(); let h = try FileHandle(forWritingTo: rec.file); try h.seekToEnd(); try h.write(contentsOf: Data("{\"t\":19".utf8)); try h.close()
        XCTAssertEqual(rec.samples().count, 1)
    }
    func testNeverGrowsWithoutLimit() throws {
        let rec = Recorder(folder: dir, limit: 4000)
        for i in 0..<500 { rec.add(Sample(r(Double(500 - i), 50)), urgent: i % 20 == 19) }
        XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 4000); XCTAssertGreaterThan(rec.samples().count, 20); XCTAssertEqual(rec.samples().last?.t, 1_999_999)
    }
    func testOnlyTheOwnerCanReadIt() throws {
        let rec = Recorder(folder: dir); rec.add(Sample(r(1, 50))); rec.flush()
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: rec.file.path)[.posixPermissions] as? Int, 0o600)
    }
    func testRecordsNoPathsAndExportsNoNames() throws {
        let s = Sample(r(1, 50), apps: big), e = Sample(r(1, 50), event: "Blender is paused")
        func text(_ x: [Sample]) throws -> String { String(decoding: try JSONEncoder().encode(x), as: UTF8.self) }
        XCTAssertFalse(try text([s]).contains("someone"))
        let a = try text(Recorder.anonymous([s, e])); XCTAssertFalse(a.contains("Blender")); XCTAssertTrue(a.contains("App 1"))
    }
    func testSpikesAreNotAveragedAway() {
        XCTAssertTrue(Recorder.spark([Int](repeating: 5, count: 500) + [100] + [Int](repeating: 5, count: 500)).contains("█"))
    }
}

final class WordsAndTonesTests: XCTestCase {
    func testPlainNumbers() {
        XCTAssertEqual(Words.size(14 << 30), "14 GB"); XCTAssertEqual(Words.size(500 << 20), "500 MB")
        XCTAssertEqual(Words.duration(8), "a few seconds"); XCTAssertEqual(Words.duration(42), "about 40 seconds")
        XCTAssertEqual(Words.list(["A", "B", "C"]), "A, B and C")
    }
    func testNoJargon() {
        let a = PausedApp(name: "Blender", bundlePath: nil, startedBy: "Chat", mainPid: 1, members: [:], memory: 14 << 30)
        let u = Usage(name: "Blender", bundlePath: nil, memory: 1 << 30, cpu: 800)
        let all = [Words.paused(a), Words.low(u), Words.runningOut(u, seconds: 40), Words.cpu(u), Words.gpu("X"), Words.hot(critical: true, u),
                   Words.criticalNotPaused(u, automatic: true), Words.recovered([a]), Words.captureStuck, Words.blame("X"), Words.recordLost, Words.asks("Claude", "pause", "X", reason: ""),
                   Words.crashed(PanicReport(file: "f", date: Date(), process: "X", summary: "")), Words.access(Access(app: "X", uses: .camera, ai: true, since: 0), first: true)]
            + [Level.calm, .warning, .critical].flatMap { l in [0, 1].map { Words.headline(l, paused: $0) } } + [false, true].map { Words.headline(.calm, paused: 0, busy: $0, needs: 2) } + [Words.updated("0.6.3")]
            + Diagnostic.Kind.allCases.map { Words.explain(DiagnosticGroup(all: [Diagnostic(file: "f", date: Date(), kind: $0, name: "X", program: "x")])) }
        for m in all { for w in ["process", "PID", "swap", "kernel", "SIGSTOP", "replayd", "!", "RAM", "%"] {
            XCTAssertFalse((m.title + " " + m.body).replacingOccurrences(of: "processor", with: "").contains(w), "\(w) in \(m)") }
            XCTAssertLessThanOrEqual(m.title.count, 52) }
    }
    func testPanicReport() throws {
        let t = #"{"panicString" : "panic(cpu 1 caller 0x1234): Kernel tag check fault (expected x)\nPanicked task 0x5678: 10 pages, 3 threads: pid 99: Example\nPanicked thread"}"#
        let r = try XCTUnwrap(PanicReport.parse(t, file: "f", date: Date()))
        XCTAssertEqual(r.process, "Example"); XCTAssertEqual(r.summary, "Kernel tag check fault")
        XCTAssertNil(PanicReport.parse("{}", file: "f", date: Date()))
    }
    func testRapidSweepsHaveHeadroomAndNoLongQueue() { for kind in PluckedString.Kind.allCases {
        var sweep = StringSweep()
        let notes = PluckedString.notes.map { PluckedString.samples(hz: $0, pull: 2, kind: kind) }
        var mix = [Float](repeating: 0, count: Int(6 * PluckedString.rate) * 2)
        var hits = 0, starts = [Double]()
        for frame in 0..<120 {
            let t = Double(frame) / 60
            for j in notes.indices {
                let i = frame % 2 == 0 ? j : notes.count - j - 1
                guard let strike = sweep.strike(note: i, force: 1, now: t) else { continue }
                XCTAssertLessThan(strike.delay, 0.101)
                starts.append(t + strike.delay)
                let start = Int((t + strike.delay) * PluckedString.rate) * 2
                notes[i].withUnsafeBufferPointer { n in mix.withUnsafeMutableBufferPointer { m in for k in n.indices { m[start + k] += Float(strike.gain) * n[k] } } }
                hits += 1
            }
        }
        XCTAssertTrue((80...125).contains(hits), "\(hits)")
        XCTAssertLessThan(mix.reduce(0) { max($0, abs($1)) }, 0.8)
        let gaps = zip(starts.dropFirst(), starts).map { $0 - $1 }; XCTAssertGreaterThan(gaps.min()!, 0.0149); XCTAssertGreaterThan(gaps.max()! - gaps.min()!, 0.005, "a hand is never a clock")
        let alone = sweep.strike(note: 0, force: 1, now: 9)!.gain; XCTAssertTrue((0.28...0.32).contains(alone), "\(alone)")
    } }
    /// Starts and ends at nothing, never clips, falls away steadily, and is within five cents of its note.
    func testAPluckedStringIsCleanInTuneAndDiesAway() {
        for kind in PluckedString.Kind.allCases { for hz in PluckedString.notes {
            let both = PluckedString.samples(hz: hz, kind: kind), n = both.count / 2, s = (0..<n).map { both[$0 * 2] }; XCTAssertEqual(s.first!, 0); XCTAssertLessThan(abs(s.last!), 0.001); XCTAssertLessThanOrEqual(both.reduce(0) { max($0, abs($1)) }, 0.501)
            func loud(_ t: Double) -> Float { let i = Int(t * PluckedString.rate); return s[i..<i + 3200].reduce(0) { $0 + $1 * $1 } }
            XCTAssertGreaterThan(loud(0.02), loud(0.4)); XCTAssertGreaterThan(loud(0.4), loud(0.9))
            func strength(_ f: Double) -> Double { var a = 0.0, b = 0.0; for i in 3_000..<33_000 { let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i - 3_000) / 30_000), t = 2 * Double.pi * f * Double(i) / PluckedString.rate; a += Double(s[i]) * w * cos(t); b += Double(s[i]) * w * sin(t) }; return a * a + b * b }
            let best = stride(from: -20.0, through: 20, by: 2.5).max { strength(hz * pow(2, $0 / 1200)) < strength(hz * pow(2, $1 / 1200)) }!; XCTAssertLessThanOrEqual(abs(best), 5, "\(kind) \(hz)")
        } }
        let s = PluckedString.samples(hz: 440); XCTAssertEqual(PluckedString.wav(s).count, 44 + s.count * 2)
    }
    /// How much changes from one sample to the next, against how loud it is, is how bright it sounds.
    func testAHarderPullIsBrighterAndEveryNoteWarmsAsItFades() {
        func bright(_ s: ArraySlice<Float>) -> Float { var up: Float = 0, all: Float = 0; for i in s.indices.dropFirst(2) { let d = s[i] - s[i - 2]; up += d * d; all += s[i] * s[i] }; return up / all }
        for kind in PluckedString.Kind.allCases { for hz in [PluckedString.notes.first!, 220, PluckedString.notes.last!] {
            let all = (0..<PluckedString.pulls).map { PluckedString.samples(hz: hz, pull: $0, kind: kind) }, starts = all.map { bright($0[0..<6400]) }
            XCTAssertEqual(starts, starts.sorted(), "\(hz)"); XCTAssertGreaterThan(starts[2], starts[0] * 1.1, "\(kind) \(hz)")
            XCTAssertGreaterThan(starts[1], bright(all[1][38_400..<44_800]), "\(kind) \(hz)")
        } }
        XCTAssertEqual([0.35, 0.7, 1].map { PluckedString.pull(force: $0) }, [0, 1, 2])
    }
    func testEveryLineInAMenuHasItsOwnNoteAndThickOnesAreLower() {
        XCTAssertEqual(PluckedString.notes, PluckedString.notes.sorted(by: >))
        let widths = stride(from: 0.5, through: 12, by: 0.5).map { PluckedString.note(width: $0) }; XCTAssertEqual(widths, widths.sorted(), "thick lines sound lower")
        for w in [[1.3, 1.2, 1.5, 2, 1.8], [0.5, 0.5, 0.5], [30, 30, 30], Array(repeating: 1, count: 13)] {
            let n = PluckedString.tune(w); XCTAssertEqual(Set(n).count, w.count, "\(w)")
            for i in w.indices { for j in w.indices where w[i] < w[j] { XCTAssertLessThan(n[i], n[j]) } }
        }
        let many = PluckedString.tune((0..<40).map { 0.5 + Double($0) / 10 }); XCTAssertEqual(many, many.sorted()); XCTAssertEqual(many.first, 0); XCTAssertEqual(many.last, PluckedString.notes.count - 1)
        XCTAssertEqual(PluckedString.tune([]), []); XCTAssertEqual(PluckedString.Kind.pick(""), .harp); XCTAssertEqual(PluckedString.Kind.pick("steel"), .steel)
    }
}
