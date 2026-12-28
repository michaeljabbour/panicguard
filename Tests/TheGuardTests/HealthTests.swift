import XCTest
import TheGuardCore
@testable import TheGuard

final class HealthTests: XCTestCase {
    func testContextUsesRecentBudgetOnly() throws {
        func value(_ metrics: String) throws -> Double? {
            let data = #"{"source":"Claude","id":"abc","state":"working","progress":990,"seen":990,\#(metrics)}"#
            return try JSONDecoder().decode(HealthRow.self, from: Data(data.utf8)).context(1000)
        }
        XCTAssertEqual(try value(#""used":810,"window":1000"#), 81)
        XCTAssertEqual(try value(#""percent":93,"used":3,"window":1000"#), 93)
        XCTAssertNil(try value(#""tokens":6000,"window":1000"#))
        XCTAssertNil(try value(#""percent":92,"context_seen":1"#))
        XCTAssertNil(try value(#""used":60"#))
        XCTAssertEqual(ContextBar.level(74), .green)
        XCTAssertEqual(ContextBar.level(75), .amber)
        XCTAssertEqual(ContextBar.level(90), .red)
    }
    func testReportedContextSupersedesRawEstimate() throws {
        let data = #"{"id":"test","source":"Claude","state":"unknown","progress":995,"seen":999,"percent":69,"used":276368,"window":1000000}"#
        let row = try JSONDecoder().decode(HealthRow.self, from: Data(data.utf8))
        XCTAssertEqual(row.context(1000), 69)
        XCTAssertEqual(row.status(1000), "Context reported")
        XCTAssertFalse(row.detail(1000).contains("remaining"))
        XCTAssertFalse(row.detail(1000).contains("Progress"))
    }
    func testWholeMacPrecisionAndLiveCount() {
        var app = AppLoad(name: "Claude", memoryMB: 1000, memory: 1, cpu: 0, gpu: 0)
        app.sampledCPU = 0.34
        XCTAssertEqual(app.cpuLabel, "0.3%")
        app.sampledCPU = 0.01
        XCTAssertEqual(app.cpuLabel, "<0.1%")
        app.sampledCPU = 0
        XCTAssertEqual(app.cpuLabel, "0%")
        let live = [Sense.camera, .screen].map { Access(app: "Call", uses: $0, ai: false, since: 0) }
        XCTAssertEqual(MenuState.activeNames(live + [Access(app: "Other", uses: .keyboard, ai: true, since: 0)]), ["Call"])
    }
    func testUpwardSweepOrder() {
        let model = LineModel()
        let wires = [10, 30, 50].map { LineModel.Wire(String($0), CGPoint(x: 0, y: $0), CGPoint(x: 100, y: $0), 2) }
        let slips = model.drag(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 50, y: 0), wires)
        XCTAssertEqual(slips.map(\.id), ["50","30","10"])
    }
    func testStalenessAndWaitsTakePrecedence() throws {
        func sample(_ state: String, _ seen: Int = 990) throws -> HealthRow {
            let data = #"{"source":"Claude","id":"123","state":"\#(state)","progress":1,"seen":\#(seen),"started":1,"used":800,"window":1000}"#
            return try JSONDecoder().decode(HealthRow.self, from: Data(data.utf8))
        }
        XCTAssertEqual(try sample("approval").status(1000), "Needs approval")
        XCTAssertEqual(try sample("limited").status(1000), "Rate limited")
        XCTAssertTrue(try sample("tool").status(1000).contains("Possible stall"))
        XCTAssertTrue(try sample("tool", 1).status(1000).contains("Stale"))
        XCTAssertTrue(try sample("tool").detail(1000).contains("200 remaining"))
    }
}
