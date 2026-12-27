import SwiftUI
import TheGuardCore

/// A row for each agent, with its line on a line of time: thickness is memory, position is when, and felt means it isn't going yet.
struct AgentTurns: View {
    let state: AgentsState, total: Int, size: CGSize, deeds: AgentDeeds
    @Binding var picked: UInt32?
    @State private var model = LineModel()
    @State private var over: UInt32?
    @State private var every = false
    @State private var seen = true
    @State private var copied = false
    @State private var last: CGPoint?
    @FocusState private var focus: UInt32?
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still

    private var name: CGFloat { size.width >= 1000 ? 300 : 256 }
    private var left: CGFloat { 40 + name + 112 }                          // where time starts
    private var width: CGFloat { max(120, size.width - 108 - left) }
    private var decisions: [AgentDecision] { state.decisions.sorted { $0.date > $1.date } }

    var body: some View {
        let turns = Array(state.turns.prefix(200))
        VStack(alignment: .leading, spacing: 0) {
            if !state.sharing { off } else if turns.isEmpty { empty } else {
                let airy: CGFloat = size.height > 560 ? 12 : 0, foot = every ? size.height * 0.5 : 122, open = max(112, size.height - 16 - 34 - airy - foot)
                let row = min(72, max(56, open / CGFloat(max(1, turns.count)))), tall = row * CGFloat(turns.count), axis = TurnAxis(turns)
                ScrollView(.vertical, showsIndicators: tall > open) { rows(turns, row, axis).frame(height: tall) }.frame(height: min(tall, open)).padding(.top, 16)
                ZStack(alignment: .topLeading) { ForEach(axis.marks, id: \.minute) { m in Text(m.text).fixedSize().offset(x: left + width * CGFloat(m.minute) / CGFloat(axis.minutes)) } }
                    .font(.system(size: 12)).foregroundStyle(p.quiet).padding(.top, 6).frame(height: 34 + airy, alignment: .top).accessibilityHidden(true)
            }
            if let t = turns.first(where: { $0.id == picked }), state.sharing { why(t) } else { record }
            Spacer(minLength: 0)
        }
        .whenSeen { seen = $0 }
        .onChange(of: state.turns.map(\.id)) { _, ids in if let x = picked, !ids.contains(x) { picked = nil } }
    }

