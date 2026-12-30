import SwiftUI
import TheGuardCore

/// What the view can ask for. Kept apart from the watch, so a test or a picture can listen instead.
struct AgentDeeds {
    var act: (AgentAct, AgentTurn) -> Void, resume: (AgentTurn) -> Void, judged: (SignalNote, Bool) -> Void
    var propose: (Rubric) -> [String], trial: (Rubric) -> Trial, share: () -> Void
    @MainActor static func on(_ w: Watch) -> AgentDeeds {
        AgentDeeds(act: { a, t in w.act(a, on: t) }, resume: { w.resume(turn: $0) }, judged: { w.judged($0, worth: $1) }, propose: { w.propose($0) }, trial: { w.trial($0) }, share: { if !w.demo { Prefs.d.set(true, forKey: "agentsShare") } })
    }
}

/// The console's Agents tab: the sessions, what they run, and how they are set up. Its Bids tab is the same view on the table or the timeline.
struct AgentsView: View {
    enum Page: String { case health = "Sessions", table = "Table", turns = "Timeline", workload = "Workload", connections = "Setup", signals = "Issues", rubric = "Rules"
        /// Issues belong to the sessions, and the rules to the setup.
        var bids: Bool { self == .table || self == .turns }
        var tab: Page { self == .signals ? .health : self == .rubric ? .connections : self }
    }
    @ObservedObject var watch: Watch
    @State var page = Page.health
    @State var explaining = false
    @State var picked: UInt32?
    var deeds: AgentDeeds?, totalMB: Int?, news = BidNews()      // news: for a picture of something happening
    @Environment(\.palette) private var p

