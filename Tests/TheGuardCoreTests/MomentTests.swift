import XCTest
@testable import TheGuardCore

final class MomentTests: XCTestCase {
    let apps = [("Xcode", 4300), ("Preview", 2970), ("Music", 2250), ("Claude", 1840), ("ChatGPT", 1430), ("Edge", 1330), ("Spotlight", 1230), ("Terminal", 1130), ("Mail", 690), ("WindowServer", 480), ("Notes", 100), ("Tiny", 40)], total = 65_536
    func width(_ b: Bundle256) -> Double { Double(b.name.count) * 7.5 + 100 }

    // C1: 256 lines at true scale
    func testLinesAreMemoryAtTrueScale() {
        let b = Bundle256.group(apps, usedMB: 18_330, totalMB: total); XCTAssertEqual(b.count, 11); XCTAssertEqual(b[0].name, "Xcode"); XCTAssertEqual(b[0].count, 17); XCTAssertEqual(b.last?.isRest, true)
        XCTAssertEqual(b.reduce(0) { $0 + $1.count }, 72, "18 of 64 GB is 72 of 256 lines"); for (x, y) in zip(b, b.dropFirst()) { XCTAssertEqual(x.at + x.count, y.at) }
        for x in b { XCTAssertEqual(Double(x.count), Double(x.mb) / 256, accuracy: 1.01, x.name) }
    }
    func testAnyMixStaysInsideWhatIsUsed() {
        for used in stride(from: 0, through: 65_536, by: 1111) { for k in [0.1, 1, 3, 9] {
            let b = Bundle256.group(apps.map { ($0.0, Int(Double($0.1) * k)) }, usedMB: used, totalMB: total), lit = Int((Double(used) / 65_536 * 256).rounded())
            XCTAssertEqual(b.reduce(0) { $0 + $1.count }, lit, "\(used) \(k)"); XCTAssertTrue(b.allSatisfy { $0.count > 0 }) } }
        XCTAssertEqual(Bundle256.group([], usedMB: 0, totalMB: 0).count, 0)
    }
    /// The number is never covered, and no name runs off the window or into another, however full the Mac is.
    func testNothingCoversTheNumber() {
        for size in [CGSize(width: 900, height: 328), CGSize(width: 1080, height: 408), CGSize(width: 1900, height: 800)] { for k in stride(from: 0.2, through: 3.5, by: 0.1) {
            let raw = apps.map { ($0.0, Int(Double($0.1) * k)) }, used = Int(18_330 * k), crowded = !HarpPlan.fits(size, Bundle256.group(raw, usedMB: used, totalMB: total), width: width)
            let b = Bundle256.group(raw, usedMB: used, totalMB: total, most: HarpPlan.rows(size, crowded: crowded)), p = HarpPlan(size, b, crowded: crowded, width: width)
            let boxes = b.indices.map { (i: Int) -> CGRect in let l = p.labels[i], y: CGFloat = CGFloat(l.y) + 3; return CGRect(x: CGFloat(l.x), y: y, width: CGFloat(width(b[i])), height: 15) }
            for (i, r) in boxes.enumerated() { XCTAssertFalse(r.intersects(p.number), "\(size) \(k) \(b[i].name)"); XCTAssertLessThanOrEqual(r.maxX, size.width); XCTAssertGreaterThanOrEqual(r.minY, 0); for j in boxes.indices where j > i { XCTAssertFalse(r.intersects(boxes[j]), "\(size) \(k) \(b[i].name) \(b[j].name)") }
                XCTAssertFalse(CGRect(x: CGFloat(Double(p.left) + Double(b[i].at) * Double(p.pitch)), y: 0, width: CGFloat(Double(b[i].count) * Double(p.pitch)), height: CGFloat(p.ends[i])).intersects(p.number), "\(k) lines over the number") }
            XCTAssertGreaterThan(p.font, 70); XCTAssertLessThanOrEqual(p.senses.maxY, size.height)
        } }
        let b = Bundle256.group(apps, usedMB: 18_330, totalMB: total), s = CGSize(width: 1080, height: 408), p = HarpPlan(s, b, crowded: false, width: width)
        XCTAssertEqual(p.hit(CGPoint(x: 30, y: 100), b, width: width)?.name, "Xcode"); XCTAssertEqual(p.hit(CGPoint(x: p.labels[2].x + 5, y: p.labels[2].y + 8), b, width: width)?.name, "Music"); XCTAssertNil(p.hit(CGPoint(x: 800, y: 300), b, width: width))
    }

