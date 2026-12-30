import AppKit
import SwiftUI
import XCTest
@testable import TheGuard
@testable import TheGuardCore

/// Drives the real menu, right-click lists and lines, with made-up apps. Nothing is shown, and no real app or setting is touched.
@MainActor class MadeUp: XCTestCase {
    private var was: [String: Any] = [:]
    override func setUp() async throws { was = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); Prefs.d.setVolatileDomain(["grouped": false, "openGroups": "", "protected": [String](), "movement": true, "agent": "Claude Code", "lineSound": false], forName: UserDefaults.argumentDomain)
        Offers.agents = [Agent(name: "Claude Code", command: "claude", path: "/usr/bin/true", before: [])] }
    override func tearDown() async throws { Prefs.d.setVolatileDomain(was, forName: UserDefaults.argumentDomain); for k in ["grouped", "openGroups", "protected", "tellAlways"] { Prefs.d.removeObject(forKey: k) }; RightClick.V.instead = nil }
    func menu(_ s: StudioMenu.Scene) -> (Watch, MenuState) { let w = StudioMenu.watch(s); return (w, MenuState(w)) }
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
}

@MainActor final class ActionTableTests: MadeUp {
    /// The names on the drawing, once, so a change to the contract is a choice and not an accident.
    func testTheTableSaysWhatTheDrawingSays() {
        XCTAssertEqual(ActionTable.rows.map(\.part), ActionRow.Part.allCases)
        XCTAssertEqual(ActionTable.rows.map(\.rightClick), ["Open, Console, Earlier today, Send feedback, Snooze, Settings, Quit", "Pause, Ask, Show in Finder, Never pause, Quit", "Pause, Ask, Show in Finder, Never pause, Quit", "Open every kind, Close every kind, Show as one list", "Rank, Show its history, Open Activity Monitor",
            "Show today\u{2019}s uses, Change access, Tell me every time", "Pause, Ask, Show in Finder, Never pause, Quit", "Put it first, Ask it to use less, Hold it, Never let it bid", "Go to this moment, Replay from here, Ask, Copy", "Go to this moment, Replay from here, Ask, Copy", "Ask, Show in Finder, Copy the report", "Snooze for an hour, Open the console, Send feedback about it"])
        for r in ActionTable.rows { XCTAssertFalse(r.point.isEmpty || r.click.isEmpty || r.keys.isEmpty, r.name); if let i = r.more.firstIndex(where: \.quits) { XCTAssertEqual(i, r.more.count - 1, "\(r.name): Quit is last") } }
    }
    /// Every row that lives in the menu, on the mark or on an alert: what the real right-click offers, in order, and what pointing, clicking and the keyboard really do.
    func testEveryRowDoesWhatTheTableSays() {
        for row in ActionTable.rows {
            let (w, m) = menu(.strain); w.trend = [1, 2, 3]
            func same(_ l: [PartAction], _ line: UInt = #line) {
                XCTAssertEqual(l.map(\.deed), row.more, row.name, line: line)
                // The menu made from it is the same list, with Quit last and in a colour of its own.
                let made = ActionMenu.make(l, dark: true).items.filter { !$0.isSeparatorItem }; XCTAssertEqual(made.compactMap { $0.representedObject as? String }, row.more.map(\.rawValue), line: line)
                for (i, x) in made.enumerated() where Deed(rawValue: x.representedObject as! String)!.quits { XCTAssertEqual(i, made.count - 1); XCTAssertNotNil(x.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil)) }
            }
            /// The console's lists: the same things in the same order, in the table's words.
            func acts(_ l: [ConsoleAct], _ p: ActionRow.Part, _ line: UInt = #line) {
                XCTAssertEqual(l.map { $0.deed(in: p) }, row.more, row.name, line: line); XCTAssertEqual(l.map(\.danger), row.more.map(\.quits), "only Quit has its own colour", line: line)
                for a in l where ![.resume, .allow, .go].contains(a.verb) { XCTAssertTrue(a.title.hasPrefix(a.deed(in: p).title), a.title, line: line) }
            }
            /// Pointing changes nothing, and the right-click says what it is before what it offers.
            func points(_ s: MenuState.Spot, _ words: String...) { let before = (w.open, m.by, m.shown, m.opened, w.paused, w.apps); let n = m.facts(s); XCTAssertNotNil(n, row.name); for x in words { XCTAssertTrue(([n!.title] + n!.lines.map(\.text)).contains { $0.contains(x) }, "\(x) in \(n!)") }
                let top = ActionMenu.make(m.offer(s), dark: true, facts: n).items; XCTAssertNotNil(top[0].view); XCTAssertTrue(top[0].title.hasPrefix(n!.title)); XCTAssertTrue(top[1].isSeparatorItem); XCTAssertLessThan(top[0].view!.frame.height, 160)
                m.point(at: s); wait(0.4); XCTAssertEqual(m.hover, s); XCTAssertTrue(before.0 == w.open && before.1 == m.by && before.2 == m.shown && before.3 == m.opened && before.4 == w.paused && before.5 == w.apps, "\(row.name): pointing changed something") }
            switch row.part {
            case .mark:
                var opened = 0; same(Offers.mark(w, open: { opened += 1 }, settings: {})); Offers.mark(w, open: { opened += 1 }, settings: {})[0].run(); XCTAssertEqual(opened, 1)
                Offers.mark(w, open: {}, settings: {})[2].run(); XCTAssertTrue(w.earlier); Offers.mark(w, open: {}, settings: {})[3].run(); XCTAssertTrue(w.feedback.showing)
                XCTAssertTrue(Words.mark(.calm, paused: [], []).hasPrefix("Your Mac is fine."))
            case .line:
                points(.app("Music"), "Music", "9.6 GB of memory, 60%", "Working: 14% CPU", "istening to your microphone"); same(m.offer(.app("Music")))
                m.click(.app("Music")); XCTAssertEqual(w.open, "Music"); m.click(.app("Music")); XCTAssertNil(w.open)
                XCTAssertTrue(m.press(.down)); XCTAssertEqual(m.cursor, .app("Music")); _ = m.press(.down); XCTAssertEqual(m.cursor, .app("Preview")); _ = m.press(.up); _ = m.press(.enter); XCTAssertEqual(w.open, "Music"); _ = m.press(.escape); XCTAssertNil(w.open)
            case .pauseButton:
                points(.pause("Music"), "may drop calls and downloads"); same(m.offer(.pause("Music")))
                m.click(.pause("Music")); XCTAssertEqual(w.paused.map(\.name), ["Music"]); m.click(.pause("Music")); XCTAssertTrue(w.paused.isEmpty)
                m.cursor = .app("Music"); XCTAssertTrue(m.press(.space)); XCTAssertEqual(w.paused.count, 1)
            case .cord:
                m.grouped = true; let g = MenuState.Spot.group(.creative); points(g, "1 app, 9.6 GB", "Music"); same(m.offer(g))
                m.click(g); XCTAssertTrue(m.rows().contains { $0.id == "Music" }); m.cursor = g; _ = m.press(.enter); XCTAssertFalse(m.rows().contains { $0.id == "Music" })
                let o = m.offer(g); o[0].run(); XCTAssertEqual(m.rows().filter { if case .app = $0.kind { return true }; return false }.count, w.apps.count); o[1].run(); XCTAssertTrue(m.opened.isEmpty); o[2].run(); XCTAssertFalse(m.grouped)
            case .reading:
                for (k, x, words) in [(Press.one, Measure.memory, "GB in use"), (.two, .cpu, "64% of the processor"), (.three, .gpu, "38% of the graphics")] {
                    points(.reading(x), words); same(m.offer(.reading(x))); m.click(.reading(x)); XCTAssertEqual(m.by, x); m.picked = nil; XCTAssertTrue(m.press(k)); XCTAssertEqual(m.picked, x) }
            case .sense:
                for s in MenuState.senses { points(.sense(s)); same(m.offer(.sense(s))); m.click(.sense(s)); XCTAssertEqual(m.shown, s) }
                m.sense = nil; m.cursor = m.rows().last!.spot; _ = m.press(.tab); _ = m.press(.enter); XCTAssertEqual(m.sense, .microphone)
                m.offer(.sense(.screen))[0].run(); XCTAssertTrue(m.day && m.shown == .screen)
                m.offer(.sense(.screen))[2].run(); XCTAssertTrue(w.always(.screen)); XCTAssertTrue(m.offer(.sense(.screen))[2].ticked); m.offer(.sense(.screen))[2].run(); XCTAssertFalse(w.always(.screen))
            case .alert:
                var console = 0; w.openConsole = { console += 1 }; let l = Offers.alert(w); same(l); l[0].run(); XCTAssertNotNil(w.snoozedUntil); l[1].run(); XCTAssertEqual(console, 1)
                var asked = 0; w.openFeedback = { asked += 1 }; Offers.alert(w, StudioMenu.alert("critical"))[2].run(); XCTAssertEqual(asked, 1); XCTAssertTrue(w.feedback.showing); XCTAssertTrue(w.feedback.text.hasPrefix("The notice that an app was paused")); XCTAssertFalse(w.feedback.text.contains("Music"))
            // In the console and the agents view, the list that is really shown there, for every state it can be in.
            case .bundle:
                for held in [false, true] { for kept in [false, true] { var a = w.apps[0]; a.paused = held; let l = ConsoleMenu.bundle(a, agent: "Claude Code", past: false, shielded: kept); acts(l, .bundle)
                    // The same words as in the menu, for the same app in the same state.
                    Prefs.d.setVolatileDomain(["protected": kept ? [a.name] : [], "agent": "Claude Code"], forName: UserDefaults.argumentDomain); XCTAssertEqual(l.map(\.title), Offers.app(a, w).map(\.title)) } }
                acts(ConsoleMenu.bundle(w.apps[0], agent: "Claude Code", past: true), .bundle)
            case .record, .crash: acts(ConsoleMenu.record("8:01 AM", agent: "Claude Code"), row.part)
            case .report: acts(ConsoleMenu.report(agent: "Claude Code"), .report)
            case .turn:
                for s in [AgentTurn.State.running, .waiting, .held] { for (first, bids) in [(false, true), (true, true), (false, false)] { var t = AgentTurn(id: 1, agent: "Codex", why: "", mb: 100, state: s); t.first = first; t.mayBid = bids; let l = AgentWords.choices(t)
                    XCTAssertEqual(l.map { c in c.act.map { Deed(rawValue: $0.rawValue)! } ?? .hold }, row.more, "\(s)"); if s == .running, !first, bids { XCTAssertEqual(l.map(\.title), row.more.map(\.title)) } } }
            }
        }
    }
    func testQuitAlwaysAsksAndNeverDoesAnythingFirst() {
        let (w, m) = menu(.strain); m.offer(.app("Music")).last!.run()
        guard case .quit(let p)? = w.alerts.last?.kind else { return XCTFail("no question") }
        XCTAssertEqual(p.name, "Music"); XCTAssertEqual(w.alerts.count, 1); XCTAssertTrue(w.quitting.isEmpty)
        m.offer(.app("Music")).last!.run(); XCTAssertEqual(w.alerts.count, 1, "asked once")
        let (h, n) = menu(.paused); n.offer(.app("Music")).last!.run(); guard case .paused? = h.alerts.last?.kind, h.alerts.last!.confirming else { return XCTFail("a paused app asks too") }
    }
    /// Really asks an app to quit, but only one made here for it. It opens an app, so it runs only when asked: THEGUARD_REAL_QUIT=1 swift test --filter testQuitsPolitely
    func testQuitsPolitelyForReal() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["THEGUARD_REAL_QUIT"] == "1")
        for stubborn in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StandIn-\(UUID().uuidString)"), app = dir.appendingPathComponent("StandIn.app"), bin = app.appendingPathComponent("Contents/MacOS"); defer { try? FileManager.default.removeItem(at: dir) }
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true); let src = dir.appendingPathComponent("main.swift"), said = dir.appendingPathComponent("asked")
            try "import AppKit\nfinal class D: NSObject, NSApplicationDelegate { func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { try? \"asked\".write(toFile: \"\(said.path)\", atomically: true, encoding: .utf8); return \(stubborn ? ".terminateCancel" : ".terminateNow") } }\nlet d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy(.accessory); NSApp.run()".write(to: src, atomically: true, encoding: .utf8)
            try "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>app.theguard.standin.\(stubborn)</string><key>CFBundleExecutable</key><string>StandIn</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>".write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
            let c = Process(); c.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc"); c.arguments = [src.path, "-o", bin.appendingPathComponent("StandIn").path]; try c.run(); c.waitUntilExit(); XCTAssertEqual(c.terminationStatus, 0)
            let o = NSWorkspace.OpenConfiguration(); o.activates = false; o.addsToRecentItems = false; let r = try await NSWorkspace.shared.openApplication(at: app, configuration: o), pid = r.processIdentifier; defer { if !r.isTerminated { kill(pid, SIGKILL) } }
            try await Task.sleep(for: .seconds(1)); Watch.standIn = "StandIn"; defer { Watch.standIn = nil }
            let w = StudioMenu.watch(.calm); w.askToQuit(AppLoad(name: "StandIn", memoryMB: 20, memory: 0, cpu: 0, gpu: 0, path: r.bundleURL!.path))
            guard let card = w.alerts.last, case .quit(let p) = card.kind else { return XCTFail("no question") }; XCTAssertEqual(p.mainPid, pid)
            try await Task.sleep(for: .seconds(1)); XCTAssertFalse(r.isTerminated); XCTAssertFalse(FileManager.default.fileExists(atPath: said.path), "nothing is sent before someone says yes")
            w.quitPolitely(card.id, p); XCTAssertTrue(w.quitting.contains(p.id)); try await Task.sleep(for: .seconds(stubborn ? 11 : 4))
            XCTAssertTrue(FileManager.default.fileExists(atPath: said.path), "the app was asked, so it could save"); XCTAssertEqual(r.isTerminated, !stubborn, "never forced"); XCTAssertEqual(w.alerts.contains { $0.id == card.id }, stubborn); XCTAssertEqual(w.stubborn.contains(p.id), stubborn)
        }
    }
    func testProtectedAppsCantBePausedAndPartsOfMacOSCantBeQuit() {
        let (w, m) = menu(.calm); let t = m.offer(.app("Terminal"))[0]; XCTAssertEqual(t.title, "Pause"); XCTAssertFalse(t.on); XCTAssertFalse(t.tip.isEmpty)
        m.click(.pause("Terminal")); m.cursor = .app("Terminal"); _ = m.press(.space); XCTAssertTrue(w.paused.isEmpty)
        for n in ["Finder", "WindowServer", "Spotlight"] { m.more = true; XCTAssertFalse(m.offer(.app(n)).last!.on, n) }; XCTAssertTrue(m.offer(.app("Terminal")).last!.on)
    }
    /// The keyboard reaches everything the pointer can, and can open the right-click list of whatever it is on.
    func testTabGoesEverywhereAndComesRound() {
        let (_, m) = menu(.asks); m.day = true; let all = m.spots(); var seen: [MenuState.Spot] = []
        for _ in all { _ = m.press(.tab); seen.append(m.cursor!) }; XCTAssertEqual(seen, all); XCTAssertEqual(Set(all).count, all.count); _ = m.press(.tab); XCTAssertEqual(m.cursor, all[0]); _ = m.press(.tab, back: true); XCTAssertEqual(m.cursor, all.last)
        for s in all { XCTAssertFalse(m.says(s).isEmpty, "\(s)") }; XCTAssertTrue(all.contains(.deny) && all.contains(.allow) && all.contains(.access))
        let v = RightClick.V(); v.offer = { m.offer(.app("Music")) }; m.anchor(.app("Music"), v); var shown: [String] = []; RightClick.V.instead = { shown = $0.items.compactMap { $0.representedObject as? String } }
        m.cursor = .app("Music"); XCTAssertTrue(m.press(.more)); XCTAssertEqual(shown, ActionTable[.line].more.map(\.rawValue))
    }
    func testHeatClickOpensDetails() {
        let (_, m) = menu(.calm)
        let view = RightClick.V()
        view.offer = { m.offer(.heat) }
        view.facts = { m.facts(.heat) }
        m.anchor(.heat, view)
        var titles = [String]()
        RightClick.V.instead = { titles.append($0.items.first?.title ?? "") }
        m.click(.heat)
        m.cursor = .heat
        XCTAssertTrue(m.press(.enter))
        XCTAssertEqual(titles.count, 2)
        XCTAssertTrue(titles.allSatisfy { $0.contains("thermal state") })
    }
    func testReportFitsBesideMenusOnEitherDisplayEdge() {
        let screen = NSRect(x: -1440, y: 40, width: 1440, height: 820)
        for x in [screen.minX, screen.maxX - 330] {
            for y in [screen.minY, screen.maxY - 460] {
                let anchor = NSRect(x: x, y: y, width: 330, height: 460)
                let frame = AppDelegate.reportRect(beside: anchor, on: screen)
                XCTAssertTrue(screen.contains(frame))
                XCTAssertFalse(frame.intersects(anchor))
            }
        }
    }
    func testPressureAndReportStayInMenu() {
        let (w, m) = menu(.calm)
        var console = false, shown = false, closed = false
        w.openFeedback = { console = true }
        w.feedback.presentAtMenu = { shown = true }
        w.feedback.dismissMenu = { closed = true }
        XCTAssertFalse(m.spots().contains(.size), "a screen too narrow for Large offers no button for it"); m.click(.size); XCTAssertFalse(m.wide)
        m.click(.extra); XCTAssertTrue(m.spots().contains(.feedback) && m.spots().contains(.quit)); _ = m.press(.escape); XCTAssertFalse(m.extra); m.click(.extra)
        m.click(.feedback); XCTAssertTrue(shown); XCTAssertFalse(console)
        w.feedback.close(); XCTAssertTrue(closed)
    }
    func testEscapeLowersFirstThenCloses() { let (w, m) = menu(.strain); var closed = 0; m.close = { closed += 1 }; m.key = true; w.open = "Music"; _ = m.press(.escape); XCTAssertFalse(m.key); XCTAssertNil(w.open); XCTAssertEqual(closed, 0); _ = m.press(.escape); XCTAssertEqual(closed, 1) }
}

