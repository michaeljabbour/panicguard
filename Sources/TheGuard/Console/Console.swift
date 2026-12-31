import AppKit
import SwiftUI
import TheGuardCore

@MainActor final class ConsoleModel: ObservableObject {
    enum Tab: String, CaseIterable { case now = "Now", computer = "Computer", agents = "Agents", bids = "Bids", history = "History", settings = "Settings" }
    enum Period: Double, CaseIterable { case hour = 1, day = 24, three = 72, week = 168; var name: String { self == .hour ? "Hour" : self == .day ? "Day" : self == .three ? "3 days" : "Week" }; var seconds: Double { rawValue * 3600 } }
    @Published var tab = Tab.now { didSet { if tab != oldValue { stop(); if tab == .history, period == .hour { period = .day }; if tab == .now || tab == .history { load() } } } }
    @Published var agentPage = AgentsView.Page.health
    @Published var agentRequest = 0
    enum HistoryPage: String, CaseIterable { case summary = "Summary", crashes = "Crash reports" }
    @Published var historyPage = HistoryPage.summary
    @Published var limits: [LimitStory] = []            // when a subscription limit was used up, or how close it came
    @Published var stories: [SessionStory] = []          // what each session got done in this period
    @Published var slowdowns: [Slowdown] = []            // when the Mac was short of something, and what grew before
    @Published var section = SettingsSection.general
    func showTools() { section = .tools; tab = .settings }
    func showAgents(_ page: AgentsView.Page) {
        agentPage = page
        agentRequest += 1
        tab = page == .table || page == .turns ? .bids : .agents
    }
    // The record
    @Published var period = Period.hour { didSet { if period != oldValue { toNow(); load() } } }
    @Published var range = Date().addingTimeInterval(-3600)...Date()
    @Published var points: [Sample] = []                 // thinned for drawing
    @Published var named: [Sample] = []                  // the readings that name apps, in order
    @Published var sessions: [SessionMoment] = []        // what agent sessions were doing, in order
    @Published var marks: [CrashMark] = []
    @Published var notable: Trend?                       // the one thing in this period most worth going to
    @Published var began: Date?                          // when the record starts, if that's inside the period
    @Published private(set) var pos: Date?               // the moment being looked at; nil is now
    @Published private(set) var playing = false
    @Published var follow: String?                       // an app kept in view while moving through time
    var keyed: String?                                   // the app the keyboard is on
    // Reports
    @Published var reports: [Diagnostic] = []
    @Published var picked: DiagnosticGroup.ID?
    @Published var day: Int?                             // a day chosen in the week, counted back from today
    @Published var same: String?
    @Published var before: [String: Sample] = [:]        // the last reading before each Mac crash
    @Published var loaded = false
    private let folder: URL?
    private var turn = 0, player: Timer?, lastFull = Date.distantPast
    init(folder: URL?) { self.folder = folder }

    // MARK: moving through time

