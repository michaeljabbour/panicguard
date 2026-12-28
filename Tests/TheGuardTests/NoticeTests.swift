import SwiftUI
import XCTest
@testable import TheGuard
@testable import TheGuardCore

/// The notices: one open, the rest waiting, in the right order. Nothing is shown and nothing is played.
@MainActor final class NoticeTests: MadeUp {
    override func setUp() async throws { try await super.setUp(); var d = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); d["sounds"] = false; Prefs.d.setVolatileDomain(d, forName: UserDefaults.argumentDomain) }
    private let w = Watch(demo: true)
    private var titles: [String] { w.board.map(\.message.title) }
    /// `ago` is in seconds.
    private func put(_ n: String, ago: Double = 0) { var a = StudioMenu.alert(n); a.at = Date().addingTimeInterval(-ago); w.put(a) }
    private func say(_ t: String, ago: Double = 0) { var a = AlertItem(kind: .warning, message: Message(t, "")); a.at = Date().addingTimeInterval(-ago); w.put(a) }

    func testEmergenciesThenQuestionsThenNews() {
        for (i, n) in ["critical", "agent", "privacy", "crash", "quit", "reply"].enumerated() { put(n, ago: Double(60 - i)) }
        XCTAssertEqual(titles, ["Music is paused", "Quit Music?", "Claude wants to pause Music", "Fixed, thanks to you", "Your Mac crashed and restarted", "Claude is looking at your screen"])
    }
    func testAClickBringsOneUpAndAnEmergencyTakesTheFrontAgain() {
        put("critical"); put("agent"); w.bring(w.board[1].id); XCTAssertEqual(titles.first, "Claude wants to pause Music"); XCTAssertTrue(w.board[1].urgent, "the emergency is still first in line")
        put("stuck"); XCTAssertEqual(titles.first, "Your Mac is almost out of memory"); w.bring(w.board[2].id); w.dismiss(w.board[0].id); XCTAssertTrue(w.board[0].urgent)
    }
    func testTheSameThingAgainIsTheSameNotice() {
        w.show(.warning, Message("Music is keeping your Mac busy", "Nine cores."), about: "processor"); let id = w.alerts[0].id; w.show(.warning, Message("Xcode is keeping your Mac busy", "Ten cores."), about: "processor")
        XCTAssertEqual(w.alerts.count, 1); XCTAssertEqual(w.alerts[0].id, id); XCTAssertEqual(w.alerts[0].message.body, "Ten cores."); XCTAssertEqual(w.events.count, 2, "both are in Earlier today")
    }
    func testNothingSlidesUnderThePointer() {
        say("One"); w.point(true); say("Two"); put("agent"); XCTAssertEqual(titles.first, "One"); put("critical"); XCTAssertEqual(titles.first, "Music is paused", "except an emergency")
        w.dismiss(w.board[0].id); w.point(false); XCTAssertEqual(titles.first, "Claude wants to pause Music")
        say("Three"); w.point(true); say("Four"); w.point(false); XCTAssertEqual(titles[0], "Claude wants to pause Music")
    }
    func testNewsLeavesAfterFourteenSecondsAndPointingStopsIt() {
        w.lit = { true }; say("One", ago: 5); say("Two"); XCTAssertTrue(w.clock.running); w.clock.tick(10); XCTAssertEqual(w.clock.left, 4 / 14, accuracy: 0.05)
        w.point(true); w.clock.tick(100); XCTAssertEqual(titles.first, "Two"); w.point(false); w.clock.tick(4.1); XCTAssertEqual(titles, ["One"], "one at a time")
        XCTAssertEqual(w.clock.left, 1, accuracy: 0.05, "the next has its own fourteen seconds"); w.clock.tick(7); say("One"); XCTAssertEqual(w.clock.left, 1, accuracy: 0.05, "and so has a repeat"); w.clock.tick(14.1); XCTAssertTrue(w.alerts.isEmpty); XCTAssertFalse(w.clock.running)
    }
    func testNewsWaitsBehindTheLockScreen() { w.lit = { false }; say("One"); w.clock.tick(500); XCTAssertEqual(titles, ["One"]); w.lit = { true }; w.clock.tick(14.1); XCTAssertTrue(w.alerts.isEmpty) }
    func testQuestionsAndCrashesStay() { for n in ["critical", "stuck", "warning", "agent", "capture", "quit", "report", "crash"] { w.alerts = []; put(n); XCTAssertFalse(w.clock.running, n) } }
    func testSafeToResumeStaysOnlyWhileSomethingIsPaused() {
        guard case .paused(let p) = StudioMenu.alert("critical").kind else { return XCTFail() }; w.paused = [p]; put("recovered"); XCTAssertFalse(w.clock.running); w.paused = []; XCTAssertTrue(w.alerts.isEmpty)
    }
    /// The good news takes the emergency's place. It once waited behind it as a line.
    func testRecoveringReplacesTheEmergency() {
        var t = Date(); func feed(_ free: Int, _ s: Int) { for _ in 0..<s / 2 { t += 2; w.take(Reading(time: t, freePercent: free)) } }
        w.paused = Studio.panelWatch(.critical).paused; if w.paused.isEmpty { w.paused = StudioMenu.watch(.paused).paused }; XCTAssertFalse(w.paused.isEmpty)
        feed(4, 12); put("critical"); feed(60, 20); XCTAssertEqual(w.board.count, 1); guard case .safe? = w.board.first?.kind else { return XCTFail("\(titles)") }
    }
    func testWhatIsNoLongerTrueLeaves() {
        put("warning"); w.show(.warning, Message("Hot", ""), about: "heat"); w.level = .warning; w.tidyBoard(Reading(freePercent: 90)); XCTAssertEqual(w.alerts.count, 2); w.level = .calm; w.tidyBoard(Reading(freePercent: 90)); XCTAssertEqual(titles, ["Hot"])
        say("Old", ago: 3700); put("quit", ago: 3700); w.tidyBoard(Reading(freePercent: 90)); XCTAssertEqual(titles, ["Quit Music?", "Hot"], "a question waits as long as it takes")
    }
    func testAPileIsKeptShortAndNoQuestionIsLost() { put("agent", ago: 100); put("critical", ago: 90); for i in 0..<30 { say("\(i)") }; XCTAssertEqual(w.alerts.count, 12); XCTAssertEqual(titles.prefix(2), ["Music is paused", "Claude wants to pause Music"]); XCTAssertTrue(titles.contains("29")) }
    func testEveryKindHasPlainWordsWithoutNames() { for n in Studio.names { let a = StudioMenu.alert(n); XCTAssertFalse(a.plainly.contains("Music") || a.plainly.contains("Claude"), n); XCTAssertFalse(a.message.title.isEmpty) } }

    func testEarlierTodayIsTodayInTheSameWords() {
        w.show(.crash(PanicReport(file: "/", date: Date(), process: nil, summary: "")), Message("Your Mac crashed and restarted", "")); w.show(.update, Message("Version 9 is available", ""), silent: true); w.events.append(Event(date: Date().addingTimeInterval(-86_400 * 1.01), text: "Yesterday"))
        XCTAssertEqual(w.earlierToday.map(\.text), ["Version 9 is available", "Your Mac crashed and restarted"]); for i in 0..<400 { w.note("\(i)") }; XCTAssertEqual(w.events.count, 300)
    }
    /// Three lines at most, and then a count. Measured on the real view.
    func testThePanelNeverPilesUp() {
        func height() -> CGFloat { NSHostingView(rootView: AlertStack(watch: w, opaque: true)).fittingSize.height }
        put("critical"); let one = height(); say("1"); XCTAssertEqual(height() - one, 52, accuracy: 1); say("2"); say("3"); let four = height(); XCTAssertEqual(four - one, 152, accuracy: 1); say("4"); let five = height(); for i in 5..<11 { say("\(i)") }; XCTAssertEqual(height(), five); XCTAssertEqual(five - four, 38, accuracy: 1)
    }
}

