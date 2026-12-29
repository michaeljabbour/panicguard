import Darwin
import XCTest
@testable import TheGuard
@testable import TheGuardCore

/// The app itself, on a folder of its own and one small program that these tests start.
@MainActor final class StoppingTests: XCTestCase {
    private let share = Prefs.d.object(forKey: "agentsShare")
    override func tearDown() { Prefs.d.set(share, forKey: "agentsShare") }
    private func frozen(_ w: Watch) throws -> (Process, PausedApp) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["60"]; try p.run(); addTeardownBlock { kill(p.processIdentifier, SIGCONT); p.terminate() }
        w.drill(on: p.processIdentifier); let c = Candidate(name: "Big", bundlePath: nil, pids: [p.processIdentifier], mainPid: p.processIdentifier, memory: 3 << 30, startedBy: nil)
        let a = try XCTUnwrap(w.pauser?.pause(c)); w.paused = w.pauser!.paused; return (p, a)
    }
    nonisolated private func stopped(_ p: Int32) -> Bool { Processes.run("/bin/ps", ["-o", "stat=", "-p", "\(p)"]).hasPrefix("T") }
    /// Never the person's own folder, whatever ran before this.
    private func watch() -> Watch { let d = FileManager.default.temporaryDirectory.appendingPathComponent("stopping-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); addTeardownBlock { try? FileManager.default.removeItem(at: d) }; let w = Watch(folder: d); w.startTurns(); return w }

    /// What an emergency froze is the person's to let go, whether or not agents take turns.
    func testNoAgentUndoesAnEmergency() throws {
        let a = AgentID(id: 1, pid: 1, name: "codex")
        for on in [false, true] {
            Prefs.d.set(on, forKey: "agentsShare"); let w = watch(), (p, _) = try frozen(w)
            XCTAssertEqual(w.asked(.init(verb: "resume", app: "Big"), by: "codex", [:], agent: a).status, "refused"); XCTAssertTrue(stopped(p.processIdentifier)); w.stop(); XCTAssertFalse(stopped(p.processIdentifier))
        }
    }
    /// Just started, it can't know what the person used a minute ago. So it asks, even if agents may act.
    func testItAsksWhileItCantKnow() throws { try askedWhileNew(knowsUse: false) }
    /// A test copy in a folder of its own may be told it knows, so checks can hold a program without a person to answer.
    func testATestCopyMaySkipAsking() throws { try askedWhileNew(knowsUse: true) }
    private func askedWhileNew(knowsUse: Bool) throws {
        Prefs.d.set(true, forKey: "agentsShare"); let was = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); Prefs.d.setVolatileDomain(["agentsPause": "tell"], forName: UserDefaults.argumentDomain); defer { Prefs.d.setVolatileDomain(was, forName: UserDefaults.argumentDomain) }
        let p = Process(), dir = FileManager.default.temporaryDirectory.appendingPathComponent("Asked \(getpid()).app/Contents/MacOS"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let exe = dir.appendingPathComponent("Asked"); try? FileManager.default.copyItem(atPath: "/bin/sleep", toPath: exe.path); _ = Processes.run("/usr/bin/codesign", ["-f", "-s", "-", exe.path])      // a copy of a system program is stopped by macOS until it is signed again
        p.executableURL = exe; p.arguments = ["60"]; try p.run(); addTeardownBlock { p.terminate(); try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
        usleep(300_000); XCTAssertNotEqual(Processes.startTime(p.processIdentifier), 0, "the program to ask about is running")
        let w = watch(); w.knowsUse = knowsUse; w.drill(on: p.processIdentifier); let r = w.asked(.init(verb: "pause", app: "Asked \(getpid())"), by: "codex", Processes.snapshot(cpu: false), agent: AgentID(id: 1, pid: 1, name: "codex"))
        XCTAssertEqual(r.status, knowsUse ? "paused" : "asked", r.message); XCTAssertEqual(stopped(p.processIdentifier), knowsUse); w.stop()
    }
    /// Quitting lets go before it waits for anything.
    func testLettingGoComesFirst() throws {
        let w = watch(), (p, _) = try frozen(w), pid = p.processIdentifier; XCTAssertTrue(stopped(pid))
        let seen = expectation(description: "it runs again while other work is still going on"), busy = DispatchSemaphore(value: 0)
        w.work.async { _ = busy.wait(timeout: .now() + 5) }
        DispatchQueue.global().async { for _ in 0..<100 { if !self.stopped(pid) { seen.fulfill(); break }; usleep(20_000) }; busy.signal() }
        w.stop(); wait(for: [seen], timeout: 0.1)
    }
}