    var past: Bool { pos != nil }
    func fraction(_ d: Date) -> Double { min(1, max(0, d.timeIntervalSince(range.lowerBound) / max(1, range.upperBound.timeIntervalSince(range.lowerBound)))) }
    func date(_ f: Double) -> Date { range.lowerBound.addingTimeInterval(min(1, max(0, f)) * range.upperBound.timeIntervalSince(range.lowerBound)) }
    func go(_ d: Date?) { stop(); set(d) }
    private func set(_ d: Date?) { pos = d.flatMap { fraction($0) >= 0.996 ? nil : max($0, range.lowerBound) } }
    func toNow() { stop(); pos = nil }
    /// A hundredth of the period at a time.
    func nudge(_ n: Double) { go((pos ?? range.upperBound).addingTimeInterval(n * range.upperBound.timeIntervalSince(range.lowerBound) / 100)) }
    func stop() { player?.invalidate(); player = nil; if playing { playing = false } }
    /// From here, or from the start when it's showing now. With Reduce Motion it steps once a second instead of sweeping.
    func replay(from d: Date? = nil, still: Bool) {
        stop(); let from = (d ?? pos).map(fraction) ?? 0, began = Date(); playing = true; set(date(from))
        let t = Timer(timeInterval: still ? 1 : 1.0 / 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            if let f = Moment.replay(from: from, after: Date().timeIntervalSince(began)) { self.set(self.date(f)) } else { self.toNow() }
        } }
        RunLoop.main.add(t, forMode: .common); player = t
    }
    func moment(_ d: Date, totalMB: Int) -> Moment? { Moment.at(d, named, totalMB: totalMB) }

    // MARK: reports

    private var shown: [Diagnostic] { day == nil ? reports : reports.filter { Self.back(Self.time($0)) == day } }
    var important: [DiagnosticGroup] { DiagnosticGroup.from(shown.filter { $0.kind.matters }).sorted { ($0.latest.kind, $1.latest.date) < ($1.latest.kind, $0.latest.date) } }      // the Mac itself first
    var routine: [DiagnosticGroup] { DiagnosticGroup.from(shown.filter { !$0.kind.matters }) }
    static let notes = "notes"
    var current: DiagnosticGroup? { picked == Self.notes && !routine.isEmpty ? nil : important.first { $0.id == picked } ?? important.first }
    /// Days of the week with a crash, 0 for today, and what crashed.
    var crashDays: [Int: CrashDay] { CrashDay.week(reports.filter { $0.kind.crashed }.map { ($0.kind, Self.back(Self.time($0))) }) }
    nonisolated static func back(_ d: Date) -> Int { let c = Calendar.current; return c.dateComponents([.day], from: c.startOfDay(for: d), to: c.startOfDay(for: Date())).day ?? 0 }
    nonisolated static func time(_ d: Diagnostic) -> Date { d.kind == .macCrash ? times.of(d) : d.date }
    /// The file is written after the restart, so the time is inside it. Read once.
    private final class Times: @unchecked Sendable { private let l = NSLock(); private var t: [String: Date] = [:]; func of(_ d: Diagnostic) -> Date { l.lock(); defer { l.unlock() }; if let x = t[d.file] { return x }; let x = PanicReport.time(ofFile: d.file) ?? d.date; t[d.file] = x; return x } }
    nonisolated private static let times = Times()
    func open(_ m: CrashMark) { day = nil; picked = m.group; historyPage = .crashes; tab = .history }

    // MARK: reading it, away from the window

    func load() {
        guard let folder else { return }
        turn += 1; let mine = turn, long = period.seconds, full = Date().timeIntervalSince(lastFull) > 20, old = reports, oldBefore = before, oldSame = same
        if full { lastFull = Date() }
        Task.detached(priority: .userInitiated) {
            let now = Date(), from = now.addingTimeInterval(-long), rec = Recorder(folder: folder), all = rec.samples(since: from)
            let p = Moment.thin(all, from: from, to: now, n: 480), named = all.filter { $0.a != nil && $0.e == nil }, notable = Trend.find(all).first { $0.kind != .calm }, sessions = SessionRecord(folder: folder).read(since: from), stories = SessionStory.all(sessions), limits = LimitStory.all(sessions), slow = Slowdown.find(all, sessions)
            await MainActor.run {
                guard mine == self.turn, self.pos == nil else { return }         // a newer choice was made, or someone is looking at the past
                self.points = p; self.named = named; self.sessions = sessions; self.stories = stories; self.limits = limits; self.slowdowns = slow; self.notable = notable; self.range = from...now; self.began = all.first.flatMap { $0.date.timeIntervalSince(from) > long / 20 ? $0.date : nil }; self.marks = self.crashes(old)
            }
            guard full else { return }
            let r = Diagnostic.all(since: now.addingTimeInterval(-7 * 86_400)), mac = r.filter { $0.kind == .macCrash }
            let same = mac.isEmpty ? oldSame : PanicReport.compare(mac.map { (try? String(contentsOfFile: $0.file, encoding: .utf8)).flatMap { PanicReport.fingerprint($0) } })
            var before = oldBefore; for d in mac where before[d.file] == nil { before[d.file] = rec.before(Self.time(d)) }
            await MainActor.run { [before] in self.reports = r; self.same = mac.isEmpty ? nil : same; self.before = before; self.loaded = true; self.marks = self.crashes(r) }
        }
    }
    func crashes(_ r: [Diagnostic]) -> [CrashMark] { CrashMark.on(r.map { ($0, Self.time($0)) }, range, apart: range.upperBound.timeIntervalSince(range.lowerBound) / 30) }
}