@MainActor final class MenuTests: MadeUp {
    func testRowsAre36TallAndSaySoInWords() {
        let (w, m) = menu(.calm); m.wide = true; let r = m.rows().filter { if case .app = $0.kind { return true }; return false }; XCTAssertEqual(r.count, 9); XCTAssertTrue(r.allSatisfy { $0.height == 36 && $0.line > $0.top && $0.line < $0.top + 36 })
        for a in w.apps { XCTAssertTrue(m.says(.app(a.name)).contains(a.name) && m.says(.app(a.name)).contains(Words.size(UInt64(a.memory_mb) << 20))) }
        let widths = r.map(\.width); XCTAssertEqual(widths, widths.sorted(by: >)); m.key = true; XCTAssertEqual(m.rows().count, 10)
    }
    /// What belongs to an open group is easy to see: set in, on a tray that holds the group and nothing else.
    func testAnOpenGroupIsATray() {
        let (_, m) = menu(.calm); m.grouped = true; m.opened = []; XCTAssertTrue(MenuState.trays(m.rows()).isEmpty)
        for open in [Set(["ai"]), Set(AppGroup.allCases.map(\.rawValue))] {
            m.opened = open; let r = m.rows(), t = MenuState.trays(r); XCTAssertEqual(t.count, r.filter { if case .group(_, _, true) = $0.kind { return true }; return false }.count); XCTAssertFalse(t.isEmpty)
            for (a, b) in zip(t, t.dropFirst()) { XCTAssertGreaterThan(b.top, a.top + a.height) }
            var y = 4.0; for x in r { XCTAssertEqual(x.top, y + x.lead, accuracy: 0.01); y = x.top + x.height + x.gap }      // as they are drawn
            for x in r {
                let held = t.filter { x.top >= $0.top && x.top + x.height <= $0.top + $0.height }, app: Bool = { if case .app = x.kind { return true }; return false }()
                XCTAssertEqual(x.inset, app ? MenuState.step : 0); if app { XCTAssertEqual(held.count, 1, x.id) } else if !open.contains(String(x.id.dropFirst(2))) { XCTAssertTrue(t.allSatisfy { x.line + 3 < $0.top || x.top > $0.top + $0.height }, x.id) }
            }
        }
        m.grouped = false; XCTAssertTrue(m.rows().allSatisfy { $0.inset == 0 && $0.gap == 0 })
    }
    /// The small speaker in the menu is the same switch as the one in Settings.
    func testStringsCanBeTurnedOnFromTheMenu() {
        let (_, m) = menu(.calm), was = Prefs.d.object(forKey: "lineSound"), args = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); defer { LineSound.rest(); if let was { Prefs.d.set(was, forKey: "lineSound") } else { Prefs.d.removeObject(forKey: "lineSound") }; Prefs.d.setVolatileDomain(args, forName: UserDefaults.argumentDomain) }
        var quiet = args; quiet["volume"] = 0.0; quiet["lineSound"] = nil; Prefs.d.setVolatileDomain(quiet, forName: UserDefaults.argumentDomain); Prefs.d.set(false, forKey: "lineSound")
        m.extra = true; XCTAssertTrue(m.spots().contains(.sound)); m.click(.sound); XCTAssertTrue(LineSound.on); XCTAssertTrue(m.says(.sound).hasSuffix("on")); m.click(.sound); XCTAssertFalse(LineSound.on)
    }
    func testPointingWaitsAThirdOfASecond() { let (_, m) = menu(.calm); m.point(at: .app("Mail")); wait(0.2); XCTAssertNil(m.hover); wait(0.25); XCTAssertEqual(m.hover, .app("Mail")); m.point(at: nil); wait(0.2); XCTAssertNil(m.hover) }
    func testCrossingALinePlucksItAndPassingBesideItDoesNot() {
        let (_, m) = menu(.calm); let r = m.rows(), y = r[2].line; _ = m.lines.slot(r[2].id)
        m.move(CGPoint(x: 100, y: y - 6), r); XCTAssertTrue(m.lines.resting); m.move(CGPoint(x: 100, y: y - 2), r); XCTAssertTrue(m.lines.resting); m.move(CGPoint(x: 100, y: y + 3), r); XCTAssertFalse(m.lines.resting)
    }
    /// It follows the pointer first, and only rings when it slips off, wherever the pointer went.
    func testALineCatchesThenSlips() {
        let m = LineModel(), w = [LineModel.Wire("a", CGPoint(x: 0, y: 50), CGPoint(x: 200, y: 50), 2)]; func at(_ y: Double) -> CGPoint { CGPoint(x: 100, y: y) }
        XCTAssertTrue(m.drag(from: at(40), to: at(48), w).isEmpty); XCTAssertFalse(m.holding); XCTAssertTrue(m.drag(from: at(48), to: at(53), w).isEmpty); XCTAssertTrue(m.holding)
        let s = m.drag(from: at(53), to: at(58), w); XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].at, 0.5, accuracy: 0.01); XCTAssertFalse(m.holding)
        XCTAssertEqual(m.drag(from: at(58), to: at(10), w).count, 1, "a quick sweep plucks at once"); let hard = m.drag(from: at(10), to: at(90), w)[0].force, soft = s[0].force; XCTAssertGreaterThan(hard, soft)
        _ = m.drag(from: at(90), to: at(47), w); XCTAssertTrue(m.holding); _ = m.drag(from: at(47), to: nil, []); XCTAssertFalse(m.holding, "leaving lets go")
        for step in [0.1, 0.5, 5, 10] as [Double] { for way in [1.0, -1] { let start = 50 - 20 * way; var n = 0, y = start; while abs(y - start) < 40 { n += m.drag(from: at(y), to: at(y + step * way), w).count; y += step * way }; XCTAssertEqual(n, 1, "once for each crossing, even stopping right on it: \(step) \(way)") } }
        let up = [LineModel.Wire("b", CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 200), 2)]; XCTAssertEqual(m.drag(from: CGPoint(x: 40, y: 100), to: CGPoint(x: 70, y: 100), up).count, 1); XCTAssertTrue(m.drag(from: CGPoint(x: 40, y: 300), to: CGPoint(x: 70, y: 300), up).isEmpty, "past its end")
    }
    /// A name is never left without saying what it did, because it may stand next to another picture.
    func testTheListeningRowSaysWhatHappenedAndOpens() {
        let (w, m) = menu(.calm), a = Access(app: "Dictation", uses: .microphone, ai: true, since: 0); w.access = [Access(app: "Dictation", uses: .keyboard, ai: true, since: 0)]; w.today = DayLog(); w.today.began(a, Date()); w.today.ended(a, Date()); w.today.began(Access(app: "Zoom", uses: .microphone, ai: false, since: 0), Date().addingTimeInterval(-60))
        XCTAssertEqual(m.shown, .microphone); XCTAssertEqual(m.sentence(.microphone), "Dictation listened"); XCTAssertEqual(m.sentence(.keyboard), "Dictation can see typing"); XCTAssertEqual(m.day(.microphone).map(\.app), ["Dictation", "Zoom"])
        w.access.append(Access(app: "Zoom", uses: .microphone, ai: false, since: 0)); XCTAssertEqual(m.sentence(.microphone), "Zoom is listening"); XCTAssertEqual(m.day(.microphone).map(\.app), ["Zoom", "Dictation"], "whoever is listening now comes first")
        XCTAssertFalse(m.day); m.click(.who); XCTAssertTrue(m.day); m.click(.sense(.screen)); XCTAssertTrue(m.day && m.shown == .screen, "it stays open and shows the other"); m.click(.who); XCTAssertFalse(m.day)
        m.click(.who); _ = m.press(.escape); XCTAssertFalse(m.day)
    }
    func testKindsAddUpAndTheChoiceIsRemembered() {
        let (w, m) = menu(.calm); m.grouped = true; var sum = 0; for r in m.rows() { if case .group(_, let l, _) = r.kind { sum += l.reduce(0) { $0 + $1.memory_mb } } }; XCTAssertEqual(sum, w.apps.reduce(0) { $0 + $1.memory_mb })
        guard case .group(.system, _, _)? = m.rows().last?.kind else { return XCTFail("macOS goes last") }
        Prefs.d.setVolatileDomain([:], forName: UserDefaults.argumentDomain); m.opened = ["ai"]; m.grouped = false; XCTAssertFalse(MenuState(w).grouped); m.grouped = true; let again = MenuState(w); XCTAssertTrue(again.grouped); XCTAssertEqual(again.opened, ["ai"])
        m.click(.group(.developer)); let from = m.rows().first { $0.id == "Xcode" }!; XCTAssertEqual(from.start, m.rows().first { $0.id == "g:developer" }!.line, "it parts from the cord")
    }
    func testSaysWhoPausedIt() {
        let (w, m) = menu(.agent); XCTAssertEqual(m.figure(w.apps[0]), "Paused by Claude"); XCTAssertTrue(m.story(w.apps[0]).contains("Paused by Claude."))
        let (v, n) = menu(.paused); XCTAssertEqual(n.figure(v.apps[0]), "Paused, 9.6 GB"); n.click(.pause("Music")); XCTAssertFalse(v.apps[0].paused); XCTAssertEqual(n.figure(v.apps[0]), "9.6 GB")
    }
    func testBeadsFollowWhoIsWatching() { let (w, m) = menu(.strain); XCTAssertEqual(w.apps.filter { !m.beads($0).isEmpty }.map(\.name), ["Music"]); w.access = []; XCTAssertTrue(w.apps.allSatisfy { m.beads($0).isEmpty }) }
    /// The tile behind a chosen reading must not make its words hard to read.
    func testReadableOnTheTile() {
        for f in Finish.allCases { let c = f.colors
            func over(_ s: Int) -> UInt32 { let a = Double((c.ink >> UInt32(s)) & 255), b = Double((c.ground >> UInt32(s)) & 255); return UInt32((b + (a - b) * c.wash).rounded()) << UInt32(s) }
            let tile = over(16) | over(8) | over(0); for (n, x, g) in [("ink", c.ink, Rag.green), ("heavy", c.heavy, .amber), ("very heavy", c.veryHeavy, .red)] { XCTAssertGreaterThanOrEqual(Finish.contrast(x, MenuBody.sunk(f, g) ? c.deep : tile), 4.5, "\(f) \(n)") }
            for (n, x) in [("ink", c.ink), ("quiet", c.quiet)] { XCTAssertGreaterThanOrEqual(Finish.contrast(x, c.card), 4.5, "\(f) \(n) on a note") } }
    }
    func testEveryStateHasItsOwnShape() { XCTAssertEqual(Set([Rag.green, .amber, .red].map(\.symbol)).count, 3); XCTAssertEqual(Set([Rag.green, .amber, .red].map(\.word)).count, 3) }
}

