import XCTest
@testable import TheGuard
import TheGuardCore

final class ComputerReadingsTests: XCTestCase {
    func testOverviewUsesMeasuredRatiosAndTheDiskCheck() throws {
        let items = ComputerReading.overview(.sample)
        XCTAssertEqual(items.map(\.value), ["46 GB", "37 GB", "5.2", "64%"])
        XCTAssertEqual(items.map(\.fraction), [46.0 / 64, 38_000.0 / 953_000, 5.2 / 16, 0.64])
        XCTAssertEqual(items.filter(\.caution).map(\.name), ["Disk free"])
    }

    func testMissingValuesAreNotZeroAndDesktopHasNoBatteryDial() {
        let c = Conditions(power: .noBattery, saving: nil, virtualMachine: nil, processors: nil, diskMB: nil, proxy: nil)
        let items = ComputerReading.overview(c)
        XCTAssertEqual(items.map(\.name), ["Memory available", "Disk free"])
        XCTAssertTrue(items.allSatisfy { $0.fraction == nil && $0.value == "Unknown" && !$0.caution })
    }

    func testOverloadIsVisibleAndZeroIsARealReading() {
        let c = Conditions(power: .plugged, saving: nil, virtualMachine: false, processors: .init(4, of: 4),
                           diskMB: .init(0, of: 30_000), proxy: nil, availableMB: .init(500, of: 16_384), load: 8.5, chargePercent: 0)
        let items = ComputerReading.overview(c)
        XCTAssertEqual(items.map(\.value), ["500 MB", "0 MB", "8.5", "0%"])
        XCTAssertEqual(items.filter(\.caution).map(\.name), ["Disk free", "Load · 1 min"])
        XCTAssertEqual(items.last?.fraction, 0)
    }
}
