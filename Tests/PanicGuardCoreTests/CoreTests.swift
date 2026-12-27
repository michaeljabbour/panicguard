import XCTest
@testable import PanicGuardCore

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

final class PauserTests: XCTestCase {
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
        let h = try FileHandle(forWritingTo: rec.file); try h.seekToEnd(); try h.write(contentsOf: Data("{\"t\":19".utf8)); try h.close()
        XCTAssertEqual(rec.samples().count, 1)
    }
    func testNeverGrowsWithoutLimit() throws {
        let rec = Recorder(folder: dir, limit: 4000)
        for i in 0..<500 { rec.add(Sample(r(Double(500 - i), 50))) }
        let total = try [rec.file, rec.older].reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int) ?? 0) }
        XCTAssertLessThan(total, 9000); XCTAssertEqual(rec.samples().last?.t, 1_999_999)
    }
    func testOnlyTheOwnerCanReadIt() throws {
        let rec = Recorder(folder: dir); rec.add(Sample(r(1, 50)))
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
                   Words.criticalNotPaused(u, automatic: true), Words.recovered([a]), Words.captureStuck]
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
    func testTonesAreCleanAndDistinct() {
        for t in Tone.allCases {
            let s = t.samples()
            XCTAssertLessThanOrEqual(s.map(abs).max()!, 0.81); XCTAssertLessThan(abs(s.first!), 0.01); XCTAssertLessThan(abs(s.last!), 0.01)
            XCTAssertLessThan(Double(s.count) / 44_100, 2.5); XCTAssertEqual(t.wav().count, 44 + s.count * 2)
        }
    }
}
