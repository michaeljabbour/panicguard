import XCTest
@testable import TheGuardCore

/// Sessions with made-up programs. The clock is the real one, because the record skips files last written before the time asked for.
final class SessionTests: XCTestCase {
    let t = Int(Date().timeIntervalSince1970), dir = FileManager.default.temporaryDirectory.appendingPathComponent("tg-sessions-\(UUID().uuidString)")
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    func table(began: Int = 1_700_000_000) -> ProcessTable {
        Dictionary(uniqueKeysWithValues: [(10, 1, 5), (11, 10, 200), (12, 11, 300), (20, 11, 1000), (30, 1, 7)].map { (p: Int32, up: Int32, mb: UInt64) in (p, Proc(pid: p, ppid: up, uid: 501, path: "/x", memory: mb << 20, start: UInt64(began + Int(p)) * 1_000_000)) })
    }
    func rows(_ r: [[String: Any]]) throws -> [SessionRow] {
        let base: [String: Any] = ["source": "Claude", "id": "a1", "state": "tool", "seen": t - 5]
        return try JSONDecoder().decode([SessionRow].self, from: JSONSerialization.data(withJSONObject: r.map { base.merging($0) { $1 } }))
    }

    func testASessionIsItsProgramAndWhatThatStarted() throws {
        let x = SessionNote.from(try rows([["pid": 11, "used": 130_000, "window": 200_000, "tokens": 2_100_000], ["id": "b2", "pid": 20, "seen": t - 9], ["id": "c3", "pid": 20, "seen": t - 10]]), table(), now: t)
        XCTAssertEqual(x[0].mb, 500, "what another session started isn't counted twice"); XCTAssertEqual(x[0].c, 65); XCTAssertNil(x[0].o)
        XCTAssertEqual(x.map(\.mb), [500, 1000, 1000]); XCTAssertEqual(x[1].o, 1, "two in one program share its memory, and say so"); XCTAssertEqual(x[2].shared, "shared with 1 more")
        XCTAssertEqual(x[0].tokens, "Context 130K of 200K tokens, 65% full, 2.1M input tokens so far"); XCTAssertEqual(x[0].state, "Running a tool")
    }
    func testANumberUsedAgainIsNotTheSession() throws {
        var again = table(); again[11]!.start = UInt64(t - 2) * 1_000_000
        XCTAssertNil(SessionNote.from(try rows([["pid": 11, "seen": t - 60]]), again, now: t)[0].mb)
        XCTAssertNil(SessionNote.from(try rows([["pid": 11, "seen": t, "pid_seen": t - 60]]), again, now: t)[0].mb, "telemetry heard since doesn't make it the same program")
        XCTAssertEqual(SessionNote.from(try rows([["pid": 11, "seen": t - 1000]]), again, now: t), [], "its program has gone and nobody has heard from it")
        XCTAssertEqual(SessionNote.from(try rows([["pid": 11, "seen": t - 4000]]), table(), now: t)[0].state, "Running a tool, last heard 66 min before", "a quiet one still holds its memory")
        XCTAssertEqual(SessionNote.from(try rows([["pid": 11, "state": "closed"]]), table(), now: t), [])
    }
    func testOnlyWhatItShouldHoldIsKept() throws {
        for bad: [String: Any] in [["source": "secret"], ["id": "../secret"], ["state": "Secret words"], ["id": 5], ["seen": t + 900], ["seen": "secret"]] { XCTAssertEqual(SessionNote.from(try rows([bad]), table(), now: t), [], "\(bad)") }
        let x = SessionNote.from(try rows([["prompt": "secret", "cwd": "/secret", "used": -4, "tokens": "secret", "window": 0, "model": "tiny:1b \n<x>", "pid": 1e15]]), table(), now: t)
        XCTAssertEqual(x, [SessionNote(i: "a1", s: "Claude", e: "tool", q: 5, n: "tiny:1bx")]); XCTAssertFalse(String(decoding: try JSONEncoder().encode(x), as: UTF8.self).contains("secret"))
        XCTAssertEqual(SessionNote.from(try rows((0..<99).map { ["id": String($0, radix: 16)] }), table(), now: t).count, SessionNote.most)
    }
    func testAWeekOldSlowdownShowsItsSessions() throws {
        let slow = t - 7 * 86_400, r = SessionRecord(folder: dir)
        func then(_ at: Int) throws -> SessionMoment { SessionMoment(t: at, x: SessionNote.from(try rows([["pid": 11, "seen": at - 5, "tokens": 9000], ["id": "b2", "source": "Codex", "state": "approval", "pid": 20, "seen": at - 60]]), table(), now: at)) }
        for at in [slow - 60, slow, slow + 60] { r.add(try then(at)) }; for at in [slow + 120, slow + 180] { r.add(SessionMoment(t: at, x: [])) }; r.add(try then(t))
        // Read by another one, as after a restart, beside the reading of the same moment.
        let all = SessionRecord(folder: dir).read(since: Date(timeIntervalSince1970: Double(slow - 3600))); XCTAssertEqual(all.map(\.t), [slow - 60, slow, slow + 60, slow + 120, t], "that they had gone is said once")
        func at(_ s: Int) -> [SessionNote] { SessionMoment.at(Date(timeIntervalSince1970: Double(s)), all) }
        let x = at(slow + 30); XCTAssertEqual(x.map(\.e), ["tool", "approval"]); XCTAssertEqual(x.map(\.mb), [500, 1000]); XCTAssertEqual(x[0].k, 9000)
        XCTAssertEqual(at(slow + 130), []); XCTAssertEqual(at(slow - 200), []); XCTAssertEqual(at(slow + 3000), [])
    }
    func testLimitsAreWrittenWhenTheyChange() throws {
        let r = SessionRecord(folder: dir), end = t + 9000, one = [SessionNote(i: "a1", s: "Claude", e: "tool")]
        for (s, u, e) in [(0, 40, end), (60, 40, end + 5), (120, 41, end), (180, 41, end), (720, 41, end)] { r.add(SessionMoment(t: t + s, x: one, l: [LimitNote(s: "Claude", m: 300, u: u, r: e)])) }
        let all = r.read(since: Date(timeIntervalSince1970: Double(t))); XCTAssertEqual(all.map { $0.l?.first?.u }, [40, nil, 41, nil, 41])
        func at(_ s: Int) -> [LimitNote] { SessionMoment.limits(at: Date(timeIntervalSince1970: Double(s)), all) }
        XCTAssertEqual(at(t + 90).first?.u, 40); XCTAssertEqual(at(t - 1), []); XCTAssertEqual(at(t + 720 + 700), []); XCTAssertEqual(at(end + 1), [])
        XCTAssertNil(try JSONDecoder().decode(SessionMoment.self, from: Data(#"{"t":5,"x":[]}"#.utf8)).l, "lines from before are still read")
        let l = { PlanLimit(source: "Claude", minutes: 300, used: $0, resets: nil, seen: 0) }; XCTAssertEqual(LimitNote.from([l(99.9), l(100)]).map(\.u), [99, 100])
    }
    func testItsSizeIsBound() throws {
        let five = SessionMoment(t: t, x: (0..<5).map { SessionNote(i: "317ef19c02aa4d1\($0)", s: "Claude", e: "tool", q: 12, k: 2_100_000, u: 130_000, w: 200_000, c: 65, mb: 1200) })
        let day = try JSONEncoder().encode(five).count * 60 * 10; XCTAssertGreaterThanOrEqual((Keep.sessionsMB << 20) / day, 14, "five sessions, ten hours a day, for two weeks")
        let r = SessionRecord(folder: dir, limit: 32_000); for i in 0..<400 { r.add(SessionMoment(t: t + i, x: five.x)) }
        XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 32_000); XCTAssertEqual(r.read(since: .distantPast).last?.t, t + 399)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("sessions.jsonl").path)[.posixPermissions] as? Int, 0o600)
    }
    func testThisProgramIsMeasured() throws {
        let now = Int(Date().timeIntervalSince1970), x = SessionNote.from(try rows([["pid": Int(getpid()), "seen": now]]), Processes.snapshot(cpu: false), now: now); XCTAssertGreaterThan(try XCTUnwrap(x.first?.mb), 0)
    }
}
