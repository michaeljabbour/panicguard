import SwiftUI
import TheGuardCore

/// What counts as trouble. Pick a limit, move it, and see how it would have done this week before it is used.
struct AgentRubric: View {
    let state: AgentsState, size: CGSize, deeds: AgentDeeds
    @State var draft: Rubric?
    @State var cell = Cell(id: "over", limit: .less)
    @State var trial: Trial?
    @State private var refused: [String] = []
    @State private var hover: Cell?
    @FocusState private var grid: Bool
    @Environment(\.palette) private var p
    struct Cell: Hashable { var id: String, limit: AgentWords.Limit }

    var body: some View {
        if let now = state.rubric, !now.signals.isEmpty { table(now, draft ?? now) } else {
            Text("The limits haven’t been read yet. They appear here as soon as they are.").font(.system(size: 15)).padding(.horizontal, 40).padding(.top, 36)
        }
    }
    private func shown(_ t: String, on: Bool, _ moved: Bool, _ back: Color, _ high: CGFloat) -> some View {
        let box = RoundedRectangle(cornerRadius: 8), weight: Font.Weight = on ? .semibold : .regular, edge: CGFloat = on && grid ? 2 : 0
        return Text(t).font(.system(size: 15, weight: weight)).underline(moved).monospacedDigit().lineLimit(1).frame(width: 78, height: high).background(back, in: box).overlay(box.strokeBorder(p.ink, lineWidth: edge))
    }
    private func figure(_ g: RubricSignal, _ l: AgentWords.Limit, _ now: Rubric, _ new: Rubric, on: Bool, _ row: CGFloat, _ col: CGFloat) -> some View {
        let c = Cell(id: g.id, limit: l), x = g[keyPath: l.path], moved = now.signals.first { $0.id == g.id }.map { $0[keyPath: l.path] != x } ?? true
        let back: Color = on ? p.wash : hover == c ? p.wash.opacity(0.5) : .clear, traits: AccessibilityTraits = on ? [.isButton, .isSelected] : .isButton
        return shown(AgentWords.limit(g, x), on: on, moved, back, min(32, row - 4))
            .frame(width: col, height: row).contentShape(Rectangle()).onTapGesture { cell = c }.onHover { hover = $0 ? c : hover == c ? nil : hover }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(AgentWords.plain(g.asks)) \(l.title)").accessibilityValue(AgentWords.limit(g, x)).accessibilityAddTraits(traits)
            .accessibilityAction { cell = c }.accessibilityAdjustableAction { d in cell = c; nudge(new, g, l, d == .increment ? 1 : -1) }
    }
    private func table(_ now: Rubric, _ new: Rubric) -> some View {
        let row = min(46, max(34, (size.height - 14 - 22 - 96) / CGFloat(new.signals.count))), col: CGFloat = size.width >= 1000 ? 118 : 100, s = new.signals.first { $0.id == cell.id } ?? new.signals[0]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) { Spacer(); ForEach(AgentWords.Limit.allCases, id: \.self) { Text($0.title).frame(width: col) } }.font(.system(size: 13)).foregroundStyle(p.quiet).frame(height: 22).accessibilityHidden(true)
            ScrollView(.vertical, showsIndicators: false) { VStack(spacing: 0) { ForEach(new.signals) { g in
                HStack(spacing: 0) {
                    Text(AgentWords.plain(g.asks, 90)).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8).help(AgentWords.plain(g.asks))
                    Spacer(minLength: 8)
                    ForEach(AgentWords.Limit.allCases, id: \.self) { l in figure(g, l, now, new, on: s.id == g.id && cell.limit == l, row, col) }
                }.frame(height: row)
            } } }
            // One stop for the keyboard. Arrows move between limits, plus and minus move the limit itself.
            .focusable().focused($grid).focusEffectDisabled()
            .onKeyPress(.leftArrow) { go(new, 0, -1) }.onKeyPress(.rightArrow) { go(new, 0, 1) }.onKeyPress(.upArrow) { go(new, -1, 0) }.onKeyPress(.downArrow) { go(new, 1, 0) }
            .onKeyPress(characters: CharacterSet(charactersIn: "+=-")) { k in nudge(new, s, cell.limit, k.characters == "-" ? -1 : 1); return .handled }
            .frame(maxHeight: row * CGFloat(new.signals.count))
            editor(now, new, s)
        }
        .padding(.horizontal, 40).padding(.top, 14)
        .onChange(of: now) { _, _ in draft = nil; trial = nil; refused = [] }
        // Trying a change reads a week, so it waits until the slider rests.
        .task(id: draft) { guard let d = draft else { trial = nil; return }; try? await Task.sleep(for: .milliseconds(90)); if !Task.isCancelled { trial = deeds.trial(d) } }
    }
    private func editor(_ now: Rubric, _ new: Rubric, _ s: RubricSignal) -> some View {
        let changed = now.signals != new.signals, v = changed && trial == nil ? nil : AgentWords.verdict(old: now, new: new, week: state.week, trial: trial ?? state.week)
        let text = !refused.isEmpty ? AgentWords.refusal(refused) : v?.text ?? "Trying it on this week…", no = !refused.isEmpty || v?.refused == true, r = AgentWords.range(s, cell.limit), title = AgentWords.editing(s, cell.limit), ready = changed && v != nil && !no
        let use = { guard ready else { return }; var n = new; n.version = now.version + 1; refused = deeds.propose(n); if refused.isEmpty { draft = nil } }, undo = { draft = nil; refused = [] }
        return HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14)).lineLimit(1).minimumScaleFactor(0.75).help(title)
                LimitSlider(value: s[keyPath: cell.limit.path], range: r, label: title, shown: AgentWords.limit(s, s[keyPath: cell.limit.path])) { set(new, s, cell.limit, $0) }.frame(width: 260, height: 26)
            }.frame(width: size.width >= 1000 ? 380 : 300, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if no { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).accessibilityHidden(true) } else if ready { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).accessibilityHidden(true) }
                Text(text).font(.system(size: 14)).lineSpacing(2).lineLimit(4).minimumScaleFactor(0.85).help(text)
            }.foregroundStyle(no ? p.heavy : p.ink).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
            HStack(spacing: 6) {
                if changed { Button("Undo", action: undo).buttonStyle(PillButton()).tabbed(undo) }
                if ready { Button("Use version \(now.version + 1)", action: use).buttonStyle(PillButton(prominent: true)).tabbed(use) } else { Text("Version \(now.version)").font(.system(size: 13, weight: .medium)).padding(.horizontal, 13).frame(height: 30).background(p.wash, in: RoundedRectangle(cornerRadius: 8)) }
            }.fixedSize()
        }.frame(height: 82).padding(.top, 8)
    }
    private func set(_ r: Rubric, _ s: RubricSignal, _ l: AgentWords.Limit, _ x: Double) {
        guard let i = r.signals.firstIndex(where: { $0.id == s.id }) else { return }; let v = AgentWords.snap(x, AgentWords.range(s, l)); guard v != s[keyPath: l.path] else { return }
        var n = r; n.signals[i][keyPath: l.path] = v; refused = []; draft = n.signals == state.rubric?.signals ? nil : n
    }
    private func nudge(_ r: Rubric, _ s: RubricSignal, _ l: AgentWords.Limit, _ n: Double) { set(r, s, l, s[keyPath: l.path] + n * AgentWords.range(s, l).step) }
    private func go(_ r: Rubric, _ down: Int, _ across: Int) -> KeyPress.Result {
        let all = AgentWords.Limit.allCases, i = (r.signals.firstIndex { $0.id == cell.id } ?? 0) + down, j = all.firstIndex(of: cell.limit)! + across
        guard r.signals.indices.contains(i), all.indices.contains(j) else { return .ignored }; cell = Cell(id: r.signals[i].id, limit: all[j]); return .handled
    }
}

/// A slider drawn as a line, like everything else here. Arrow keys and VoiceOver move it one stop at a time.
struct LimitSlider: View {
    let value: Double, range: (from: Double, to: Double, step: Double), label: String, shown: String, set: (Double) -> Void
    @FocusState private var focused: Bool
    @Environment(\.palette) private var p
    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width - 16), x = CGFloat((value - range.from) / max(0.0001, range.to - range.from)) * w
            ZStack(alignment: .leading) {
                Capsule().fill(p.line).frame(height: 3); Capsule().fill(p.ink).frame(width: x + 8, height: 3)
                Circle().fill(p.ink).frame(width: 16, height: 16).overlay(Circle().strokeBorder(p.ink, lineWidth: 2).padding(-4).opacity(focused ? 1 : 0)).offset(x: x)
            }.frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { set(range.from + Double(($0.location.x - 8) / w) * (range.to - range.from)) })
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in set(value - range.step); return .handled }.onKeyPress(keys: [.rightArrow, .upArrow]) { _ in set(value + range.step); return .handled }
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(shown).accessibilityAdjustableAction { set(value + ($0 == .increment ? 1 : -1) * range.step) }
    }
}
