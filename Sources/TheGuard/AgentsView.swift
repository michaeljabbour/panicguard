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

/// The console's Agents tab: turns, signals and the rubric.
struct AgentsView: View {
    enum Page: String { case turns = "Turns", signals = "Signals", rubric = "Rubric" }
    @ObservedObject var watch: Watch
    @State var page = Page.turns
    @State var explaining = false
    @State var picked: UInt32?
    var deeds: AgentDeeds?, totalMB: Int?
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
                    if page == .turns { Button("How turns work") { explaining = true }.buttonStyle(PlainWords()).tabbed { explaining = true } }
                    Segments(options: pages.map { ($0, $0.rawValue) }, picked: $page, label: "Agents").focusable()
                        .onKeyPress(.leftArrow) { move(-1) }.onKeyPress(.rightArrow) { move(1) }.fixedSize()
                }
            }.padding(.horizontal, 40).padding(.top, 26)
            GeometryReader { g in
                if explaining { TakingTurns(size: g.size) } else {
                    switch page {
                    case .turns: AgentTurns(state: s, total: total, size: g.size, deeds: d, picked: $picked)
                    case .signals: AgentSignals(state: s, total: total, size: g.size, deeds: d)
                    case .rubric: AgentRubric(state: s, size: g.size, deeds: d)
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private let pages = [Page.turns, .signals, .rubric]
    private func move(_ n: Int) -> KeyPress.Result { let i = pages.firstIndex(of: page)! + n; guard pages.indices.contains(i) else { return .ignored }; page = pages[i]; return .handled }
    private func title(_ s: AgentsState) -> String { explaining ? "Taking turns" : page == .turns ? AgentWords.room(s) : page == .signals ? AgentWords.lookAt(AgentWords.shown(s).signals.count) : "What counts as trouble" }
    private func note(_ s: AgentsState) -> String {
        explaining ? "How agents share the memory, and what gives way when it runs short." : page == .turns ? AgentWords.kept(s) : page == .signals ? "TheGuard measures all of this itself. What an agent says never changes the result." : "Pick a limit and move it. TheGuard tries the change on your last seven days before using it."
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
/// Tells whether any of the window can be seen, so lines stop when it is covered, hidden or put away.
private struct SeenReader: NSViewRepresentable {
    let tell: (Bool) -> Void
    final class Reader: NSView {
        var tell: (Bool) -> Void = { _ in }, watching: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            if let o = watching { NotificationCenter.default.removeObserver(o); watching = nil }
            guard let w = window else { return }
            watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self, weak w] _ in MainActor.assumeIsolated { self?.tell(w?.occlusionState.contains(.visible) == true) } }
        }
        deinit { if let o = watching { NotificationCenter.default.removeObserver(o) } }
    }
    func makeNSView(context: Context) -> Reader { let r = Reader(); r.tell = tell; return r }
    func updateNSView(_ r: Reader, context: Context) { r.tell = tell }
}
extension View {
    func whenSeen(_ tell: @escaping (Bool) -> Void) -> some View { background(SeenReader(tell: tell).accessibilityHidden(true)) }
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
    private func copy() { AgentsCopy.told(); copied = true }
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
@MainActor enum AgentsCopy { static func told() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(AgentPrompt.text, forType: .string) } }
