import XCTest
@testable import TheGuardCore

final class WeeklyTests: XCTestCase {
    func testOnlyRecognizedNamesAndAggregateCounts() {
        var s = Sample(Reading(time: Date(timeIntervalSince1970: 990000), freePercent: 50, cpu: 25, gpu: 12))
        s.a = ["Claude": 22, "Secret Person": 99, "Claude /Users/alice": 43, "alice@example.org": 777]
        var old = s; old.t = 1; old.a = ["Safari": 2]
        var note = s; note.e = "private text"
        let summary = Weekly.summary([s,old,note], now: 1000000)
        XCTAssertTrue(summary.contains("Claude 100%")); XCTAssertTrue(summary.contains("Other 100%"))
        for text in ["alice","Secret","private","Safari","990000","777"] { XCTAssertFalse(summary.contains(text)) }
        let hw = Weekly.hardware(model:"MacBook-alice", cpu:"Intel Alice", gpu:"Apple M5 Max Alice")
        XCTAssertFalse(hw.lowercased().contains("alice"))
    }
    func testHourlyThrottle() {
        XCTAssertTrue(Updates.due(last: 0, now: 20)); XCTAssertTrue(Updates.due(last: 100000, now: 50), "a clock that was set back")
        XCTAssertFalse(Updates.due(last: 100000, now: 103599))
        XCTAssertTrue(Updates.due(last: 100000, now: 103600))
    }
}
