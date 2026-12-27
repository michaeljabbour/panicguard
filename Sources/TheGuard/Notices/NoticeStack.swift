import SwiftUI
import TheGuardCore

/// What the panel shows: the open notice, the rest as lines, and Earlier today when someone asked for it.
struct AlertStack: View {
    @ObservedObject var watch: Watch
    var opaque = false                    // a picture: no clocks
    @State var all = false
    @Environment(\.accessibilityReduceMotion) private var still
    static let lines = 3

    var body: some View {
        let board = watch.board, waiting = Array(board.dropFirst()), shown = all ? waiting : Array(waiting.prefix(Self.lines)), more = waiting.count - shown.count
        VStack(alignment: .leading, spacing: 0) {
            if let open = board.first {
                // Around the card, not in it, so a change of card doesn't lose the pointer.
                ZStack { AlertCard(watch: watch, item: open, opaque: opaque).id(open.id).transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }.onHover { watch.point($0) }
            }
            if !shown.isEmpty { rows(shown).padding(.top, 8) }
            if more > 0 { Button("\(more) more") { all = true }.buttonStyle(MoreButton()).tabbed { all = true }.padding(.top, 6).accessibilityLabel("Show \(more) more waiting") }
            if watch.earlier { EarlierCard(events: watch.earlierToday) { watch.earlier = false }.padding(.top, board.isEmpty ? 0 : 12) }
        }
        .padding(16).fixedSize()
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: board.map(\.id))
        .onChange(of: waiting.count) { _, n in if n <= Self.lines { all = false } }
    }
    @ViewBuilder private func rows(_ l: [AlertItem]) -> some View {
        let r = VStack(spacing: 6) { ForEach(l) { a in NoticeRow(item: a) { watch.bring(a.id) }.transition(.opacity) } }
        if l.count > 6 { ScrollView { r }.frame(width: 390, height: 300) } else { r }
    }
}

/// A notice that waits, on one line. A click brings it up.
struct NoticeRow: View {
    let item: AlertItem, bring: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button(action: bring) { Line(item: item) }.buttonStyle(Press()).tabbed(bring).finished(critical: item.urgent).clipShape(RoundedRectangle(cornerRadius: 12))
            .offset(x: over && !still ? -4 : 0).animation(still ? nil : .easeOut(duration: 0.18), value: over).onHover { over = $0 }
            .accessibilityHint("Brings it up")
    }
    private struct Press: ButtonStyle {
        @Environment(\.isFocused) private var focused
        @Environment(\.palette) private var p
        func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.65 : 1).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(p.ink, lineWidth: focused ? 2 : 0)).contentShape(Rectangle()) }
    }
    private struct Line: View {
        let item: AlertItem
        @Environment(\.palette) private var p
        var body: some View {
            HStack(spacing: 12) {
                glyph.frame(width: 26, height: 12).accessibilityHidden(true)
                Text(item.message.title).font(.system(size: 13)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                TimelineView(.periodic(from: item.at, by: 30)) { t in Text(Self.ago(t.date.timeIntervalSince(item.at))).font(.system(size: 12)).foregroundStyle(p.quiet) }
            }.padding(.leading, 20).padding(.trailing, 16).frame(width: 390, height: 44)
        }
        static func ago(_ s: Double) -> String { let m = Int(s / 60); return m < 1 ? "now" : m < 60 ? "\(m) min" : "\(m / 60) hr" }
        /// The card's line, small: broken after a crash, moving while something still goes on, straight for news.
        private var glyph: some View {
            var wave = false, hot = false, broken = false
            switch item.kind { case .critical, .paused, .ask: wave = true; case .filling, .warning: wave = true; hot = true; case .capture: hot = true; case .crash: broken = true; default: break }
            let width: CGFloat = item.urgent ? 4 : hot ? 3 : 1.6, color = item.urgent ? p.veryHeavy : hot ? p.heavy : p.strong
            return Path { g in
                g.move(to: CGPoint(x: 2, y: 6))
                if wave {
                    g.addCurve(to: CGPoint(x: 13, y: 6), control1: CGPoint(x: 5.6, y: 0), control2: CGPoint(x: 9.3, y: 0))
                    g.addCurve(to: CGPoint(x: 24, y: 6), control1: CGPoint(x: 16.7, y: 12), control2: CGPoint(x: 20.4, y: 12))
                } else if broken { g.addLine(to: CGPoint(x: 10, y: 6)); g.move(to: CGPoint(x: 16, y: 8)); g.addLine(to: CGPoint(x: 24, y: 6)) }
                else { g.addLine(to: CGPoint(x: 24, y: 6)) }
            }.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }
}

/// On a ground of its own, because what is behind it could be any colour.
private struct MoreButton: ButtonStyle {
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).padding(.horizontal, 20).frame(height: 32).finished().clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary, lineWidth: focused ? 2 : 0)).opacity(c.isPressed ? 0.65 : 1).contentShape(Rectangle())
    }
}

/// Everything said since midnight, in the words it was said in.
struct EarlierCard: View {
    let events: [Event], close: () -> Void
    var body: some View { Inside(events: events, close: close).frame(width: 390).finished().clipShape(RoundedRectangle(cornerRadius: 14)) }
    private struct Inside: View {
        let events: [Event], close: () -> Void
        @Environment(\.palette) private var p
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Earlier today").font(.system(size: 16, weight: .medium)).accessibilityAddTraits(.isHeader); Spacer()
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(QuietButton(quiet: true)).keyboardShortcut(.cancelAction).accessibilityLabel("Close Earlier today")
                }
                if events.isEmpty { Text("Nothing yet.").font(.system(size: 13.5)).foregroundStyle(p.quiet).padding(.bottom, 4) }
                else if events.count > 8 { ScrollView { list }.frame(height: 296) } else { list }
            }.padding(.leading, 20).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 12)
        }
        private var list: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(events) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(e.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(p.quiet).monospacedDigit().frame(width: 74, alignment: .leading)
                        Text(e.text).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.system(size: 13.5)).padding(.vertical, 8).frame(minHeight: 37).accessibilityElement(children: .combine)
                }
            }.padding(.trailing, 8)
        }
    }
}