/// Can say it has the keyboard when it hasn't, so a check can try the keys without taking the real one.
final class ConsoleWindow: NSWindow { var saysKey = false; override var isKeyWindow: Bool { saysKey || super.isKeyWindow } }

struct ConsoleView: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @State private var seen = false
    var body: some View {
        VStack(spacing: 0) {
            ConsoleHeader(model: model, watch: watch)
            ZStack {
                switch model.tab {
                case .now: ConsoleNow(model: model, watch: watch)
                case .computer: ComputerView(watch: watch)
                case .agents: AgentsView(watch: watch, page: model.agentPage, totalMB: Int(watch.reading.totalBytes >> 20)).id(model.agentRequest)
                case .bids: AgentsView(watch: watch, page: model.agentPage == .turns ? .turns : .table, totalMB: Int(watch.reading.totalBytes >> 20)).id("bids \(model.agentRequest)")
                case .history: ConsoleHistory(model: model, watch: watch)
                case .settings: SettingsView(model: model, watch: watch)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: Self.least.width, maxWidth: .infinity, minHeight: Self.least.height, maxHeight: .infinity).font(.system(size: 13))
        .overlay(alignment: .topTrailing) { FeedbackOver(desk: watch.feedback) }
        .ignoresSafeArea().finished(critical: watch.level == .critical)
        .background(Seen { seen = $0 }).task { while !Task.isCancelled { if seen { watch.computer.keepLooking() }; try? await Task.sleep(for: .seconds(seen ? 30 : 1)) } }
    }
    static let least = CGSize(width: 900, height: 640), usual = CGSize(width: 1080, height: 720), header = 56.0
}

private struct FeedbackOver: View {
    @ObservedObject var desk: FeedbackDesk
    var body: some View { if desk.showing && !desk.atMenu { FeedbackPanel(desk: desk).padding(.top, 52).padding(.trailing, 20) } }
}
private struct FeedbackButton: View {
    @ObservedObject var desk: FeedbackDesk
    var body: some View {
        let go = { if desk.showing { desk.close() } else { desk.begin() } }
        Button("Feedback", action: go).buttonStyle(QuietButton(on: desk.showing, quiet: !desk.showing, height: 30)).tabbed(go).fixedSize().accessibilityIdentifier("console.feedback")
    }
}
private struct ConsoleHeader: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @ObservedObject var feed: Feed
    init(model: ConsoleModel, watch: Watch) { self.model = model; self.watch = watch; feed = watch.feed }
    @Environment(\.palette) private var p
    var body: some View {
        let past = model.tab == .now ? model.pos : nil
        // The sides take the same width, so the tabs stay in the middle until one side needs more.
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(past.map { Moment.clock($0) } ?? Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow, needs: feed.needs.count).title).font(.system(size: 15, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).fixedSize(horizontal: past != nil, vertical: false).accessibilityAddTraits(.isHeader)
                if past != nil { Button("Back to now") { model.toNow() }.buttonStyle(QuietButton(quiet: true)).fixedSize().keyboardShortcut(.cancelAction).accessibilityIdentifier("console.now") }
            }.padding(.leading, 94).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(Array(ConsoleModel.Tab.allCases.enumerated()), id: \.element) { i, t in
                    Button(t.rawValue) { model.tab = t }.buttonStyle(QuietButton(on: model.tab == t, quiet: model.tab != t, height: 30, side: 10)).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                        .accessibilityAddTraits(model.tab == t ? .isSelected : []).accessibilityIdentifier("console.tab.\(t.rawValue)")
                }
            }.fixedSize()
            HStack(spacing: 8) {
                if past == nil { FeedbackButton(desk: watch.feedback) }      // the time and the way back need its room
                ConsoleAsk(watch: watch, topic: "How is my Mac doing, and is there anything I should do?")
            }.padding(.trailing, 20).frame(maxWidth: .infinity, alignment: .trailing)
        }.frame(height: ConsoleView.header)
    }
}