    private func rows(_ turns: [AgentTurn], _ row: CGFloat, _ axis: TurnAxis) -> some View {
        VStack(spacing: 0) { ForEach(turns) { t in
            let on = picked == t.id, lit = over == t.id || focus == t.id
            face(t, on: on, lit: lit, row)
            .focusable().focused($focus, equals: t.id).focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in pick(t); return .handled }
            .onKeyPress(.downArrow) { step(turns, t, 1) }.onKeyPress(.upArrow) { step(turns, t, -1) }
            .onKeyPress(.escape) { if picked == nil { return .ignored }; picked = nil; return .handled }
            .onTapGesture { pick(t) }.onHover { over = $0 ? t.id : over == t.id ? nil : over }
            .contextMenu { menu(t) }
            .accessibilityElement(children: .ignore).accessibilityLabel(AgentWords.spoken(t)).accessibilityHint("Says why").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick(t) }
            .accessibilityActions { ForEach(AgentWords.choices(t).filter(\.enabled), id: \.title) { c in Button(c.title) { take(c, t) } } }
        } }
        .overlay { LineField(lines: lines(turns, row, axis), model: model, visible: seen) }
        .onContinuousHover { hover($0, lines(turns, row, axis)) }
    }
    /// What a row looks like. What it does is above.
    private func face(_ t: AgentTurn, on: Bool, lit: Bool, _ row: CGFloat) -> some View {
        let b = AgentWords.bid(t), small: Color = on || lit ? p.ink : p.quiet, wash: Double = on ? 1 : lit ? 0.6 : 0
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AgentWords.name(t.agent)).font(.system(size: 15, weight: .medium))
                Text(AgentWords.ours(AgentWords.doing(t))).font(.system(size: 13)).foregroundStyle(small)
            }.lineLimit(1).frame(width: name, alignment: .leading)
            Text(AgentWords.size(t.mb)).font(.system(size: 14)).monospacedDigit().lineLimit(1).frame(width: 90, alignment: .trailing)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) { Text(b.0).font(.system(size: 14)).monospacedDigit(); Text(b.1).font(.system(size: 12)).foregroundStyle(small) }.lineLimit(1).frame(width: 78, alignment: .trailing)
        }
        .padding(.horizontal, 14).frame(height: row - 6).frame(maxWidth: .infinity).clipped()
        .background(p.wash.opacity(wash), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.ink, lineWidth: focus == t.id ? 2 : 0))
        .padding(.vertical, 3).padding(.horizontal, 26).contentShape(Rectangle())
    }
    private func hover(_ h: HoverPhase, _ all: [LineSpec]) {
        guard case .active(let q) = h else { last = nil; return }
        if let o = last, !still, q.x > left, q.x < left + width { for l in all where !l.felt && (o.y - l.from.y) * (q.y - l.from.y) < 0 && q.x > l.from.x && q.x < l.to.x { LineField.touch(model, l.id, at: (q.x - l.from.x) / max(1, l.to.x - l.from.x)) } }
        last = q
    }
    private func lines(_ turns: [AgentTurn], _ row: CGFloat, _ axis: TurnAxis) -> [LineSpec] {
        turns.enumerated().map { i, t in
            let y = row * (CGFloat(i) + 0.5), s = axis.span(t), stopped = t.state != .running, w = min(row * 0.36, max(1.4, Lines.width(gb: Double(t.mb) / 1024, total: Double(total) / 1024)))
            let a = left + width * s.from + w / 2 + (stopped ? 5 : 0), b = max(a + 8, left + width * s.to - w / 2)
            return LineSpec(id: "turn \(t.id)", from: CGPoint(x: a, y: y), to: CGPoint(x: b, y: y), width: w, color: stopped ? p.line : p.strong, swing: stopped ? 0 : Lines.swing(load: t.load ?? 4),
                            felt: stopped, feltAt: 0, feltColor: p.felt, feltSize: CGSize(width: 9, height: w + 14))
        }
    }
    private func pick(_ t: AgentTurn) {
        picked = picked == t.id ? nil : t.id; every = false
        if picked != nil { AccessibilityNotification.Announcement(AgentWords.because(t)).post() }
    }
    private func step(_ all: [AgentTurn], _ t: AgentTurn, _ n: Int) -> KeyPress.Result { guard let i = all.firstIndex(where: { $0.id == t.id }), all.indices.contains(i + n) else { return .ignored }; focus = all[i + n].id; return .handled }
    private func take(_ c: AgentChoice, _ t: AgentTurn) { if let a = c.act { deeds.act(a, t) } else { deeds.resume(t) } }
    @ViewBuilder private func menu(_ t: AgentTurn) -> some View {
        ForEach(AgentWords.choices(t), id: \.title) { c in
            if c.act == .neverBid { Divider() }
            Button(c.title, role: c.act == .neverBid && t.mayBid ? .destructive : nil) { take(c, t) }.disabled(!c.enabled)
        }
    }

    /// Why this one is running or waiting, and the same choices as on right-click.
    private func why(_ t: AgentTurn) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AgentWords.ours(AgentWords.isolated(AgentWords.name(t.agent)) + ": " + AgentWords.because(t))).font(.system(size: 14)).lineLimit(2).help(AgentWords.because(t))
            Text(AgentWords.about(t)).font(.system(size: 13)).foregroundStyle(p.quiet).lineLimit(1).help(AgentWords.about(t))
            HStack(spacing: 6) { ForEach(AgentWords.choices(t).filter(\.enabled), id: \.title) { c in Button(c.title) { take(c, t) }.buttonStyle(PillButton()).tabbed { take(c, t) } } }.padding(.top, 2)
        }.padding(.horizontal, 40).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var record: some View {
        let all = decisions, today = all.allSatisfy { Calendar.current.isDateInToday($0.date) }
        if !all.isEmpty {
            HStack(alignment: .top, spacing: 16) {
                if every { ScrollView { list(all, today, 2).padding(.bottom, 12) } } else { list(Array(all.prefix(4)), today, 1) }
                if all.count > 4 { Button(every ? "Show fewer" : "Show all \(all.count)") { every.toggle() }.buttonStyle(PlainWords()).tabbed { every.toggle() }.fixedSize().padding(.top, -7) }
            }.padding(.leading, 40).padding(.trailing, 32)
        }
    }
    private func list(_ all: [AgentDecision], _ today: Bool, _ most: Int) -> some View {
        LazyVStack(alignment: .leading, spacing: 7) { ForEach(all) { d in
            let s = AgentWords.ours(AgentWords.plain(d.text, 240))
            HStack(alignment: .firstTextBaseline, spacing: 16) { Text(Self.time(d.date, today)).foregroundStyle(p.quiet).monospacedDigit().lineLimit(1).frame(width: today ? 64 : 100, alignment: .leading); Text(s).lineLimit(most).help(s) }.accessibilityElement(children: .combine)
        } }.font(.system(size: 14))
    }
    static func time(_ d: Date, _ today: Bool) -> String { d.formatted(today ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()) }

    private var off: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("With sharing on, an agent asks before heavy work, waits when there’s no room, and gives way when memory runs short.").font(.system(size: 15)).lineSpacing(3).frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button("Let agents share", action: deeds.share).buttonStyle(PillButton(prominent: true)).tabbed(deeds.share)
        }.padding(.horizontal, 40).padding(.top, 36).padding(.bottom, 36)
    }
    private var empty: some View {
        let copy = { AgentsCopy.told(); copied = true }
        return VStack(alignment: .leading, spacing: 14) {
            Text("No agent has claimed anything yet. When one starts heavy work, its line appears here.").font(.system(size: 15)).lineSpacing(3).frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Text("Agents connected to TheGuard already know how to ask. For any other, copy this and paste it into its instructions.").font(.system(size: 14)).foregroundStyle(p.quiet).lineSpacing(3).frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button(copied ? "Copied" : "Copy what agents are told", action: copy).buttonStyle(PillButton()).tabbed(copy)
        }.padding(.horizontal, 40).padding(.top, 36).padding(.bottom, 36)
    }
}
