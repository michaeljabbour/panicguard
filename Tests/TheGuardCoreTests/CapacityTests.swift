import XCTest
@testable import TheGuardCore

final class CapacityTests: XCTestCase {
    let now = 10000
    func row(_ provider: String = "Claude", _ left: Double, group: String = "default",
             slot: String = "default", seen: Int = 10000, reset: Int = 20000,
             history: [[Double]] = []) -> Allowance {
        Allowance(provider: provider, slot: slot, bucket: group, seen: seen, minutes: 300,
                  remaining: left, reset: reset, amount: nil, spent: nil, history: history)
    }

    func testBucketsAndAccountsStaySeparate() {
        let c = Capacity([row("Antigravity", 4, group: "claude"), row("Antigravity", 60, group: "gemini"),
                          row("Claude", 90), row("Claude", 0, slot: "work")], alternatives: ["Claude"])
        let a = c.advice(provider: "Antigravity", slot: "default", bucket: "claude", bid: 76, now: now)
        XCTAssertEqual(a.suggested_bid, 38)
        XCTAssertEqual(a.consider, "Claude")
        XCTAssertEqual(c.advice(provider: "Antigravity", slot: "default", bucket: nil, bid: 76, now: now).status, "choose_bucket")
        XCTAssertEqual(c.advice(provider: "Claude", slot: "work", bucket: nil, bid: 76, now: now).status, "defer")
        XCTAssertEqual(c.advice(provider: "Claude", slot: "default", bucket: nil, bid: 76, now: now).status, "available")
    }

    func testStaleAndResetNeverReduceABid() {
        let c = Capacity([row("Claude", 0, seen: 6000), row("Claude", 0, reset: now), row("Claude", 0, seen: 11000)])
        let a = c.advice(provider: "Claude", slot: "default", bucket: nil, bid: 73, now: now)
        XCTAssertEqual(a.status, "unknown")
        XCTAssertEqual(a.suggested_bid, 73)
    }

    func testConservativeForecast() {
        XCTAssertEqual(row("Claude", 50, history: [[9400,60],[8800,70]]).depletion(now), 13000)
        XCTAssertNil(row("Claude", 50, history: [[9400,60],[8800,56]]).depletion(now))
        XCTAssertNil(row("Claude", 50, history: [[9400,60]]).depletion(now))
        XCTAssertNil(row("Claude", 50, reset: 10100, history: [[9400,60],[8800,70]]).depletion(now))
    }

    func testPreviewAndDeferralNeverReserve() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let seal = Seal(folder: folder, settings: { [:] })
        let agents = Agents(totalMB: 64000)
        let desk = Desk(agents: agents, seal: seal, pauser: { nil })
        let caller = Desk.Caller(agent: AgentID(id: 13, pid: 17, name: "Demo"), families: [:], usedMB: 100)
        agents.meet(caller.agent)
        agents.look([13: Family(agent: caller.agent, kin: [], readable: true)], .init(usedMB: 100))
        var q = Line.Request(verb: "claim")
        q.provider = "Claude"; q.mb = 1000; q.preview = true; q.uses = ["Blender"]
        let t = Int(Date().timeIntervalSince1970)
        desk.capacity = Capacity([row("Claude", 0, seen: t, reset: t+300)])
        desk.startupWarnings = ["blender"]
        let preview = try XCTUnwrap(desk.answer(q, caller, now: now).turn)
        XCTAssertEqual(preview.answer, "preview")
        XCTAssertNil(preview.claim)
        XCTAssertNotNil(preview.compatibility)
        XCTAssertEqual(preview.advice?.status, "defer")
        var files = Line.Request(verb: "claim"); files.files = [WorkFile(root: "/r", path: "src")]; files.preview = true
        let look = try XCTUnwrap(desk.answer(files, caller, now: now).turn)
        XCTAssertEqual(look.answer, "preview", "files alone need no memory, in a preview too")
        XCTAssertNil(look.claim)
        XCTAssertEqual(agents.renew(caller.agent, 1, now: now).answer == "go", false, "and nothing was claimed")
        q.preview = false; desk.adjustBids = true
        XCTAssertEqual(desk.answer(q, caller, now: now).status, "defer")
        XCTAssertTrue(agents.notes(for: 13).isEmpty)
        desk.adjustBids = false
        let turn = try XCTUnwrap(desk.answer(q, caller, now: now).turn)
        XCTAssertEqual(turn.answer, "go")
        _ = agents.release(caller.agent, try XCTUnwrap(turn.claim), now: now + 1, outcome: "failed")
        XCTAssertTrue(agents.decisions.contains { $0.text.contains("reported failure") })
    }

    func testBlenderSignatureOnFaultingThreadOnly() throws {
        let body = """
        {"bug_type":"309","app_name":"Blender","app_version":"5.2.1"}
        {"procLaunch":"2026-12-29 19:12:12.0631 -0500","captureTime":"2026-12-29 19:12:12.5524 -0500",
        "parentProc":"codex","exception":{"signal":"SIGSEGV"},"faultingThread":0,
        "threads":[{"frames":[{"symbol":"supports_barycentric_whitelist"},{"symbol":"metal_is_supported"},{"symbol":"WM_init"}]},{"frames":[]}]}
        """
        let d = Diagnostic.parse(body, file: "one.ips", date: Date())
        let failure = try XCTUnwrap(d.startup)
        XCTAssertTrue(failure.metal)
        XCTAssertEqual(failure.launcher, "Codex")
        var other = d; other.file = "two.ips"
        let group = DiagnosticGroup(all: [d, other])
        XCTAssertEqual(group.similar, 2)
        let detail = group.startupSummary(samples: [Sample(Reading(time: failure.captured))])!
        XCTAssertTrue(detail.contains("5.3.0"))
        XCTAssertTrue(detail.contains("normal"))
        let mismatched = body.replacingOccurrences(of: "Thread\":0", with: "Thread\":1")
        XCTAssertEqual(Diagnostic.parse(mismatched, file: "x", date: Date()).startup?.metal, false)
        let late = body.replacingOccurrences(of: "12.5524", with: "45.5524")
        XCTAssertNil(Diagnostic.parse(late, file: "x", date: Date()).startup)
    }
}
