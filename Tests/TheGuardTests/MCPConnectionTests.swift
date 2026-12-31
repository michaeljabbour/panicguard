import XCTest
@testable import TheGuard
import TheGuardCore

final class MCPConnectionTests: XCTestCase {
    func testLiveChecksProcessIdentityAndCleansStaleMarkers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bridge = MCPConnection(name: MCPConnection.client("codex-mcp-client"), scope: "Resources")
        let file = try XCTUnwrap(bridge.mark(in: folder))
        XCTAssertEqual(MCPConnection.live(in: folder), [bridge])
        XCTAssertEqual(try Data(contentsOf: file).count, 0)
        XCTAssertEqual(MCPConnection.client("client /user/private/path"), "Unknown client")
        let stale = folder.appendingPathComponent("\(getpid()).1.Codex.Full tools")
        try FileManager.default.moveItem(at: file, to: stale)
        XCTAssertEqual(MCPConnection.live(in: folder), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
    }

    /// As the real clients name themselves in the handshake, read on December 31, 2026.
    func testRealClientsAreKnownByTheirOwnNames() {
        for (raw, name) in [("claude-code", "Claude Code"), ("codex-mcp-client", "Codex"), ("gemini-cli-mcp-client", "Gemini CLI"), ("qwen-cli-mcp-client-theguard", "Qwen Code"),
                            ("opencode", "OpenCode")] { XCTAssertEqual(MCPConnection.client(raw), name) }
    }

    func testOnlyAKnownClientLeavesProofThatItConnected() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        MCPConnection.saw("Unknown client", program: "/a/TheGuard", in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        MCPConnection.saw("Codex", program: "/a/TheGuard", in: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Codex.json"])
        let note = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("Codex.json"))) as? [String: Any])
        XCTAssertEqual(note["program"] as? String, "/a/TheGuard")
        XCTAssertLessThan(abs(try XCTUnwrap(note["at"] as? Double) - Date().timeIntervalSince1970), 60)
    }

    func testARowSaysConnectedOnlyWithProof() {
        XCTAssertEqual(MCPProfile(name: "Codex", status: "Registered", scope: "Resources", skill: "Installed").next, "Registered · Resources · Not seen connecting yet")
        XCTAssertEqual(MCPProfile(name: "Codex", status: "Registered", scope: "Resources", skill: "Installed", proof: "Last connected today at 10:12").next, "Registered · Resources · Last connected today at 10:12")
    }

    func testACheckOfTheHooksNeverTurnsAFailureIntoGoodNews() {
        XCTAssertEqual(SessionSetup.repairs(""), "")
        XCTAssertEqual(SessionSetup.repairs("Claude tested\nCodex broken"), "Session activity hooks tested: Claude Code.\nSession activity can\u{2019}t be recorded: Codex. Install TheGuard again, then check again.")
        XCTAssertEqual(SessionSetup.repairs("Claude off"), "Session activity hooks are turned off in: Claude Code.")
        for failed in ["Setup failed", "Setup could not start", "Setup busy", "Python 3.9 or later needed", "Claude working"] { XCTAssertTrue(SessionSetup.repairs(failed).contains("wasn\u{2019}t checked"), failed) }
    }

    /// The script says what is wrong and ends with 1. That must reach the person, not "Setup failed".
    func testACheckThatFoundTroubleIsShownWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("s.py")
        func say(_ s: String, _ action: MCPSetup.Action) throws -> String { try Data(s.utf8).write(to: script); return MCPSetup.execute(action, script: script, binary: script) }
        XCTAssertEqual(try say("print('It is off.')\nraise SystemExit(1)", .repair), "It is off.")
        XCTAssertTrue(try say("raise SystemExit(1)", .repair).hasPrefix("Setup failed"))
        XCTAssertTrue(try say("print('It is off.')\nraise SystemExit(1)", .register).hasPrefix("Setup failed"))
    }

    func testSymlinkDoesNotRedirectSessionMarkers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: folder.deletingLastPathComponent())
        XCTAssertNil(MCPConnection(name: "OpenCode", scope: "Full tools").mark(in: folder))
        XCTAssertEqual(MCPConnection.live(in: folder), [])
    }

}

@MainActor final class FlyoutTests: MadeUp {
    func testHighlightsPrioritizeApprovalsAndStalls() {
        let rows = HealthRow.sample()
        let menu = PressureMenu.highlights(rows.reversed(), now: Int(Date().timeIntervalSince1970))
        XCTAssertEqual(menu.map(\.source), ["Claude", "Amplifier", "Codex"])
    }

    func testMCPMenuDestinationAndSize() {
        let watch = StudioMenu.watch(.calm)
        let menu = MenuState(watch)
        menu.grouped = false
        menu.canExpand = true
        var destination: AgentsView.Page?
        var tools = false
        watch.openTools = { tools = true }
        watch.openAgents = { destination = $0 }
        XCTAssertTrue(menu.spots().contains(.connections), "nothing reports yet, so the small menu says how to connect")
        watch.feed.pretend(HealthRow.sample())
        XCTAssertFalse(menu.spots().contains(.connections)); XCTAssertTrue(menu.spots().contains(.agents))
        menu.extra = true; XCTAssertTrue(menu.spots().contains(.connections), "still one step away"); menu.extra = false
        XCTAssertEqual(menu.rows().count, 6)
        menu.click(.size)
        XCTAssertTrue(menu.wide)
        XCTAssertEqual(menu.rows().count, 10)
        XCTAssertTrue(menu.spots().contains(.connections))
        menu.click(.connections)
        XCTAssertTrue(tools)
        XCTAssertNil(destination)
        menu.click(.agents)
        XCTAssertEqual(destination, .health)
        watch.open = "Mail"
        _ = menu.press(.escape)
        XCTAssertFalse(menu.wide)
        XCTAssertTrue(menu.rows().contains { $0.id == "Mail" })
        XCTAssertEqual(ConnectionsView.description(MCPConnection.sample), "3\u{A0}×\u{A0}Resources")
    }

