import CoreGraphics
import XCTest
@testable import TheGuardCore

final class ComingTests: XCTestCase {
    // MARK: first run
    func testANewPersonSeesEverythingOn() {
        let f = FirstRun(saved: [:], upgrading: false, login: false)
        XCTAssertTrue(f.login && f.autoPause && f.matches && f.share); XCTAssertEqual(f.pausing, "ask", "an agent asks before it pauses an app")
        XCTAssertTrue(f.agents.contains("Ask me before they pause"))
        XCTAssertEqual(FirstRun(saved: ["agentsPause": "tell"], upgrading: true, login: true).pausing, "tell", "what was chosen stays")
        XCTAssertEqual(f.writes(dark: true).keys.sorted(), ["welcomed"])
    }
    func testSomeoneUpgradingSeesAndKeepsTheirChoices() {
        let f = FirstRun(saved: ["autoPause": false, "finish": "navy", "agentsAct": false, "agentsShare": true], upgrading: true, login: false)
        XCTAssertFalse(f.login || f.autoPause || f.matches); XCTAssertEqual(f.pausing, "ask"); XCTAssertTrue(f.agents.contains("Ask me"))
        XCTAssertEqual(f.writes(dark: true).keys.sorted(), ["welcomed"], "nothing they chose may change")
        XCTAssertEqual(FirstRun(saved: ["agentsPause": "never", "agentsAct": true], upgrading: true, login: true).pausing, "never")
        XCTAssertTrue(FirstRun(saved: [:], upgrading: true, login: true).login)
    }
    func testStartWritesOnlyWhatWasChanged() {
        var f = FirstRun(saved: ["agentsPause": "tell"], upgrading: false, login: false); f.autoPause = false; f.share = false; f.matches = false
        let w = f.writes(dark: false); XCTAssertEqual(w["autoPause"] as? Bool, false); XCTAssertEqual(w["agentsShare"] as? Bool, false); XCTAssertEqual(w["finish"] as? String, "stone")
        XCTAssertEqual(w["agentsPause"] as? String, "ask", "saying no to that line is saying no to pausing unasked")
        f = FirstRun(saved: ["agentsPause": "never"], upgrading: true, login: false); f.share = false; XCTAssertNil(f.writes(dark: true)["agentsPause"])
    }
    func testItShowsOnceAndNeverAtLogin() {
        XCTAssertEqual(FirstRun.when(welcomed: false, seen: false, atLogin: false), .now); XCTAssertEqual(FirstRun.when(welcomed: false, seen: false, atLogin: true), .whenAsked)
        for l in [true, false] { XCTAssertEqual(FirstRun.when(welcomed: true, seen: false, atLogin: l), .never); XCTAssertEqual(FirstRun.when(welcomed: false, seen: true, atLogin: l), .never) }
    }
    // MARK: leaving
    func testOnlyAPersonIsAskedAndOnlyWhileSomethingIsHeld() {
        for held in 0...3 { for menu in [true, false] { for still in [true, false] {
            XCTAssertEqual(Leave.how(held: held, person: false, answered: false, menuOpen: menu, still: still), .go)
            XCTAssertEqual(Leave.how(held: held, person: true, answered: true, menuOpen: menu, still: still), .go)
            XCTAssertEqual(Leave.how(held: held, person: true, answered: false, menuOpen: menu, still: still) == .ask, held > 0)
        } } }
        XCTAssertEqual(Leave.how(held: 0, person: true, answered: false, menuOpen: true, still: false), .farewell); XCTAssertEqual(Leave.how(held: 0, person: true, answered: false, menuOpen: true, still: true), .go)
    }
    func testWords() {
        XCTAssertTrue(Words.leaving(["Music", "Preview"]).body.hasPrefix("Music and Preview will start running again."))
        XCTAssertEqual(Words.back(["Music"]).title, "Music is running again"); XCTAssertEqual(Words.back(["Music", "Notes"]).title, "Music and Notes are running again")
    }
    func testAKilledRunIsRemembered() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        func sleeper() throws -> Process { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["60"]; try p.run(); return p }
        let a = try sleeper(), b = try sleeper(); defer { a.terminate() }; let g = Pauser(file: file)
        for (n, p) in [("Music", a), ("Notes", b)] { XCTAssertNotNil(g.pause(Candidate(name: n, bundlePath: nil, pids: [p.processIdentifier], mainPid: p.processIdentifier, memory: 1, startedBy: nil))) }
        kill(b.processIdentifier, SIGKILL); b.waitUntilExit()
        let next = Pauser(file: file); XCTAssertEqual(next.freed.map(\.name), ["Music"], "an app that has gone isn't running again"); XCTAssertTrue(next.paused.isEmpty)
        XCTAssertTrue(Pauser(file: file).freed.isEmpty, "said once")
    }
    func testANewVersionIsToldOnceAndNotRightAway() {
        XCTAssertTrue(NewVersion.tell("0.5", told: nil, upFor: 900, quiet: true)); XCTAssertTrue(NewVersion.tell("0.6", told: "0.5", upFor: 900, quiet: true))
        XCTAssertFalse(NewVersion.tell("0.5", told: "0.5", upFor: 900, quiet: true)); XCTAssertFalse(NewVersion.tell("0.5", told: nil, upFor: 30, quiet: true)); XCTAssertFalse(NewVersion.tell("0.5", told: nil, upFor: 900, quiet: false))
    }
    func testAnUpdateSaysWhichVersionThisIsOnce() {
        XCTAssertTrue(NewVersion.updated(ran: "0.6.2", mine: "0.6.3", known: true)); XCTAssertTrue(NewVersion.updated(ran: nil, mine: "0.6.3", known: true))
        XCTAssertFalse(NewVersion.updated(ran: "0.6.3", mine: "0.6.3", known: true)); XCTAssertFalse(NewVersion.updated(ran: nil, mine: "0.6.3", known: false)); XCTAssertFalse(NewVersion.updated(ran: "0.7.0", mine: "0.6.3", known: true))
    }
    // MARK: the mark
    func testEveryStateHasItsOwnShape() {
        let w = 44, h = 31
        func pixels(_ m: Mark, _ p: Double = 1) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: w * h * 4)
            b.withUnsafeMutableBytes { let c = CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.scaleBy(x: 2.2, y: 2.2); m.draw(in: c, drawn: p, ink: CGColor(gray: 0, alpha: 1), felt: CGColor(gray: 0, alpha: 1)) }
            return stride(from: 3, to: b.count, by: 4).map { b[$0] }
        }
        let all = Mark.allCases.map { pixels($0) }
        for i in all.indices { for j in all.indices where j > i { XCTAssertGreaterThan(zip(all[i], all[j]).filter { abs(Int($0) - Int($1)) > 128 }.count, 24, "\(Mark.allCases[i]) looks like \(Mark.allCases[j])") } }
        XCTAssertLessThan(pixels(.well, 0.1).filter { $0 > 0 }.count, pixels(.well, 0.35).filter { $0 > 0 }.count)
    }
    func testTheWorstStateWins() {
        XCTAssertEqual(Mark.of(.critical, paused: true, watched: true), .paused); XCTAssertEqual(Mark.of(.critical, paused: false, watched: true), .help)
        XCTAssertEqual(Mark.of(.warning, paused: false, watched: true), .strain); XCTAssertEqual(Mark.of(.calm, paused: false, watched: true), .watching); XCTAssertEqual(Mark.of(.calm, paused: false, watched: false), .well)
    }
}
