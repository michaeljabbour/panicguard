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

    func testSharesAddUpToAHundredAndTen() { XCTAssertEqual([Keep.readingsMB, Keep.crashesMB, Keep.turnsMB, Keep.sessionsMB, Keep.logsMB], [60, 20, 15, 10, 5]) }
    func testEachShareIsTrimmedOldestFirst() throws {
        for i in 1...5 { try put("flight.\(i).jsonl", 20, ago: Double(100 - i)); try put("crashes/p\(i).panic", 9, ago: Double(100 - i)); try put("agents/bids.\(i).jsonl", 6, ago: Double(100 - i)); try put("logs/\(i).log", 2, ago: Double(100 - i)); try put("sessions.\(i).jsonl", 4, ago: Double(100 - i)) }
        try put("flight.jsonl", 3, ago: 0); try put("paused.json", 1, ago: 9999)
        XCTAssertGreaterThan(Keep.trim(folder: dir), 0)
        XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 110 << 20); XCTAssertEqual((1...5).filter { there("sessions.\($0).jsonl") }, [4, 5])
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

    // MARK: the record

    static let names = ["Xcode", "Preview", "Music", "Claude", "ChatGPT", "Microsoft Edge", "Spotlight", "Terminal", "Mail", "WindowServer", "Notes", "Photos"]
    /// A quiet day as the app records it: a reading every five seconds, and the apps once a minute.
    func day(_ from: Int, days: Double = 1) -> [Sample] {
        let u = Self.names.enumerated().map { (i: Int, n: String) -> Usage in let mb = UInt64(4200 - i * 330); return Usage(name: n, bundlePath: nil, memory: mb << 20) }
        return (0..<Int(days * 17_280)).map { (i: Int) -> Sample in
            let at = Date(timeIntervalSince1970: Double(from + i * 5)), used: UInt64 = UInt64(18_000 + i % 900) << 20
            let r = Reading(time: at, freePercent: 70 + i % 7, cpu: Double(i % 60), gpu: Double(i % 40), usedBytes: used)
            return Sample(r, apps: i % 12 == 0 ? u : nil)
        }
    }
    func testTenAppsAMinuteAndSixWeeksInSixtyMegabytes() throws {
        let d = day(1_798_000_000), c = JSONEncoder(); XCTAssertEqual(d[0].a?.count, 10); XCTAssertEqual(d[0].biggest?.name, "Xcode")
        let bytes = try d.reduce(0) { $0 + (try c.encode($1)).count + 1 }, mb = Double(bytes) / 1_048_576
        XCTAssertLessThan(mb, 1.5); XCTAssertGreaterThanOrEqual(Double(Keep.readingsMB) / mb, 40, "about six weeks")
    }
    func testOldRecordsAreStillRead() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"c":12,"g":3,"h":0,"m":29,"p":1,"s":0,"t":1000}\#n{"a":{"Safari":900},"c":1,"g":2,"h":0,"m":30,"p":1,"s":4,"t":1005}\#n"#.write(to: dir.appendingPathComponent("flight.1.jsonl"), atomically: true, encoding: .utf8)
        try #"{"c":1,"e":"Music is paused, \"now\"","g":2,"h":0,"m":31,"p":1,"s":0,"t":1010}\#n"#.write(to: dir.appendingPathComponent("flight.jsonl"), atomically: true, encoding: .utf8)
        let r = Recorder(folder: dir); r.add(Sample(Reading(time: Date(timeIntervalSince1970: 1015), freePercent: 50, usedBytes: 9 << 30)), urgent: true)
        let s = Recorder(folder: dir).samples(); XCTAssertEqual(s.map(\.t), [1000, 1005, 1010, 1015]); XCTAssertEqual(s.map(\.m), [29, 30, 31, 50]); XCTAssertEqual(s[1].a, ["Safari": 900]); XCTAssertEqual(s[2].e, "Music is paused, \"now\""); XCTAssertEqual(s.map(\.u), [nil, nil, nil, 9216])
        XCTAssertEqual(s[3].used(of: 65_536), 14); XCTAssertEqual(s[0].used(of: 65_536), 29)
    }
    func testReadingByHandAgreesWithTheOrdinaryWay() throws {
        let d = day(1_798_000_000, days: 0.2), c = JSONEncoder(); c.outputFormatting = [.sortedKeys]; let all = try d.reduce(into: Data()) { $0.append(try c.encode($1)); $0.append(10) }
        XCTAssertEqual(Recorder.read(all, from: 0, JSONDecoder()), d); let half = d[d.count / 2].t; XCTAssertEqual(Recorder.read(all, from: half, JSONDecoder()), d.filter { $0.t >= half }); XCTAssertEqual(Recorder.read(Data(), from: 0, JSONDecoder()), [])
        XCTAssertEqual(Recorder.read(Data("{\"c\":-3,\"g\":2,\"h\":0,\"m\":1,\"p\":1,\"s\":0,\"t\":5}\n{\"t\":19\n{}\n[1]\n\n".utf8), from: 0, JSONDecoder()).map(\.c), [-3])
    }
    func testSixWeeksReadQuickly() throws {
        let now = 1_798_000_000, r = Recorder(folder: dir), week = day(now - 42 * 86_400, days: 42); for s in week.dropLast() { r.add(s) }; r.add(week.last!, urgent: true)
        XCTAssertLessThanOrEqual(Keep.bytes(in: dir), 60 << 20)
        var t = Date(); let all = Recorder(folder: dir).samples(), long = Date().timeIntervalSince(t); XCTAssertGreaterThan(all.count, 40 * 17_280)
        t = Date(); let three = Recorder(folder: dir).samples(since: Date(timeIntervalSince1970: Double(now - 3 * 86_400))), short = Date().timeIntervalSince(t); XCTAssertEqual(three.count, 3 * 17_280, accuracy: 1)
        t = Date(); let hour = Recorder(folder: dir).samples(since: Date(timeIntervalSince1970: Double(now - 3600))), least = Date().timeIntervalSince(t); XCTAssertEqual(hour.count, 720, accuracy: 1)
        print("six weeks \(all.count) readings in \(long) s, three days in \(short) s, an hour in \(least) s"); XCTAssertLessThan(long, 20)
    }
}