/// Text that turns out to be a button when pointed at.
struct QuietButton: ButtonStyle {
    var on = false, quiet = false, height = 28.0, side = 10.0
    @State private var over = false
    @Environment(\.palette) private var p
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).padding(.horizontal, side).frame(minWidth: 28, minHeight: height, maxHeight: height).foregroundStyle(quiet ? p.quiet : p.ink)
            .background(on || over ? p.wash : .clear, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.ink, lineWidth: focused ? 2 : 0))
            .opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// Hands the question to the agent the person already uses, and says first what leaves the Mac.
struct ConsoleAsk: View {
    let watch: Watch, topic: String
    var about: String?, report: String?, prominent = false
    @AppStorage("agent") private var last = ""
    static func first() -> Agent? { let a = Agent.installed(), l = Prefs.d.string(forKey: "agent"); return a.first { $0.name == l } ?? a.first }
    var body: some View {
        let all = Agent.installed()
        if let first = all.first(where: { $0.name == last }) ?? all.first {
            Button("Ask \(first.name)") { watch.ask(first, topic, about: about, report: report) }.buttonStyle(PillButton(prominent: prominent)).fixedSize()
                .help("Opens \(first.name) in your terminal. App names, readings and crash reports leave your Mac if it uses an online model. Right-click to ask another.")
                .contextMenu { ForEach(all) { a in Button("Ask \(a.name)") { watch.ask(a, topic, about: about, report: report) } } }
                .accessibilityActions { ForEach(all.filter { $0 != first }) { a in Button("Ask \(a.name)") { watch.ask(a, topic, about: about, report: report) } } }
        }
    }
}

/// One click from a crash to an agent that has the question, the report and what this Mac was doing.
struct Investigate: View {
    let watch: Watch, topic: String
    var about: String?, report: String?, prominent = false, short = false
    @AppStorage("agent") private var last = ""
    @State private var copied = false
    static func steps(_ s: String) -> String { s + " Find the most likely cause and say how sure you are. Look at what this Mac can tell you, such as the app's version, how it was started and whether earlier reports are alike. Then say what I should do next." }
    static func start(_ i: LaunchIssue) -> String { steps("Investigate why '\(Words.clean(i.app, 60))' \(i.repeated ? "keeps failing" : "failed") to start. TheGuard noticed: \(i.detail)" + (i.file == nil ? "" : " The crash report is in 'reportFile'.")) }
    var body: some View {
        let all = watch.demo ? [Agent(name: "Claude Code", command: "claude", path: "", before: [])] : Agent.installed()
        if let first = all.first(where: { $0.name == last }) ?? all.first {
            Button(short ? "Investigate" : "Investigate with \(first.name)") { go(first) }.buttonStyle(PillButton(prominent: prominent)).fixedSize().accessibilityIdentifier("console.investigate")
                .help("Opens \(first.name) in your terminal with the crash report and what TheGuard recorded. They leave your Mac if it uses an online model. Right-click to use another agent.")
                .contextMenu { ForEach(all) { a in Button("Investigate with \(a.name)") { go(a) } } }
                .accessibilityActions { ForEach(all.filter { $0 != first }) { a in Button("Investigate with \(a.name)") { go(a) } } }
        } else {
            Button(copied ? "Copied" : "Copy for an agent") { copyText(topic + (report.map { "\nreportFile: " + $0 } ?? "")); Copied.show($copied) }.buttonStyle(PillButton(prominent: prominent)).fixedSize()
                .help("Copies the question and where the report is, to paste into any agent.")
        }
    }
    private func go(_ a: Agent) { watch.ask(a, topic, about: about, report: report) }
}

/// The same list on right-click and for VoiceOver.
struct ConsoleActs: View {
    let acts: [ConsoleAct], run: (ConsoleAct) -> Void
    var body: some View {
        ForEach(acts) { a in
            if a.gap { Divider() }
            Button(a.title + (a.off && !a.why.isEmpty ? " (\(a.why.lowercased()))" : ""), role: a.danger ? .destructive : nil) { run(a) }.disabled(a.off)
        }
    }
}
extension View {
    func consoleActs(_ acts: [ConsoleAct], _ run: @escaping (ConsoleAct) -> Void) -> some View {
        contextMenu { ConsoleActs(acts: acts, run: run) }.accessibilityActions { ForEach(acts.filter { !$0.off }) { a in Button(a.title) { run(a) } } }
    }
}
func copyText(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
@MainActor func when(_ d: Date) -> String { d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).month().day().hour().minute()) }
