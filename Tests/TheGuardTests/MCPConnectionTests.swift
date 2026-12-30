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
        watch.openAgents = { destination = $0 }
        XCTAssertTrue(menu.spots().contains(.connections))
        XCTAssertEqual(menu.rows().count, 6)
        menu.click(.ai)
        XCTAssertTrue(menu.wide)
        XCTAssertFalse(menu.ai)
        XCTAssertEqual(menu.rows().count, 10)
        XCTAssertTrue(menu.spots().contains(.connections))
        menu.click(.connections)
        XCTAssertEqual(destination, .connections)
        menu.click(.agents)
        XCTAssertEqual(destination, .health)
        watch.open = "Mail"
        _ = menu.press(.escape)
        XCTAssertFalse(menu.wide)
        XCTAssertTrue(menu.rows().contains { $0.id == "Mail" })
        XCTAssertEqual(ConnectionsView.description(MCPConnection.sample), "3 × Resources")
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
        XCTAssertTrue(state.spots().contains(.update))
        XCTAssertEqual(state.says(.update), "Check for updates")
        state.click(.connections)
        XCTAssertEqual(model.tab, .agents)
        XCTAssertEqual(model.agentPage, .connections)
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
        let badge = MenuState.badge(active: 2, claims: 3, update: true)
        XCTAssertEqual(badge.title, " 2 AI 3 ↑")
        XCTAssertTrue(badge.spoken.contains("Update available"))
        XCTAssertEqual(MenuState.badge(active: 0, claims: 0, update: false).title, "")
    }

    func testOnlyFreshReadingsAppearInNowAndMenu() throws {
        let t = Int(Date().timeIntervalSince1970)
        let state = AIStatus.read(HealthRow.sample(), MCPConnection.sample, now: t)
        XCTAssertEqual(state.context, 81)
        XCTAssertEqual(state.connections, 3)
        XCTAssertNil(AIStatus.read(HealthRow.sample(), [], now: t + 1800).context)
        let records = StudioAgents.watch(StudioAgents.sample()).resources.rows
        let low = try XCTUnwrap(AIStatus.lowest(records, now: t))
        XCTAssertEqual(AIStatus.balance(low), "Claude 9% left")
        XCTAssertNil(AIStatus.lowest(records, now: t + 7200))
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
