import Darwin
import XCTest
@testable import TheGuardCore

/// Found by a review before release: ways that somebody's own programs could have been frozen, stayed frozen, or slipped past.
final class SafetyTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
    var started: [Int32: UInt64] = [:]
    override func setUp() { try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { for (p, at) in started where Processes.startTime(p) == at { kill(p, SIGCONT); kill(p, SIGKILL) }; try? FileManager.default.removeItem(at: dir) }

    private func kin(_ pid: Int32, _ ppid: Int32, _ path: String, _ mb: UInt64 = 1, own: Bool = false) -> Kin { Kin(pid: pid, ppid: ppid, id: UInt64(pid), parent: UInt64(ppid), start: 7, path: path, bytes: mb << 20, own: own) }
    private func wait(_ s: String, _ ok: () -> Bool) { for _ in 0..<200 { if ok() { return }; usleep(20_000) }; XCTFail(s) }
    private func stopped(_ p: Int32) -> Bool { Processes.run("/bin/ps", ["-o", "stat=", "-p", "\(p)"]).hasPrefix("T") }
    /// A stand-in agent with no family but its own. It starts one small helper each time it's asked to.
    private func agent() throws -> Int32 {
        let code = "$SIG{USR1}=sub{ $g=1 }; $SIG{CHLD}='IGNORE'; $|=1; open(my $r,'>',$ARGV[0]); close $r; while(1){ if($g){ $g=0; if(!fork){ exec '/bin/sleep','60' } } select undef,undef,undef,0.02 }"
        // It says when it listens. Asked any earlier, the signal would end it.
        let ready = dir.appendingPathComponent("ready-\(UUID().uuidString)").path
        let t = Processes.run("/bin/sh", ["-c", "/usr/bin/perl -e \"$0\" \"$1\" >/dev/null 2>&1 & echo $!", code, ready]), pid = try XCTUnwrap(Int32(t.trimmingCharacters(in: .whitespacesAndNewlines)))
        started[pid] = Processes.startTime(pid); wait("it became an orphan") { getppid() != 0 && Processes.path(pid)?.contains("perl") == true && Families.number(pid) != nil }; wait("it listens") { FileManager.default.fileExists(atPath: ready) }; return pid
    }
    private func helper(_ f: Families, _ a: AgentID) throws -> Kin {
        let had = Set(f.sample()[a.id]?.work.map(\.pid) ?? []); kill(a.pid, SIGUSR1); var k: Kin?
        wait("it started a helper") { k = f.sample()[a.id]?.work.first { !had.contains($0.pid) && $0.path == "/bin/sleep" }; return k != nil }
        let x = try XCTUnwrap(k); started[x.pid] = x.start; return x
    }
    private func desk() -> (Desk, Pauser) { let p = Pauser(file: dir.appendingPathComponent("p.json")); return (Desk(agents: Agents(totalMB: 65_536), seal: Seal(folder: dir, settings: { [:] }), pauser: { p }), p) }

    // MARK: who takes part

    /// Asking something by hand once must not make the terminal, and all that is run in it, an agent.
    func testAPersonAtATerminalIsNoAgent() throws {
        let us = "/Applications/TheGuard.app/Contents/MacOS/TheGuard", term = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        func who(_ p: [String]) -> (Int, app: Bool, bare: Bool)? { Families.outermost(p.enumerated().map { kin(Int32(900 - $0), $0 == p.count - 1 ? 1 : Int32(899 - $0), $1) }) }
        for chain in [[us, "/bin/zsh", "/usr/bin/login", term], [us, "/bin/bash", "/bin/zsh", "/usr/bin/login", term], [us, "/bin/zsh"], [us, "/bin/zsh", "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"]] {
            let o = try XCTUnwrap(who(chain)); XCTAssertTrue(o.bare, "\(chain)"); XCTAssertEqual(o.0, 0, "only the command itself")
        }
        XCTAssertEqual(who([us, "/bin/zsh", "/opt/codex", "/bin/zsh", "/usr/bin/login", term])?.0, 2); XCTAssertEqual(who([us, "/bin/zsh", "/opt/codex", "/bin/zsh"])?.bare, false)
        XCTAssertEqual(who([us, "/bin/zsh", "/opt/codex", "/bin/zsh", "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"])?.0, 2, "an agent in an editor's terminal is still the agent")
    }
    func testLookingLeavesNoTrace() throws {
        let f = Families(), pid = try agent(), a = try XCTUnwrap(f.agent(of: pid, .looks)); XCTAssertTrue(f.isEmpty); XCTAssertEqual(a.id, Families.number(pid))
        XCTAssertEqual(Desk.prepare(.init(verb: "turns"), pid: pid, f)?.agent, a); XCTAssertTrue(f.isEmpty)
        XCTAssertEqual(f.agent(of: pid), a); XCTAssertFalse(f.isEmpty)
    }

    // MARK: what stays frozen, and what gets away

    /// Held while idle, then it starts something. That is frozen too, and it can't be let go by the agent.
    func testHeldWithNothingRunning() throws {
        let (d, p) = desk(), pid = try agent(), a = try XCTUnwrap(d.families.agent(of: pid)), f = d.families
        d.agents.look(f.sample(), .init(usedMB: 9_000)); let id = try XCTUnwrap(d.agents.claim(a, ClaimAsk(mb: 900), now: 100).claim)
        d.agents.act(.hold, on: id, now: 101); d.perform(101); XCTAssertTrue(p.paused.isEmpty)
        let k = try helper(f, a); d.tick(105, f.sample(), usedMB: 9_000, short: false, freeMB: 40_000)
        XCTAssertEqual(p.paused.first?.members.keys.sorted(), [k.pid]); XCTAssertTrue(stopped(k.pid)); XCTAssertFalse(stopped(pid), "never the agent itself")
        let two = try helper(f, a), more = d.emergency(106); XCTAssertTrue(more.contains { $0.members[two.pid] != nil }, "in an emergency it's looked at first"); XCTAssertTrue(stopped(two.pid))
        d.own(p.paused[0], by: a); XCTAssertFalse(d.mayResume(p.paused[0], a))
        d.personResumed(p.paused[0], now: 110); for x in p.paused { p.resume(x) }; XCTAssertFalse(stopped(k.pid)); XCTAssertNil(d.agents.hold(of: a.id))
    }
    /// The agent goes while its work is paused. It stays paused, and the person can still let it go.
    func testWhatWasPausedWaitsForThePersonEvenIfTheAgentCloses() throws {
        let (d, p) = desk(), pid = try agent(), a = try XCTUnwrap(d.families.agent(of: pid)), f = d.families
        d.agents.look(f.sample(), .init(usedMB: 9_000)); XCTAssertEqual(d.agents.claim(a, ClaimAsk(mb: 900, uses: ["simulator"]), now: 100).answer, "go")
        let k = try helper(f, a), turn = try XCTUnwrap(d.agents.parties[a.id]?.turns.first?.c.id)
        d.agents.act(.hold, on: turn, now: 101); d.perform(101); XCTAssertTrue(stopped(k.pid))
        kill(pid, SIGKILL); wait("it has gone") { Families.number(pid) != a.id }
        d.tick(105, f.sample(), usedMB: 9_000, short: false, freeMB: 40_000); XCTAssertTrue(d.agents.known.isEmpty); XCTAssertTrue(stopped(k.pid))
        let x = try XCTUnwrap(p.paused.first); d.personResumed(x, now: 110); p.resume(x); XCTAssertTrue(p.paused.isEmpty); XCTAssertFalse(stopped(k.pid))
    }
    /// One agent can run several sessions. In an emergency the heaviest job goes first, and the rest only if that wasn't enough.
    func testAnEmergencyTakesTheHeaviestJobFirst() {
        let f = Family(agent: AgentID(id: 100, pid: 100, name: "codex"), kin: [kin(100, 50, "/opt/codex", 9, own: true), kin(101, 100, "/opt/node", 200), kin(102, 101, "/opt/rustc", 4_000), kin(103, 100, "/opt/python", 700), kin(104, 100, "/opt/go", 500)])
        XCTAssertEqual(f.holdable(heaviest: true)?.0.pids.sorted(), [101, 102]); XCTAssertEqual(f.holdable(excluding: [101, 102])?.0.pids.sorted(), [103, 104]); XCTAssertEqual(f.holdable()?.0.pids.count, 4)
    }
    /// What the agent started is spared while it is in front, with everything that belongs to it. The terminal around the agent isn't a hiding place.
    func testTheAppInFrontIsSparedWhole() {
        let app = "/tmp/x/Game.app/Contents/", f = Family(agent: AgentID(id: 100, pid: 100, name: "codex"), kin: [kin(100, 50, "/opt/codex", 9, own: true), kin(101, 100, app + "MacOS/Game", 300), kin(102, 101, "/opt/render", 300), kin(103, 1, app + "XPC/Helper", 300), kin(104, 100, "/opt/rustc", 700)])
        XCTAssertEqual(f.around([101]), [101, 102, 103]); XCTAssertEqual(f.holdable(excluding: f.around([101]))?.0.pids, [104]); XCTAssertEqual(f.around([50]), [50])
    }

    // MARK: what looks like someone else's doing

    /// Stopped between the seal and the rubric, or between the seal and the version kept beside it.
    func testACrashWhileSavingRulesIsNobodysDoing() throws {
        let s = Seal(folder: dir, settings: { [:] }), file = dir.appendingPathComponent("rubric.json"), old = try Data(contentsOf: file)
        let seal = dir.appendingPathComponent("seal.json"); var r = s.rubric; r.signals[0].less = 1.3; XCTAssertEqual(s.adopt(r), []); let new = try Data(contentsOf: file); XCTAssertNotEqual(old, new)
        // The disk as it is at that moment: the seal knows the new one and the one before, and the file is still the old one.
        var k = try JSONDecoder().decode(Seal.Kept.self, from: Data(contentsOf: seal)); XCTAssertNil(k.rubricBefore, "only while it is being written")
        k.rubricBefore = String(decoding: old, as: UTF8.self); try JSONEncoder().encode(k).write(to: seal); try old.write(to: file)
        let again = Seal(folder: dir, settings: { [:] }); XCTAssertEqual(again.changed, []); XCTAssertEqual(again.rubric.version, 2); XCTAssertEqual(try Data(contentsOf: file), new)
        try old.write(to: file); XCTAssertEqual(Seal(folder: dir, settings: { [:] }).changed, [.rubric], "after that, putting the old one back is someone's doing")
    }
    /// The disk is full, or the folder can't be written. Whatever got through, the next start raises no alarm.
    func testAFailedWriteIsNobodysDoing() throws {
        let s = Seal(folder: dir, settings: { [:] }); s.add([Minute(t: Int(Date().timeIntervalSince1970), agent: "codex", seen: [:])])
        chmod(dir.path, 0o500); var r = s.rubric; r.signals[0].less = 1.3; _ = s.adopt(r); s.add([Minute(t: Int(Date().timeIntervalSince1970), agent: "codex", seen: [:])]); chmod(dir.path, 0o700)
        XCTAssertEqual(Seal(folder: dir, settings: { [:] }).changed, [])
    }
    func testRefusalsAreForgotten() {
        let a = Agents(totalMB: 65_536), w = AgentID(id: 1, pid: 1, name: "codex"); func f() -> [UInt64: Family] { [1: Family(agent: w, kin: [kin(1, 0, "/opt/codex", 9, own: true)])] }
        a.look(f(), .init(usedMB: 9_000)); for i in 0..<50 { a.refusedPause(w, app: "App \(i)", undoes: false, now: 100) }; XCTAssertEqual(a.parties[1]?.noes.count, 50)
        a.tick(800, f(), .init(usedMB: 9_000)); XCTAssertEqual(a.parties[1]?.noes.count, 0)
    }
}

final class ReportTests: XCTestCase {
    /// People are shown one figure for memory everywhere. What macOS acts on is a different one, and stays inside.
    func testTheReportSaysWhatTheMenuSays() {
        let r = Reading(freePercent: 93, usedBytes: 40 << 30, totalBytes: 64 << 30), all = (0..<9).map { _ in Sample(r) }
        XCTAssertTrue(Recorder.report(all, totalMB: 64 << 10).contains("now 63%, highest 63%")); XCTAssertEqual(all[0].used(of: 64 << 10), 63)
    }
}