    var body: some View {
        let s = watch.agents, d = deeds ?? .on(watch), total = totalMB ?? watch.totalMB
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(s)).font(.system(size: 30, weight: .light)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                    Text(note(s)).font(.system(size: 14)).foregroundStyle(p.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if explaining { Button("Back") { explaining = false }.keyboardShortcut(.cancelAction).buttonStyle(PillButton()).tabbed { explaining = false } } else {
                    if page.bids { Button("How turns work") { explaining = true }.buttonStyle(PlainWords()).tabbed { explaining = true } }
                    if page == .signals { Button("Back to sessions") { page = .health }.buttonStyle(PlainWords()).tabbed { page = .health } }
                    if page.tab == .connections { Button(page == .rubric ? "Back to setup" : "Rules") { page = page == .rubric ? .connections : .rubric }.buttonStyle(PlainWords()).tabbed { page = page == .rubric ? .connections : .rubric } }
                    Segments(options: pages.map { ($0, $0.rawValue) }, picked: Binding(get: { page.tab }, set: { page = $0 }), label: page.bids ? "Bids" : "Agents").focusable()
                        .onKeyPress(.leftArrow) { move(-1) }.onKeyPress(.rightArrow) { move(1) }.fixedSize()
                }
            }.padding(.horizontal, 40).padding(.top, 26)
            GeometryReader { g in
                if explaining { TakingTurns(size: g.size) } else {
                    switch page {
                    case .connections: ConnectionsView(watch: watch)
                    case .health: SessionsView(watch: watch, navigate: { page = $0 })
                    case .workload: WorkloadView(watch: watch)
                    case .table: BidsTable(state: s, total: total, size: g.size, deeds: d, picked: $picked, news: news)
                    case .turns: AgentTurns(state: s, total: total, size: g.size, deeds: d, picked: $picked)
                    case .signals: AgentSignals(state: s, total: total, size: g.size, deeds: d)
                    case .rubric: AgentRubric(state: s, size: g.size, deeds: d)
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private var pages: [Page] { page.bids ? [.table, .turns] : [.health, .workload, .connections] }
    private func move(_ n: Int) -> KeyPress.Result { let i = pages.firstIndex(of: page.tab)! + n; guard pages.indices.contains(i) else { return .ignored }; page = pages[i]; return .handled }
    private func title(_ s: AgentsState) -> String {
        if explaining { return "Taking turns" }
        switch page {
        case .health: let n = watch.feed.needs.count; return n > 0 ? AgentNeed.title(n) : "Agent sessions"
        case .table, .turns: return BidTable.title(s)
        case .workload: return "What agents are running"
        case .connections: return "Connect your agents"
        case .signals: return AgentWords.lookAt(AgentWords.shown(s).signals.count)
        case .rubric: return "What counts as trouble"
        }
    }
    private func note(_ s: AgentsState) -> String {
        if page == .connections { return "Agent apps take turns over MCP. AI sources report context and limits. You allow each one." }
        if page == .workload { return "Traced from each session\u{2019}s own program. Nothing here is stopped or deleted for you." }
        if page == .table, !explaining { return BidTable.note(s) }
        return page == .health ? s.sharing ? AgentWords.room(s) + " · " + AgentWords.kept(s) : "Sharing is off. Local app readings are still available." : explaining ? "How agents share the memory, and what gives way when it runs short." : page == .turns ? s.sharing ? AgentWords.room(s) + ". " + AgentWords.kept(s) : AgentWords.kept(s) : page == .signals ? "TheGuard measures all of this itself. What an agent says never changes the result." : "Pick a limit and move it. TheGuard tries the change on your last seven days before using it."
    }
}

/// Words that can be pressed, for the smaller choices.
struct PlainWords: ButtonStyle {
    @Environment(\.palette) private var p
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(p.ink).underline(focused).padding(.horizontal, 8).frame(minWidth: 28, minHeight: 34).opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}
extension View {
    func whenSeen(_ tell: @escaping (Bool) -> Void) -> some View { background(Seen(change: tell).accessibilityHidden(true)) }
    /// Tab reaches it and Return or Space presses it, even when the system's own keyboard navigation is off.
    @MainActor func tabbed(_ press: @escaping () -> Void) -> some View {
        focusable(!NSApp.isFullKeyboardAccessEnabled).focusEffectDisabled().onKeyPress(keys: [.return, .space]) { _ in press(); return .handled }
    }
}

// MARK: how it works

struct TakingTurns: View {
    let size: CGSize
    @State private var copied = false
    @Environment(\.palette) private var p
    var body: some View {
        let wide = size.width >= 1000, side: CGFloat = wide ? 232 : 186
        ScrollView {
            HStack(alignment: .top, spacing: wide ? 40 : 28) {
                list("Who goes first", AgentGuide.first).frame(width: side, alignment: .leading)
                list("When memory runs short", AgentGuide.short).frame(width: side, alignment: .leading)
                VStack(alignment: .leading, spacing: wide ? 12 : 8) {
                    HStack { heading("What agents are told"); Spacer(); Button(copied ? "Copied" : "Copy", action: copy).buttonStyle(PillButton()).tabbed(copy) }
                    ForEach(AgentGuide.told, id: \.self) { Text(Self.marked($0)).font(.system(size: wide ? 13.5 : 12.5)).lineSpacing(wide ? 3 : 1.5).fixedSize(horizontal: false, vertical: true) }
                }.padding(.horizontal, wide ? 24 : 18).padding(.vertical, wide ? 20 : 14).background(p.deep, in: RoundedRectangle(cornerRadius: 14))
            }.padding(.horizontal, 40).padding(.vertical, wide ? 28 : 18)
        }
    }
    private func copy() { AgentsCopy.told(); Copied.show($copied) }
    private func heading(_ t: String) -> some View { Text(t).font(.system(size: 17, weight: .medium)).accessibilityAddTraits(.isHeader) }
    private func list(_ t: String, _ all: [String]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(t).frame(minHeight: 30)
            ForEach(Array(all.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(i + 1)").foregroundStyle(p.quiet).monospacedDigit(); Text(s).fixedSize(horizontal: false, vertical: true) }.font(.system(size: 14.5)).accessibilityElement(children: .combine)
            }
        }.padding(.top, 20)
    }
    static func marked(_ s: String) -> AttributedString { (try? AttributedString(markdown: s.replacingOccurrences(of: " GB", with: "\u{00A0}GB"))) ?? AttributedString(s) }
}
/// "Copied" says what just happened, so it goes back to the button's own words after a moment.
@MainActor enum Copied { static func show(_ on: Binding<Bool>) { on.wrappedValue = true; DispatchQueue.main.asyncAfter(deadline: .now() + 3) { on.wrappedValue = false } } }
@MainActor enum AgentsCopy { static func told() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(AgentPrompt.text, forType: .string) } }