@MainActor final class LineModelTests: XCTestCase {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    func line(_ id: String = "a", swing: Double = 4.6, y: Double = 50) -> LineSpec { LineSpec(id: id, from: CGPoint(x: 0, y: y), to: CGPoint(x: 284, y: y), width: 2, color: .white, swing: swing) }
    func reach(_ m: LineModel, _ l: LineSpec, _ t: Date, still: Bool = false) -> Double { m.points(l, at: t, still: still).map { abs($0.y - l.from.y) }.max()! }
    func play(_ m: LineModel, _ l: LineSpec, from: Double, for s: Double) -> Date { var t = t0.addingTimeInterval(from); for i in 0...Int(s * 30) { t = t0.addingTimeInterval(from + Double(i) / 30); m.step(to: t, [l], still: false) }; return t }

    func testFeltStopsALineInUnderHalfASecondAndLiftingItSetsItOff() {
        let m = LineModel(); var l = line(); _ = play(m, l, from: 0, for: 1); l.felt = true; var t = play(m, l, from: 1, for: 0.47)
        XCTAssertGreaterThan(m.felt("a"), 0.95); XCTAssertLessThan((0..<30).map { reach(m, l, t.addingTimeInterval(Double($0) / 30)) }.max()!, 0.15, "still")
        l.felt = false; l.swing = 0.12; t = play(m, l, from: 1.5, for: 0.2); XCTAssertGreaterThan(reach(m, l, t), 1, "it springs back"); XCTAssertFalse(m.resting)
    }
    func testAnIdleLineIsStillAndABusyOneIsLiveliest() { let m = LineModel(); let s = [0, 9, 60].map { p -> Double in let l = line("l\(p)", swing: Lines.swing(load: Double(p))); m.step(to: t0, [l], still: false); return (0..<90).map { reach(m, l, t0.addingTimeInterval(Double($0) / 30)) }.max()! }; XCTAssertLessThan(s[0], 0.15); XCTAssertLessThan(s[0], s[1]); XCTAssertLessThan(s[1], s[2]) }
    func testItsOwnLineRisesIntoTheChartAndComesDownAgain() {
        let m = LineModel(); var l = line(swing: 0); l.height = 44; _ = play(m, l, from: 0, for: 0.2); l.trend = (0..<40).map { Double($0) / 39 }; var t = play(m, l, from: 0.2, for: 1); XCTAssertEqual(m.points(l, at: t, still: false).last!.y, 6, accuracy: 1)
        l.trend = nil; t = play(m, l, from: 1.2, for: 0.1); let mid = m.points(l, at: t, still: false).last!.y; XCTAssertTrue(mid > 8 && mid < 48, "on its way down, not gone at once: \(mid)"); t = play(m, l, from: 1.3, for: 1); XCTAssertEqual(m.points(l, at: t, still: false).last!.y, 50, accuracy: 0.5)
    }
    func testALineSetsOutFromItsCord() { let m = LineModel(); var l = line(swing: 0, y: 90); l.glides = true; l.start = 30; m.step(to: t0, [l], still: false); XCTAssertEqual(m.points(l, at: t0, still: false)[0].y, 30, accuracy: 1); let t = play(m, l, from: 0, for: 0.6); XCTAssertEqual(m.points(l, at: t, still: false)[0].y, 90, accuracy: 0.5) }
    /// Reduce Motion: nothing swings, slides or springs, and the chart, the felt and the place are all there at once.
    func testWithReduceMotionNothingMovesAndNothingIsLost() {
        let m = LineModel(); var l = line(); l.glides = true; l.start = 10; l.height = 44; m.step(to: t0, [l], still: true); XCTAssertEqual(reach(m, l, t0, still: true), 0)
        l.trend = (0..<40).map { Double($0) / 39 }; l.felt = true; m.step(to: t0.addingTimeInterval(0.03), [l], still: true); let a = m.points(l, at: t0.addingTimeInterval(0.03), still: true), b = m.points(l, at: t0.addingTimeInterval(9), still: true); XCTAssertEqual(a, b); XCTAssertEqual(a.last!.y, 6, accuracy: 0.01); XCTAssertEqual(m.felt("a"), 1)
    }
}
