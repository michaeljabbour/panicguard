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
        XCTAssertFalse(menu.spots().contains(.connections))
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