    // C2: going back
    func sample(_ t: Int, _ a: [String: Int], used: Int? = nil) -> Sample { var s = Sample(Reading(time: Date(timeIntervalSince1970: Double(t)), freePercent: 70, cpu: 12, gpu: 3, usedBytes: used.map { UInt64($0) << 20 }, totalBytes: 64 << 30)); s.a = a; return s }
    func testAnyMomentShowsWhatWasRunningThen() {
        let r = [sample(1000, ["Blender": 9000], used: 12_000), sample(1060, ["Blender": 20_000], used: 24_000), sample(9000, ["Mail": 700])]
        func at(_ t: Double) -> Moment? { Moment.at(Date(timeIntervalSince1970: t), r, totalMB: total) }
        XCTAssertEqual(at(1010)?.apps, ["Blender": 9000]); XCTAssertEqual(at(1055)?.apps, ["Blender": 20_000]); XCTAssertEqual(at(1055)?.memory, 37); XCTAssertEqual(at(9001)?.bundles().map(\.name), ["Mail", Bundle256.others]); XCTAssertEqual(at(9001)?.usedMB, 30 * total / 100, "older records only have the percentage")
        XCTAssertNil(at(5000), "asleep, which isn't the same as empty"); XCTAssertNil(at(0)); XCTAssertNil(Moment.at(Date(), [], totalMB: total)); XCTAssertTrue(at(1055)!.text.contains("Blender 20 GB"))
    }
    func testReplayTakesTenSecondsAndStops() {
        XCTAssertEqual(Moment.replay(from: 0, after: 0), 0); XCTAssertEqual(Moment.replay(from: 0, after: 5)!, 0.5, accuracy: 1e-9); XCTAssertNotNil(Moment.replay(from: 0, after: 9.99)); XCTAssertNil(Moment.replay(from: 0, after: 10)); XCTAssertNil(Moment.replay(from: 0.5, after: 5))
    }
    func testThinningKeepsSpikesAndGaps() {
        let from = Date(timeIntervalSince1970: 0), all: [Sample] = (0..<5000).map { (i: Int) -> Sample in Sample(Reading(time: Date(timeIntervalSince1970: Double(i * 5)), freePercent: 70, cpu: i == 2345 ? 99 : 10)) }.filter { !(10_000..<15_000).contains($0.t) }
        let t = Moment.thin(all, from: from, to: Date(timeIntervalSince1970: 25_000), n: 240); XCTAssertLessThanOrEqual(t.count, 241); XCTAssertFalse(t.contains { (10_100..<15_000).contains($0.t) })
        XCTAssertEqual(Moment.thin(all.filter { $0.t < 12_000 } + [Sample(Reading(time: Date(timeIntervalSince1970: 15_003), freePercent: 1, cpu: 99))], from: from, to: Date(timeIntervalSince1970: 25_000)).map(\.c).max(), 99)
    }

    // C3
    func testCrashesCloseTogetherShareAMark() {
        let t = Date(timeIntervalSince1970: 1_798_000_000); func d(_ k: Diagnostic.Kind, _ n: String, _ s: Double) -> (Diagnostic, Date) { (Diagnostic(file: "/\(n)\(s)", date: t.addingTimeInterval(s), kind: k, name: n, program: n), t.addingTimeInterval(s)) }
        let m = CrashMark.on([d(.appCrash, "Preview", 100), d(.appCrash, "Notes", 160), d(.macCrash, "macOS", 5000), d(.appCrash, "Mail", 5050), d(.heavyDisk, "Photos", 200), d(.appCrash, "Old", -900)], t...t.addingTimeInterval(9000), apart: 300)
        XCTAssertEqual(m.map(\.count), [2, 2]); XCTAssertTrue(m[0].words.hasPrefix("2 app crashes, ")); XCTAssertTrue(m[1].isMac); XCTAssertTrue(m[1].words.hasPrefix("Your Mac crashed, ")); XCTAssertEqual(m[1].group, "/macOS5000.0")
        XCTAssertTrue(CrashMark.on([d(.appCrash, "Preview", 1)], t...t.addingTimeInterval(9), apart: 1)[0].words.hasPrefix("Preview crashed, "))
    }
    func testAReportSaysWhoWhetherTheMacWasAffectedAndWhatToDo() {
        for n in 1...3 { let m = Words.explain(DiagnosticGroup(all: (0..<n).map { Diagnostic(file: "\($0)", date: Date(), kind: .appCrash, name: "Preview", program: "Preview") }))
            XCTAssertTrue(m.title.hasPrefix("Preview crashed")); XCTAssertTrue(m.body.contains("not your Mac")); XCTAssertTrue(m.body.contains("update")); XCTAssertEqual(m.title.contains("twice"), n == 2) }
    }