    func testAgentsThatWaitComeFirstAndAreCounted() throws {
        let watch = StudioMenu.watch(.calm), menu = MenuState(watch); watch.feed.pretend(HealthRow.sample()); watch.resources.rows = StudioAgents.exampleAllowances()
        XCTAssertEqual(watch.feed.needs.map(\.name), ["theguard · Claude", "site · Codex", "notes · Amplifier"]); XCTAssertEqual(watch.feed.needs.map(\.kind), [.approval, .stall, .failures])
        let spots = menu.spots(), first = try XCTUnwrap(spots.firstIndex(of: .need("317ef1"))); XCTAssertLessThan(first, try XCTUnwrap(spots.firstIndex(of: .reading(.memory)))); XCTAssertTrue(spots.contains(.allNeeds), "two are shown, and the rest are one click away")
        XCTAssertEqual(AppDelegate.signs(watch).signs.map(\.text), ["3", "1"], "who waits, and who is listening")
        XCTAssertEqual(watch.feed.limits.map { Int($0.used) }, [64, 38, 22]); XCTAssertEqual(watch.feed.fullest?.row.id, "317ef1")
        var page: AgentsView.Page?; watch.openAgents = { page = $0 }; menu.click(.need("317ef1")); XCTAssertEqual(page, .health, "without a program to bring forward, it opens Agents")
        XCTAssertGreaterThan(AppDelegate.signs(watch).image(beside: Mark.well.image()).size.width, Mark.well.image().size.width); XCTAssertTrue(AppDelegate.signs(watch).image(beside: Mark.well.image()).isTemplate)
    }
}

final class ParticipationTests: XCTestCase {
    func testRenewalIsSeparateFromConnection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bridge = MCPConnection(name: MCPConnection.client("antigravity-ide"), scope: "Resources")
        XCTAssertEqual(bridge.name, "Antigravity")
        let file = try XCTUnwrap(bridge.mark(in: folder))
        var activity = MCPActivity()
        func update(_ answer: String) throws -> String? {
            let response = AgentServer.json(TurnReply(answer, "private", claim: 123))
            let data = try JSONSerialization.data(withJSONObject: ["result":["content":[["text":response]]]])
            activity.observe(String(decoding: data, as: UTF8.self), renewing: answer == "go", marker: file, now: Int(Date().timeIntervalSince1970))
            return MCPConnection.live(in: folder).first?.phase
        }
        XCTAssertEqual(try update("wait"), "Participating")
        XCTAssertEqual(try update("wait"), "Participating")
        XCTAssertEqual(try update("go"), "Coordinating")
        XCTAssertEqual(try update("released"), "Participating")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("private"))
    }
}

@MainActor final class ConnectionEntryTests: MadeUp {
    func testDirectNavigationAndDailyUpdateAction() {
        let (w, state) = menu(.calm)
        let model = ConsoleModel(folder: nil)
        w.openAgents = { model.showAgents($0) }
        w.openTools = { model.showTools() }
        XCTAssertFalse(state.spots().contains(.update)); state.extra = true
        XCTAssertTrue(state.spots().contains(.update))
        XCTAssertEqual(state.says(.update), "Check for updates")
        state.click(.connections)
        XCTAssertEqual(model.tab, .settings)
        XCTAssertEqual(model.section, .tools)
        model.showAgents(.health)
        XCTAssertEqual(model.agentPage, .health)
        w.newer = "0.6.0"
        XCTAssertEqual(state.says(.update), "Install 0.6.0 and restart")
        w.installing = true
        XCTAssertEqual(state.says(.update), "Downloading…")
        w.downloadPercent = 27
        XCTAssertEqual(state.says(.update), "Downloading 27%")
        w.downloadPercent = 100
        XCTAssertEqual(state.says(.update), "Verifying…")
    }

    func testOnlyFreshReadingsAppearInNowAndMenu() {
        let w = StudioAgents.watch(StudioAgents.sample()), t = w.feed.now
        XCTAssertEqual(w.feed.fullest.map { Int($0.value) }, 81)
        XCTAssertEqual(w.feed.limits.map { "\($0.source) \($0.title) \(Int($0.used))" }, ["Claude 5-hour limit 64", "Claude Weekly limit 38", "Codex Weekly limit 22"])
        XCTAssertEqual(PlanLimit.latest(w.feed.limits, now: t + 9000).map(\.title), ["Weekly limit", "Weekly limit"], "the short one has started again")
        w.resources.rows = []; XCTAssertEqual(w.feed.limits, [])
    }

    func testCustomProfilesCannotBeRemovedAndReportsAreSeparate() throws {
        let data = Data(#"[{"name":"Codex","status":"Registered","managed":false},{"name":"Cursor","status":"Ready"}]"#.utf8)
        let profiles = try JSONDecoder().decode([MCPProfile].self, from: data)
        XCTAssertFalse(profiles[0].canRemove)
        XCTAssertFalse(profiles[0].canAdd)
        XCTAssertTrue(profiles[1].canAdd)
        XCTAssertFalse(SourceChoice.codex.hook)
        XCTAssertTrue(SourceChoice.context.hook)
        XCTAssertTrue(SourceChoice.ollama.local)
        XCTAssertEqual(SourceChoice.antigravity.cli, "agy")
        XCTAssertNil(SourceChoice.gemini.cli)
    }
}
