import SwiftUI
import TheGuardCore

/// The few things worth a look, each with a small drawing of what was measured and the agent's own words beside it.
struct AgentSignals: View {
    let state: AgentsState, total: Int, size: CGSize, deeds: AgentDeeds
    @State private var model = LineModel()
    @State private var seen = true
    @State private var answers: [String: Bool] = [:]
    @Environment(\.palette) private var p

    var body: some View {
        let s = AgentWords.shown(state), n = CGFloat(max(1, s.signals.count)), wide = size.width >= 1000, text: CGFloat = wide ? 330 : 262, draw: CGFloat = wide ? 270 : 210, gap: CGFloat = wide ? 36 : 26
        let row = min(148, max(116, (size.height - 24 - 60) / n)), rest = AgentWords.rest(more: s.more, settled: state.settled), said = s.signals.filter { answer($0) != nil }.count
        ScrollView(.vertical, showsIndicators: row * n + 84 > size.height) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) { ForEach(s.signals) { g in
                    let pic = AgentWords.picture(g)
                    HStack(spacing: gap) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(AgentWords.ours(AgentWords.plain(g.title, 80))).font(.system(size: 18, weight: .medium)).lineLimit(2).minimumScaleFactor(0.85).help(AgentWords.plain(g.title))
                            Text(AgentWords.ours(AgentWords.plain(g.outcome, 160))).font(.system(size: 14)).lineLimit(2).help(AgentWords.plain(g.outcome, 280))
                            Text(AgentTurns.time(g.date, Calendar.current.isDateInToday(g.date)) + (held(g) ? ", on hold now" : "")).font(.system(size: 13)).foregroundStyle(p.quiet).lineLimit(1)
                        }.frame(width: text, alignment: .leading).accessibilityElement(children: .combine)
                        HStack(alignment: .firstTextBaseline) { Text(pic.left); Spacer(minLength: 8); Text(pic.right).layoutPriority(1) }.font(.system(size: 13)).foregroundStyle(p.quiet).lineLimit(1)
                            .frame(width: draw).padding(.top, 70).accessibilityElement(children: .combine)
                        VStack(alignment: .leading, spacing: 12) {
                            if g.signal != "rules" || g.says != nil { Text(AgentWords.says(g.says)).font(.system(size: 14)).foregroundStyle(p.quiet).lineLimit(3).help(AgentWords.says(g.says)) }
                            HStack(spacing: 6) { vote(g, true, "Worth telling me"); vote(g, false, "Not worth it") }.fixedSize()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: row).clipped()
                } }
                .overlay { LineField(lines: s.signals.enumerated().flatMap { i, g in lines(g, CGPoint(x: text + gap, y: row * (CGFloat(i) + 0.5) - 43), draw) }, model: model, visible: seen) }
                if s.signals.isEmpty { Text("No agent has done anything you need to know about. If one uses more than it claimed or stops answering, it shows up here.").font(.system(size: 15)).lineSpacing(3).frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
                Text([rest, said > 0 ? AgentWords.answered(said) : ""].filter { !$0.isEmpty }.joined(separator: " ")).font(.system(size: 14)).lineSpacing(3).foregroundStyle(s.signals.isEmpty ? p.quiet : p.ink).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 40).padding(.top, 24).padding(.bottom, 12)
        }.whenSeen { seen = $0 }
    }
    private func held(_ g: SignalNote) -> Bool { g.step == .hold && state.turns.contains { $0.agent == g.agent && $0.state == .held } }
    private func answer(_ g: SignalNote) -> Bool? { answers[g.id] ?? g.worth }
    private func vote(_ g: SignalNote, _ yes: Bool, _ t: String) -> some View {
        let on = answer(g) == yes, press = { answers[g.id] = yes; deeds.judged(g, yes) }
        return Button(action: press) { HStack(spacing: 5) { if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityHidden(true) }; Text(t) } }
            .buttonStyle(PillButton()).background(on ? p.wash : .clear, in: RoundedRectangle(cornerRadius: 8)).tabbed(press).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The drawing, in a box `w` wide and 66 tall whose top left is `o`.
    private func lines(_ g: SignalNote, _ o: CGPoint, _ w: CGFloat) -> [LineSpec] {
        let hot = g.step == .hold ? p.veryHeavy : p.heavy, gb = Double(g.usedMB ?? Int(min(1e6, max(0, g.measured.flatMap { $0.isFinite ? $0 : nil } ?? 1)) * 1024)) / 1024, all = Double(total) / 1024
        func thick(_ x: Double) -> Double { min(16, max(1.4, Lines.width(gb: x, total: all))) }
        func l(_ k: String, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ t: Double, _ c: Color, _ swing: Double = 0, felt: Bool = false, at: Double = 0.88) -> LineSpec {
            LineSpec(id: g.id + " " + k, from: CGPoint(x: o.x + 5 + x0 * (w - 10), y: o.y + y0), to: CGPoint(x: o.x + 5 + x1 * (w - 10), y: o.y + y1), width: t, color: c, swing: swing, felt: felt, feltAt: at, feltColor: p.felt, feltSize: CGSize(width: 9, height: t + 14))
        }
        let stop = g.step == .hold
        switch AgentWords.picture(g).shape {
        case .over: return [l("claimed", 0, 18, 1, 18, thick(Double(g.claimedMB ?? 0) / 1024), p.line), l("used", 0, 46, 1, 46, thick(gb), hot, stop ? 0 : 2.4, felt: stop)]
        case .unclaimed: return [l("claimed", 0, 18, 0.04, 18, 1.4, p.line), l("used", 0, 46, 1, 46, thick(gb), hot, stop ? 0 : 2.4, felt: stop)]
        case .helper: return [l("agent", 0, 34, 0.55, 18, 2.4, p.strong, 1.6), l("helper", 0.44, 34, 1, 54, thick(gb), hot, stop ? 0 : 3, felt: stop)]
        case .late: return [l("answered", 0, 36, 0.4, 36, 2.8, p.strong, 1.6), l("silence", 0.46, 36, 1, 36, 1.4, hot)]
        case .again(let n): return [l("no", 0, 36, 0.12, 36, 2.4, p.line, felt: true, at: 1)] + (0..<n).map { i in let x = 0.2 + 0.8 * CGFloat(i) / CGFloat(n); return l("ask \(i)", x, 36, x + 0.5 / CGFloat(n), 36, 2.8, hot) }
        case .pieces(let n): return [l("job", 0, 20, 1, 20, 4, p.line)] + (0..<n).map { i in let x = CGFloat(i) / CGFloat(n); return l("piece \(i)", x, 46, x + 0.5 / CGFloat(n), 46, 3, hot) }
        case .undone: return [l("resumed", 0, 20, 1, 20, 2.6, p.strong, 2), l("paused", 0, 46, 1, 46, 2.6, hot, felt: true, at: 0.7)]
        case .changed: return [l("before", 0, 26, 0.46, 26, 3, p.strong), l("after", 0.54, 44, 1, 44, 3, p.veryHeavy)]
        case .unseen: return (0..<9).map { i in let x = CGFloat(i) / 9; return l("gap \(i)", x, 36, x + 0.035, 36, 2.4, i < 3 ? p.strong : hot) }
        case .plain: return [l("line", 0, 36, 1, 36, thick(gb), hot, stop ? 0 : 2, felt: stop)]
        }
    }
}