    // The action table: a bundle, the time record, a crash mark, a report
    func app(_ paused: Bool = false, why: String? = nil, path: String? = "/Applications/Blender.app") -> AppLoad { AppLoad(name: "Blender", memoryMB: 9000, memory: 14, cpu: 3, gpu: 0, paused: paused, whyNot: why, path: path) }
    func testABundleOffersItsRowOfTheTable() {
        let m = ConsoleMenu.bundle(app(), agent: "Claude Code", past: false); XCTAssertEqual(m.map(\.verb), [.pause, .ask, .finder, .protect, .quit]); XCTAssertTrue(m.allSatisfy { !$0.off })
        XCTAssertTrue(m.last!.danger); XCTAssertTrue(m.last!.title.hasSuffix("…"), "quitting still asks"); XCTAssertEqual(m.filter(\.danger).count, 1)
        XCTAssertEqual(ConsoleMenu.bundle(app(true), agent: nil, past: false).map(\.verb), [.resume, .finder, .protect, .quit])
        let p = ConsoleMenu.bundle(app(why: "It's part of macOS.", path: "/System/Library/CoreServices/Finder.app"), agent: nil, past: false); XCTAssertEqual(p[0].verb, .pause); XCTAssertTrue(p[0].off, "shown, and unavailable"); XCTAssertTrue(p.last!.off)
        let k = ConsoleMenu.bundle(app(why: "You asked."), agent: nil, past: false, shielded: true); XCTAssertTrue(k.contains { $0.verb == .allow && !$0.off })
        let t = ConsoleMenu.bundle(app(why: "Pausing it could lock you out.", path: "/System/Applications/Utilities/Terminal.app"), agent: nil, past: false); XCTAssertTrue(t[0].off); XCTAssertFalse(t.last!.off, "never paused, but a person can always ask it to quit, here as in the menu")
    }
    func testNothingCanBePausedInThePast() {
        for a in [app(), app(true), app(why: "x"), nil] { for s in [false, true] { let m = ConsoleMenu.bundle(a, agent: "Claude Code", past: true, shielded: s)
            XCTAssertTrue(m.filter { [.pause, .resume, .protect, .allow, .quit].contains($0.verb) }.allSatisfy(\.off)); XCTAssertEqual(m[0].why, "In the past") } }
    }
    func testTheRecordAndAReportOfferTheirRows() {
        XCTAssertEqual(ConsoleMenu.record("8:01 AM", agent: "Claude Code").map(\.verb), [.go, .replay, .ask, .copy]); XCTAssertEqual(ConsoleMenu.record("8:01 AM", agent: nil).map(\.verb), [.go, .replay, .copy]); XCTAssertEqual(ConsoleMenu.record("8:01 AM", agent: nil)[0].title, "Go to 8:01 AM")
        XCTAssertEqual(ConsoleMenu.report(agent: "Claude Code").map(\.verb), [.ask, .finder, .copy])
    }

    // C5: removing the app removes all of it. The real script, in a made-up home, with everything that could reach the real one replaced.
    func testRemovingTheAppRemovesAllOfIt() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)"), bin = home.appendingPathComponent("bin"), data = home.appendingPathComponent("Library/Application Support/TheGuard"); defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: bin, withIntermediateDirectories: true); for c in ["pkill", "pgrep", "defaults", "launchctl", "osascript", "tccutil", "killall", "sleep"] { let f = bin.appendingPathComponent(c); try "#!/bin/sh\necho \(c) \"$@\" >> '\(home.path)/calls'\nexit 1\n".write(to: f, atomically: true, encoding: .utf8); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path) }
        Recorder(folder: data).add(Sample(Reading()), urgent: true); Ledger(file: data.appendingPathComponent("agents/bids.jsonl"), limitMB: 1).add(["a": 1]); try fm.createDirectory(at: data.appendingPathComponent("crashes"), withIntermediateDirectories: true); try "x".write(to: data.appendingPathComponent("crashes/a.panic"), atomically: true, encoding: .utf8)
        XCTAssertGreaterThan(Keep.bytes(in: data), 0)
        let s = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/uninstall.sh"), p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [s.path]; p.environment = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin"]; p.standardOutput = Pipe(); p.standardInput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0); XCTAssertFalse(fm.fileExists(atPath: data.path)); XCTAssertTrue(try String(contentsOf: home.appendingPathComponent("calls"), encoding: .utf8).contains("defaults delete io.github.michaeljabbour.theguard"))
        XCTAssertTrue(Diagnostic.kept.hasPrefix(Place.folder.path), "crash reports are kept inside the folder that goes")
        XCTAssertTrue(Place.knowsUse(["THEGUARD_KNOWS_USE": "1", "THEGUARD_FOLDER": "/tmp/x"]))
        XCTAssertFalse(Place.knowsUse(["THEGUARD_KNOWS_USE": "1"]), "never on the person's own records")
        XCTAssertFalse(Place.knowsUse(["THEGUARD_KNOWS_USE": "1", "THEGUARD_FOLDER": "x"]), "only a full path, as for the folder itself")
        XCTAssertFalse(Place.knowsUse(["THEGUARD_KNOWS_USE": "yes", "THEGUARD_FOLDER": "/tmp/x"]))
    }
}
