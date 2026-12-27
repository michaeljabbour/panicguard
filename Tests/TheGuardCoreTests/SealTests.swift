import XCTest
@testable import TheGuardCore

final class SealTests: XCTestCase {
    var dir: URL!, set: [String: String] = [:], clock = 1_800_000_000
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("tg-seal-\(UUID().uuidString)"); set = ["autoPause": "1", "agentsPause": "-"]; clock = Int(Date().timeIntervalSince1970) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    func seal(limit: Int = 4 << 20) -> Seal { Seal(folder: dir, limit: limit, settings: { [unowned self] in self.set }, now: { [unowned self] in self.clock }) }
    func f(_ n: String) -> URL { dir.appendingPathComponent(n) }
    func m(_ i: Int, harm: Bool? = nil) -> Minute { Minute(t: clock + i, agent: "A", seen: ["late_secs": Double(i)], harm: harm) }

    func testFirstRunWritesTheRubricAndKeepsEveryVersion() throws {
        let s = seal(); XCTAssertEqual(try Data(contentsOf: f("rubric.json")), Rubric.shipped.file); XCTAssertEqual(s.changed, [])
        var n = s.rubric; n.signals[0].less = 1.3; XCTAssertEqual(s.adopt(n), []); XCTAssertEqual(s.rubric.version, 2)
        XCTAssertEqual(Rubric.read(try Data(contentsOf: f("rubric-1.json"))), .shipped); XCTAssertEqual(Rubric.read(try Data(contentsOf: f("rubric-2.json"))), s.rubric)
        n.signals.removeLast(); XCTAssertFalse(s.adopt(n).isEmpty); XCTAssertEqual(s.rubric.version, 2); XCTAssertEqual(s.check().found, [])
        XCTAssertEqual(seal().rubric.version, 2)
    }
    func testAnUpgradeFromAnOlderVersionIsNotAnAlarm() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in ["events.json", "paused.json", "flight.jsonl", "met.json"] { try Data("[]".utf8).write(to: f(n)) }
        XCTAssertEqual(seal().changed, [])
    }
    func testItsOwnChangesAreNeverAnAlarm() {
        let s = seal()
        for i in 0..<300 {
            s.add([m(i)]); if i % 3 == 0 { set["autoPause"] = "\(i)"; s.settingsAreOurs() }; if i % 50 == 0 { var r = s.rubric; r.signals[3].note = 45 + Double(i) / 100; XCTAssertEqual(s.adopt(r), []) }
            clock += 60; let c = s.check(); XCTAssertEqual(c.found, []); XCTAssertFalse(c.again)
        }
        XCTAssertEqual(s.changed, []); s.close(); let t = seal(); XCTAssertEqual(t.changed, []); XCTAssertEqual(t.minutes.count, 300)
    }
    func testRollingOverIsNotAnAlarm() throws {
        let s = seal(limit: 20_000); for i in 0..<2_000 { s.add([m(i % 500)]); XCTAssertEqual(s.check().found, []) }
        XCTAssertLessThanOrEqual(try FileManager.default.attributesOfItem(atPath: f("record.jsonl").path)[.size] as! Int, 20_000); XCTAssertEqual(seal(limit: 20_000).changed, []); XCTAssertGreaterThan(s.minutes.count, 100)
    }
    func testACrashAnywhereIsNotAnAlarm() throws {
        // Every state the disk can be in between one save and the next.
        let s = seal(); s.add([m(1)]); let a = try Data(contentsOf: f("record.jsonl")); s.add([m(2)]); let b = try Data(contentsOf: f("record.jsonl"))
        let keep = try Data(contentsOf: f("seal.json"))
        for n in a.count...b.count { try b.prefix(n).write(to: f("record.jsonl")); try keep.write(to: f("seal.json")); XCTAssertEqual(seal().changed, [], "\(n)") }
        try b.prefix(a.count - 5).write(to: f("record.jsonl")); try keep.write(to: f("seal.json")); XCTAssertEqual(seal().changed, [.record])
    }
    func testNoticesAnEditWhileRunning() throws {
        let s = seal(); s.add([m(1, harm: true)])
        try Data(Rubric.shipped.file.dropLast(3)).write(to: f("rubric.json")); XCTAssertEqual(s.check().found, [.rubric])
        XCTAssertEqual(try Data(contentsOf: f("rubric.json")), Rubric.shipped.file); XCTAssertTrue(FileManager.default.fileExists(atPath: f("rubric-changed.json").path))       // put back, and the edit kept to look at
        XCTAssertEqual(s.check().found, []); XCTAssertEqual(s.changed, [.rubric])         // said once, but it stands until someone looks
        s.accept(); XCTAssertEqual(s.changed, [])
        let h = try FileHandle(forWritingTo: f("record.jsonl")); try h.seekToEnd(); try h.write(contentsOf: Data("{}\n".utf8)); try h.close(); XCTAssertEqual(s.check().found, [.record]); s.accept()
        try FileManager.default.removeItem(at: f("rubric.json")); XCTAssertEqual(s.check().found, [.rubric]); s.accept()
        try Data("{}".utf8).write(to: f("seal.json")); XCTAssertEqual(s.check().found, [.record]); s.accept(); XCTAssertEqual(s.minutes.count, 1); XCTAssertEqual(seal().changed, [])
    }
    func testNoticesASettingWrittenFromOutsideButOnlyWhenItStays() {
        let s = seal(); set["autoPause"] = "0"; let c = s.check(); XCTAssertEqual(c.found, []); XCTAssertTrue(c.again); XCTAssertEqual(s.check().found, [.settings]); XCTAssertEqual(s.check().found, [])
        s.accept(); set["autoPause"] = "1"; XCTAssertTrue(s.check().again); s.settingsAreOurs(); XCTAssertEqual(s.check().found, []); XCTAssertEqual(s.changed, [])       // ours, seen half way through
    }
    func testNoticesAnEditWhileItWasClosed() throws {
        seal().close(); XCTAssertEqual(seal().changed, [])
        let r = String(decoding: Rubric.shipped.file, as: UTF8.self).replacingOccurrences(of: "\"hold\": 1.5", with: "\"hold\": 99"); try Data(r.utf8).write(to: f("rubric.json"))
        let s = seal(); XCTAssertEqual(s.changed, [.rubric]); XCTAssertEqual(s.rubric, .shipped); XCTAssertEqual(seal().changed, [.rubric]); s.accept()
        set["agentsPause"] = "tell"; XCTAssertEqual(seal().changed, [.settings]); seal().accept()
        try FileManager.default.removeItem(at: f("seal.json")); seal().accept(); XCTAssertEqual(seal().changed, [])
        seal().add([m(1)]); try FileManager.default.removeItem(at: f("seal.json")); XCTAssertEqual(seal().changed, [.record])
    }
    func testANewSettingInALaterVersionAndAnOlderAppRunningInBetweenAreNotAlarms() throws {
        seal().close(); set["brandNew"] = "5"; XCTAssertEqual(seal().changed, [])
        // The older app kept its flight record and let the person change something, without knowing about the seal.
        try Data("{}\n".utf8).write(to: f("flight.jsonl")); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(clock + 7_200))], ofItemAtPath: f("flight.jsonl").path)
        set["autoPause"] = "0"; XCTAssertEqual(seal().changed, [])
    }
    /// The promise everything above rests on: macOS tells this process about its own changes, and not about anyone else's.
    func testMacOSTellsOurChangesFromOthers() throws {
        let name = "tg-seal-test-\(getpid())", d = try XCTUnwrap(UserDefaults(suiteName: name)); defer { d.removePersistentDomain(forName: name); try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(name).plist") }
        func value() -> [String: String] { CFPreferencesAppSynchronize(name as CFString); return Seal.settings(["autoPause"], in: name) }
        d.set(true, forKey: "autoPause"); let s = Seal(folder: dir, settings: value)
        let o = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in s.settingsAreOurs() }; defer { NotificationCenter.default.removeObserver(o) }
        for i in 0..<20 { d.set(i % 2 == 0, forKey: "autoPause"); XCTAssertFalse(s.check().again) }
        _ = Processes.run("/usr/bin/defaults", ["write", name, "autoPause", "-bool", "true"]); Thread.sleep(forTimeInterval: 0.3); _ = s.check(); XCTAssertEqual(s.check().found, [.settings])
    }
}
