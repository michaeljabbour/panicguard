import XCTest
@testable import TheGuardCore

/// Nothing here reaches GitHub. Every answer is made up.
final class FeedbackTests: XCTestCase {
    private func note(_ t: String, _ code: String = Feedback.code(1)) -> FeedbackNote { FeedbackNote(kind: .problem, text: t, system: "TheGuard 0.5.0, macOS 14.6, 64 GB", code: code) }
    private func issue(_ n: Int, _ t: String, _ body: String = "") -> GitHubIssue { var i = GitHubIssue(number: n, title: t); i.body = body; return i }
    private func part(_ u: URL, _ k: String) -> String? { URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == k }?.value }

    // MARK: what is sent

    func testWhatIsShownIsWhatIsSent() {
        let n = note("Menu is slow & jumps.\nOn a 2nd screen: 50% + é 日本 #1 ?a=b"), u = n.address, b = n.boxes
        XCTAssertEqual(part(u, "what"), b.what); XCTAssertEqual(part(u, "details"), b.details); XCTAssertEqual(part(u, "code"), b.code); XCTAssertEqual(part(u, "title"), "Menu is slow & jumps"); XCTAssertEqual(part(u, "template"), "problem.yml")
        XCTAssertEqual(u.absoluteString.filter { $0 == "&" }.count, 4); XCTAssertFalse(u.absoluteString.contains("labels=")); XCTAssertTrue(GitHub.mayOpen(u)); XCTAssertEqual(n.fitted, n)
    }
    func testLongTextFitsAndKeepsItsCode() {
        for t in ["a" + String(repeating: "\u{301}", count: 4000), String(repeating: "word ", count: 5_000), String(repeating: "日本語", count: 4_000)] {
            var n = note(t); n.hour = String(repeating: "9 ", count: 9_000); let u = n.address
            XCTAssertLessThanOrEqual(u.absoluteString.utf8.count, FeedbackNote.longest); XCTAssertEqual(part(u, "code"), n.code); XCTAssertTrue(part(u, "what")!.hasSuffix("…")); XCTAssertTrue(part(u, "details")!.contains("macOS")); XCTAssertEqual(part(u, "what"), n.fitted.boxes.what)
        }
    }
    func testNothingIsAddedThatWasntChosen() {
        var n = note("It crashed"); n.system = nil; XCTAssertEqual(n.boxes.details, ""); n.agent = "Claude"; XCTAssertEqual(n.boxes.details, "Written by Claude and approved by a person.")
        n.hour = "a ``` b"; XCTAssertEqual(n.boxes.details.components(separatedBy: "```").count, 3, "the box can't be closed early")
    }
    func testTitles() {
        XCTAssertEqual(note("Version 0.5 is slow. Sometimes").title, "Version 0.5 is slow"); XCTAssertEqual(note("  Why?  \nMore").title, "Why")
        let long = note(String(repeating: "abcdefg ", count: 30)).title; XCTAssertTrue(long.hasSuffix("g…")); XCTAssertLessThanOrEqual(long.count, 71); XCTAssertEqual(note("   ").title, "")
    }
    func testTheLastHourHasNoNames() throws {
        let now = Date(); var all: [Sample] = []
        for m in 0..<70 { var s = Sample(Reading(time: now.addingTimeInterval(-Double(m) * 60 - 5), freePercent: 45, cpu: 17, gpu: 32)); s.a = ["Secret App": 900]; all.append(s) }
        all.append(Sample(Reading(time: now, freePercent: 1), event: "Secret App is paused"))
        let h = try XCTUnwrap(Feedback.hour(all, now: now)), l = h.split(separator: "\n")
        XCTAssertEqual(l.count, 12); XCTAssertEqual(l.first, "55 minutes ago: memory 55%, processor 17%, graphics 32%"); XCTAssertTrue(l.last!.hasPrefix("now: memory 55%")); XCTAssertFalse(h.contains("Secret")); XCTAssertNil(Feedback.hour([], now: now))
    }
    func testCodes() {
        XCTAssertEqual(Set((0..<200_000 as Range<UInt64>).map { Feedback.code($0 * 7_919_777 + 13) }).count, 200_000); XCTAssertEqual(Feedback.code().count, 11)
        XCTAssertEqual(Feedback.code(1), "tg-32222222", "the same code as on Windows and Linux")
    }
    func testTidyKeepsLinesAndDropsTricks() {
        XCTAssertEqual(Feedback.tidy("  One\r\nTwo\u{202E}evil\u{0007}\tx  "), "One\nTwoevil x"); XCTAssertLessThanOrEqual(Feedback.tidy(String(repeating: "日", count: 9_000)).utf8.count, Feedback.mostBytes); XCTAssertEqual(Feedback.tidy("👩‍👩‍👧 é"), "👩‍👩‍👧 é")
    }

    // MARK: finding it again

    func testFindsItsOwnAndIsNotFooled() {
        let c = Feedback.code(987_654_321_012)
        XCTAssertEqual(GitHubIssue.find(c, [issue(9, "copy", "### Code\n\n\(c)"), issue(7, "mine", "### What happened?\r\n\r\nx\r\n\r\n### Code\r\n\r\n\(c)"), issue(3, "no", "\(c)x\nmine is \(c) too")])?.number, 7)
        XCTAssertNil(GitHubIssue.find("tg-22222222", [issue(1, "x")]))
    }
    func testNoticesTheSameThing() {
        let all = [issue(4, "Menu opens slowly on a second display"), issue(5, "Add a Danish translation"), issue(6, "Second display shows the wrong menu")]
        XCTAssertEqual(Feedback.alike("The menu opens slowly when I use my second display", all, most: 2).first?.number, 4)
        XCTAssertTrue(Feedback.alike("It crashed", all).isEmpty); XCTAssertTrue(Feedback.alike("The translation is wrong", all).isEmpty)
        var shut = all; shut[0].open = false; XCTAssertNotEqual(Feedback.alike("The menu opens slowly when I use my second display", shut).first?.number, 4)
    }
    func testOnlyTheProjectsOwnPagesOpen() {
        XCTAssertTrue(GitHub.mayOpen(GitHub.page(41)))
        for s in ["http://github.com/michaeljabbour/theguard/issues/1", "https://github.com.evil.example/michaeljabbour/theguard/issues/1", "https://github.com/other/theguard/issues/1"] { XCTAssertFalse(GitHub.mayOpen(URL(string: s)!), s) }
    }

    // MARK: where it stands

    func testSaysWhereItStands() {
        var x = issue(1, "x"); func s(_ n: Int = 0) -> FeedbackStatus { FeedbackStatus(x, replies: n) }
        XCTAssertEqual(s().words(), "Sent"); XCTAssertEqual(s(1), .seen); x.labels = ["Seen"]; XCTAssertEqual(s(), .seen); x.labels = ["In Progress", "bug"]; XCTAssertEqual(s().words(), "Being worked on")
        x.open = false; XCTAssertEqual(s().words(), "Done"); x.milestone = "v0.6"; XCTAssertEqual(s().words(mine: "0.5.0"), "Done, in version 0.6"); XCTAssertEqual(s().words(mine: "0.6.0"), "Done, in version 0.6. You have it")
        x.milestone = "Later"; XCTAssertEqual(s().words(mine: "0.6.0"), "Done, in version Later"); x.reason = "not_planned"; XCTAssertEqual(s().words(), "Not planned. The reason is on GitHub"); x.reason = "duplicate"; XCTAssertEqual(s().words(), "Already reported. The details are on GitHub")
        XCTAssertEqual([FeedbackStatus.waiting, .sent, .seen, .working, .done(version: nil)].map(\.along), [0, 0.15, 0.33, 0.66, 1])
    }
    func testReadsOnlyWhatPeopleSaid() throws {
        let d = Data(#"[{"id":1,"body":"me again","author_association":"NONE","user":{"id":5,"type":"User"}},{"id":2,"body":"Found it.\u202e\nThe menu","author_association":"OWNER","user":{"id":9,"type":"User"}},{"id":3,"body":"stale","author_association":"MEMBER","user":{"id":7,"type":"Bot"}},{"id":4,"body":"Same here","author_association":"NONE","user":{"id":6,"type":"User"}}]"#.utf8)
        XCTAssertEqual(try XCTUnwrap(GitHubReplies(d, author: 5)), GitHubReplies(count: 2, latest: "Found it. The menu", latestID: 2)); XCTAssertNil(GitHubReplies(Data("no".utf8), author: nil))
        let l = try XCTUnwrap(GitHubIssue.list(Data(#"[{"number":1,"title":"A","state":"open","labels":[{"name":"seen"}],"comments":2,"body":null,"user":{"id":5},"milestone":{"title":"0.6"}},{"number":2,"title":"A change","pull_request":{}},{"title":"no number"}]"#.utf8)))
        XCTAssertEqual(l.map(\.number), [1]); XCTAssertEqual(l[0].labels, ["seen"]); XCTAssertEqual(l[0].milestone, "0.6"); XCTAssertEqual(l[0].author, 5); XCTAssertNil(GitHubIssue.list(Data("{}".utf8)))
    }

    // MARK: following it

    func testTellsOnlyOfARepliesAndEndings() {
        var b = FeedbackBook(); let c = Feedback.code(5); b.add(FeedbackReport(note("The menu is slow", c))); XCTAssertTrue(b.following())
        var i = issue(41, "The menu is slow"); XCTAssertNil(b.learned(c, i, GitHubReplies())); XCTAssertEqual(b[c]?.status, .sent); XCTAssertEqual(b[c]?.number, 41)
        i.labels = ["seen"]; XCTAssertNil(b.learned(c, i, GitHubReplies())); i.labels = ["in progress"]; XCTAssertNil(b.learned(c, i, GitHubReplies(count: 1)), "someone else's comment isn't a reply")
        let r = GitHubReplies(count: 2, latest: "Found it.", latestID: 8), n = b.learned(c, i, r); XCTAssertEqual(n?.message.title, "There\u{2019}s a reply to your report"); XCTAssertTrue(n!.message.body.contains("Found it.")); XCTAssertNil(b.learned(c, i, r), "once")
        XCTAssertNil(b.learned(c, i, nil)); XCTAssertEqual(b[c]?.latest, "Found it.", "no answer changes nothing")
        i.open = false; i.reason = "completed"; i.milestone = "0.6"; let e = b.learned(c, i, r); XCTAssertEqual(e?.message, Message("Fixed, thanks to you", "You wrote \u{201C}The menu is slow\u{201D}. It\u{2019}s in version 0.6.")); XCTAssertNil(b.learned(c, i, r)); XCTAssertFalse(b.following())
        i.open = true; XCTAssertNil(b.learned(c, i, r)); XCTAssertTrue(b.following()); i.open = false; i.reason = "not_planned"; XCTAssertEqual(b.learned(c, i, r)?.message.title, "Your report was closed")
    }
    func testGivesUpOnOnesNeverSent() { var b = FeedbackBook(), r = FeedbackReport(note("x")); r.made = Date().addingTimeInterval(-15 * 86_400); b.add(r); XCTAssertFalse(b.following()); XCTAssertEqual(b.reports.count, 1) }
    func testJoiningSomeoneElses() { var b = FeedbackBook(); let r = b.join(issue(4, "Slow menu")); XCTAssertEqual(b.join(issue(4, "Slow menu")), r); XCTAssertEqual(b.reports.count, 1); XCTAssertEqual(r.joined, true); var i = issue(4, "Slow menu"); i.open = false; XCTAssertEqual(b.learned(r.id, i, nil)?.message.title, "Something you reported is done") }

    /// The whole round, with a stand-in for GitHub that writes down what it was asked.
    func testAskingGitHub() async throws {
        final class Asked: @unchecked Sendable { let l = NSLock(); var urls: [String] = []; func add(_ u: URL) { l.lock(); urls.append(u.absoluteString); l.unlock() } }
        let asked = Asked(), c = Feedback.code(77), old = Feedback.code(78), lost = Feedback.code(79)
        var b = FeedbackBook(); b.add(FeedbackReport(note("Private words", c))); for (k, n) in [(old, 3), (lost, 2)] { b.add(FeedbackReport(note("older", k))); _ = b.learned(k, issue(n, "older"), nil) }
        let g = GitHub { u in asked.add(u)
            switch u.absoluteString.replacingOccurrences(of: GitHub.api, with: "") {
            case "?state=all&per_page=100&sort=created": return (200, Data(#"[{"number":41,"title":"Private words","state":"open","comments":120,"body":"x\n\n\#(c)\n","user":{"id":5}}]"#.utf8))
            case "/41/comments?per_page=100&page=2": return (200, Data(#"[{"id":1,"body":"Thanks","author_association":"COLLABORATOR","user":{"id":9}}]"#.utf8))
            case "/3": return (200, Data(#"{"number":3,"title":"older","state":"closed","state_reason":"completed"}"#.utf8))
            case "/2": return (404, Data()); default: return (500, Data()) } }
        let a = await FeedbackBook.ask(g, about: b), news = b.take(try XCTUnwrap(a))
        XCTAssertEqual(Set(news.map(\.code)), [c, old]); XCTAssertEqual(b[c]?.status, .seen); XCTAssertEqual(b[lost]?.status, .gone); XCTAssertNotNil(b.looked)
        XCTAssertEqual(asked.urls.count, 4); for u in asked.urls { XCTAssertTrue(u.hasPrefix("https://api.github.com/repos/michaeljabbour/theguard/issues")); XCTAssertFalse(u.contains("tg-") || u.contains("Private"), "nothing typed is ever sent") }
        let none = await FeedbackBook.ask(GitHub { _ in (403, Data()) }, about: b); XCTAssertNil(none)
        XCTAssertEqual(try JSONDecoder().decode(FeedbackBook.self, from: JSONEncoder().encode(b)), b)
    }

    // MARK: agents

    func testAnAgentCanOnlyAsk() {
        var b = FeedbackBook(); let t = Date(), mine = FeedbackReport(note("My own half-written words")); b.add(mine)
        guard case .new(let r) = b.ask(.problem, "Pausing Music drops AirPlay", by: "Claude\u{202E}", system: nil, now: t) else { return XCTFail() }
        XCTAssertEqual(r.status, .asked); XCTAssertEqual(r.note.agent, "Claude"); XCTAssertEqual(Words.wantsToReport(r).title, "Claude wants to report a problem")
        XCTAssertEqual(b.forAgents.map(\.code), [r.id], "a person's unsent words stay theirs"); XCTAssertEqual(b.forAgents[0].status, "asked"); var only = b; only.remove(mine.id); XCTAssertFalse(only.following(), "nothing to ask GitHub about yet")
        guard case .no = b.ask(.idea, "Pausing Music drops AirPlay", by: "Codex", system: nil, now: t) else { return XCTFail("said twice") }
        b.decline(r.id, now: t); XCTAssertEqual(b.forAgents[0].status, "declined")
        guard case .no = b.ask(.idea, "Another", by: "Someone Else", system: nil, now: t.addingTimeInterval(599)) else { return XCTFail("a no lasts ten minutes, for everyone") }
        guard case .new = b.ask(.idea, "Another", by: "Someone Else", system: nil, now: t.addingTimeInterval(601)) else { return XCTFail() }
        guard case .no = b.ask(.idea, " \n", by: "Claude", system: nil, now: t.addingTimeInterval(700)) else { return XCTFail("empty") }
        for i in 0..<9 { _ = b.ask(.idea, "More \(i)", by: "Claude", system: nil, now: t.addingTimeInterval(700)) }; XCTAssertEqual(b.reports.filter { $0.status == .asked }.count, FeedbackBook.unread)
        _ = b.learned(mine.id, issue(8, "Mine"), nil); XCTAssertTrue(b.forAgents.contains { $0.number == 8 }, "public now")
    }
    func testItNeverGrowsForever() { var b = FeedbackBook(); for i in 0..<100 { b.add(FeedbackReport(note("\(i)", Feedback.code(UInt64(i))))) }; XCTAssertEqual(b.reports.count, FeedbackBook.most); XCTAssertEqual(b.reports[0].title, "99") }
}