/// Feedback in the app, with a stand-in for GitHub and for the browser. No real page is ever opened or asked.
@MainActor final class FeedbackDeskTests: MadeUp {
    private final class Web: @unchecked Sendable { private let l = NSLock(); private var a: [String] = [], b = "[]"; var asked: [String] { l.lock(); defer { l.unlock() }; return a }; var issues: String { get { l.lock(); defer { l.unlock() }; return b } set { l.lock(); b = newValue; l.unlock() } }
        func answer(_ u: URL) -> (Int, Data)? { l.lock(); a.append(u.absoluteString); l.unlock(); return (200, Data(issues.utf8)) } }
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("theguard-feedback-\(UUID())")
    private var opened: [URL] = []
    private lazy var watch = Watch(folder: folder)
    private let web = Web()
    private func desk() -> FeedbackDesk { let web = web; return FeedbackDesk(watch, github: GitHub { web.answer($0) }, open: { [unowned self] in opened.append($0); return true }) }
    override func setUp() async throws { try await super.setUp(); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); var d = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); d["sounds"] = false; Prefs.d.setVolatileDomain(d, forName: UserDefaults.argumentDomain) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder); try await super.tearDown() }

    func testFailedBrowserKeepsDraft() {
        let d = FeedbackDesk(watch, github: GitHub { _ in nil }, open: { _ in false })
        d.text = "My draft"; d.send()
        XCTAssertTrue(d.browserFailed); XCTAssertTrue(d.book.reports.isEmpty)
        XCTAssertEqual(d.text, "My draft")
    }

    func testWritingSendingAndHearingBack() async throws {
        let d = desk(); d.send(); XCTAssertTrue(opened.isEmpty, "nothing written"); d.kind = .idea; d.text = "Show fan speed"
        XCTAssertTrue(d.system); XCTAssertFalse(d.hour); let n = d.note; XCTAssertEqual(n.boxes.details, d.systemLine); d.send()
        XCTAssertEqual(opened, [n.address], "what was shown is what goes"); XCTAssertEqual(d.tab, .yours); XCTAssertTrue(d.text.isEmpty); XCTAssertEqual(d.book.reports.map(\.status), [.waiting]); XCTAssertTrue(web.asked.isEmpty, "sending asks GitHub nothing")
        web.issues = #"[{"number":7,"title":"Show fan speed","state":"closed","state_reason":"completed","milestone":{"title":"0.6"},"body":"\#(n.code)"}]"#
        await d.daily(); XCTAssertEqual(d.book.reports[0].status, .done(version: "0.6")); XCTAssertEqual(watch.alerts.map(\.message.title), ["Your idea is done"]); XCTAssertEqual(watch.alerts[0].rank, .news)
        d.settled(); let again = desk(); XCTAssertEqual(again.book, d.book, "kept for next time"); XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("feedback.json").path)[.posixPermissions] as? Int, 0o600)
        let was = web.asked.count; await again.daily(); XCTAssertEqual(web.asked.count, was, "nothing is open, so nobody is asked"); again.see(again.book.reports[0]); XCTAssertEqual(opened.last, GitHub.page(7))
    }
    func testMeToo() async { let d = desk(); web.issues = #"[{"number":4,"title":"Menu opens slowly on a second display","state":"open"}]"#; await d.ask(); d.text = "The menu opens slowly on my display"; XCTAssertEqual(d.same?.number, 4); XCTAssertFalse(d.joined); d.meToo(); XCTAssertTrue(d.joined); XCTAssertEqual(opened, [GitHub.page(4)]); XCTAssertEqual(d.book.reports.map(\.number), [4]) }
    func testAnAgentWritesAndOnlyThePersonSends() {
        let d = desk(); d.text = "My own words"; let r = d.received(.feedback(.problem, "Pausing Music drops AirPlay"), by: "Claude"); XCTAssertEqual(r.status, "asked"); let code = r.code!
        XCTAssertEqual(watch.board.first?.message.title, "Claude wants to report a problem"); XCTAssertEqual(d.received(.feedback(.idea, "More"), by: "Codex").status, "busy"); XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(d.received(.init(verb: "feedback_status"), by: "Claude").reports?.map(\.status), ["asked"])
        d.read(code); XCTAssertEqual(d.text, "Pausing Music drops AirPlay"); d.close(); XCTAssertEqual(d.text, "My own words", "the person's own words come back"); XCTAssertEqual(d.book[code]?.status, .asked)
        d.read(code); d.text += ", on two speakers."; XCTAssertTrue(d.note.boxes.details.hasPrefix("Written by Claude and approved by a person.")); XCTAssertEqual(d.note.code, code); d.send(); XCTAssertEqual(opened.count, 1); XCTAssertEqual(d.book[code]?.status, .waiting); XCTAssertEqual(d.book.reports.count, 1); XCTAssertEqual(d.text, "My own words")
    }
    func testANoLastsTenMinutes() { let d = desk(), r = d.received(.feedback(.problem, "One"), by: "Claude"); watch.alerts = []; d.decline(r.code!); XCTAssertEqual(d.received(.feedback(.problem, "Two"), by: "Codex").status, "refused"); XCTAssertTrue(watch.alerts.isEmpty); XCTAssertEqual(d.received(.init(verb: "feedback_status"), by: "Claude").reports?.first?.says, "The person chose not to send it") }
}
