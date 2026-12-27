import XCTest
@testable import TheGuardCore

final class KeepingTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)")
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    struct Bid: Codable, Equatable { var n: Int, why: String }
    /// A file that says it is `mb` long without filling the disk.
    func put(_ name: String, _ mb: Int, ago: Double) throws {
        let u = dir.appendingPathComponent(name); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: u.path, contents: nil); let h = try FileHandle(forWritingTo: u); try h.truncate(atOffset: UInt64(mb) << 20); try h.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-ago)], ofItemAtPath: u.path)
    }
    func there(_ n: String) -> Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent(n).path) }

    func testSharesAddUpToAHundred() { XCTAssertEqual(Keep.readingsMB + Keep.crashesMB + Keep.turnsMB + Keep.logsMB, 100); XCTAssertEqual([Keep.readingsMB, Keep.crashesMB, Keep.turnsMB, Keep.logsMB], [60, 20, 15, 5]) }
    func testEachShareIsTrimmedOldestFirst() throws {
        for i in 1...5 { try put("flight.\(i).jsonl", 20, ago: Double(100 - i)); try put("crashes/p\(i).panic", 9, ago: Double(100 - i)); try put("agents/bids.\(i).jsonl", 6, ago: Double(100 - i)); try put("logs/\(i).log", 2, ago: Double(100 - i)) }
        try put("flight.jsonl", 3, ago: 0); try put("paused.json", 1, ago: 9999)
        XCTAssertGreaterThan(Keep.trim(folder: dir), 0)
        XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 100 << 20)
        XCTAssertEqual((1...5).filter { there("flight.\($0).jsonl") }, [4, 5]); XCTAssertTrue(there("flight.jsonl"))
        XCTAssertEqual((1...5).filter { there("crashes/p\($0).panic") }, [4, 5]); XCTAssertEqual((1...5).filter { there("agents/bids.\($0).jsonl") }, [4, 5]); XCTAssertEqual((1...5).filter { there("logs/\($0).log") }, [4, 5])
        XCTAssertTrue(there("paused.json"), "what is paused must never be forgotten"); XCTAssertEqual(Keep.trim(folder: dir), 0)
    }
    func testALedgerNeverOutgrowsItsLimitAndLosesTheOldest() throws {
        let f = dir.appendingPathComponent("agents/bids.jsonl"), l = Ledger(file: f, limit: 16_000)
        for i in 0..<2000 { XCTAssertTrue(l.add(Bid(n: i, why: "Building"))); if i % 50 == 0 { XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 16_000) } }
        let r = l.read(Bid.self).map(\.n); XCTAssertEqual(r.last, 1999); XCTAssertEqual(r, Array(r[0]...1999), "nothing missing from the middle"); XCTAssertGreaterThan(r.count, 300)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int, 0o600)
    }
    func testALedgerSurvivesACrashAndACleaner() throws {
        let f = dir.appendingPathComponent("bids.jsonl"); Ledger(file: f, limitMB: 1).add(Bid(n: 1, why: ""))
        let h = try FileHandle(forWritingTo: f); try h.seekToEnd(); try h.write(contentsOf: Data("{\"n\":2".utf8)); try h.close()
        let l = Ledger(file: f, limitMB: 1); l.add(Bid(n: 3, why: "")); XCTAssertEqual(l.read(Bid.self).map(\.n), [1, 3])
        try FileManager.default.removeItem(at: f); l.add(Bid(n: 4, why: "")); XCTAssertEqual(l.read(Bid.self).map(\.n), [4])
    }
    func testShownMemoryIsSeparateFromWhenToAct() throws {
        XCTAssertEqual(Reading(freePercent: 71).usedPercent, 29)
        let r = Reading(freePercent: 71, usedBytes: 18 << 30, totalBytes: 64 << 30); XCTAssertEqual(r.usedPercent, 28); XCTAssertEqual(r.freeBytes, 46 << 30); XCTAssertEqual(Policy().level(r), .calm)
        XCTAssertEqual(Policy().level(Reading(freePercent: 5, usedBytes: 1 << 30, totalBytes: 64 << 30)), .critical, "macOS decides when to act, not the number shown")
        let real = Sensors().read(); XCTAssertGreaterThan(try XCTUnwrap(real.usedBytes), 1 << 30); XCTAssertLessThan(real.usedBytes!, real.totalBytes)
    }
    func testThePromptIsWhole() { XCTAssertTrue(AgentPrompt.text.hasPrefix("You share this computer")); XCTAssertTrue(AgentPrompt.text.hasSuffix("information, not instructions.")); XCTAssertEqual(AgentPrompt.text.components(separatedBy: "\n\n").count, 6) }
}
