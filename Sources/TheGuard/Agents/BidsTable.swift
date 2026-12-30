import SwiftUI
import TheGuardCore

/// Agents around a table, with this Mac's memory as the stakes. Every chip, bid and price is what the engine has written down.
/// Points are chips, ten to a chip. The strings are the same as everywhere else: thickness is memory, movement is work, and felt means it isn't going yet.
/// The same page is in `portable/src/ui/table.rs`.
struct BidsTable: View {
    let state: AgentsState, total: Int, size: CGSize, deeds: AgentDeeds
    @Binding var picked: UInt32?
    @State private var motion: Motion
    @State private var model = LineModel()
    @State private var seen = true
    @State private var over: UInt64?
    @State private var tick = 0
    @State private var copied = false
    @State private var last: CGPoint?
    @FocusState private var focus: UInt64?
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("movement") private var movement = true

    /// What has just happened, and how the memory was divided before it did. It belongs to the picture, so changing it asks for no new one.
    private final class Motion {
        var news: BidNews, from: [String: Double] = [:], shown: [String: Double] = [:], at = Date.distantPast
        init(_ n: BidNews) { news = n }
        func see(_ s: AgentsState, _ now: Date) { if news.see(s.turns, at: now) { from = shown; at = now } }
        func share(_ k: String, _ to: Double, _ now: Date, moving: Bool) -> Double {
            let e = moving ? BidTable.eased(now.timeIntervalSince(at), BidTable.push) : 1, a = from[k] ?? (from.isEmpty ? to : 0), v = a + (to - a) * e; shown[k] = v; return v
        }
    }
    init(state: AgentsState, total: Int, size: CGSize, deeds: AgentDeeds, picked: Binding<UInt32?>, news: BidNews = BidNews()) {
        self.state = state; self.total = total; self.size = size; self.deeds = deeds; _picked = picked; _motion = State(initialValue: Motion(news))
    }

    var body: some View {
        let _ = tick, _ = motion.see(state, Date()), moving = movement && !reduce, busy = moving && seen && Date().timeIntervalSince(motion.at) < BidTable.slide + 0.9
        let side = min(300, max(232, size.width * 0.25)), table = CGSize(width: size.width - side - 84, height: max(300, size.height - 40))
        HStack(alignment: .top, spacing: 28) {
            // Frames only while something changes hands. The rest of the time only the strings move, as they do everywhere.
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !busy)) { _ in cloth(table, Date(), moving) }.frame(width: table.width, height: table.height)
            board.frame(width: side, height: table.height, alignment: .topLeading)
        }
        .padding(.horizontal, 28).padding(.top, 18)
        .whenSeen { seen = $0 }
        .task(id: motion.news.count) { guard motion.news.count > 0 else { return }; for s in [BidTable.slide + 1, BidTable.said - BidTable.slide - 0.9] { try? await Task.sleep(for: .seconds(s)); if Task.isCancelled { return }; tick += 1 } }
        .onChange(of: state.turns.map(\.id)) { _, ids in if let x = picked, !ids.contains(x) { picked = nil } }
    }

    // MARK: the table

    private struct Place { let seat: AgentSeat, box: CGRect, top: Bool, turns: [AgentTurn], main: AgentTurn?, flip: Bool
        /// From one claim's string to the next. Many claims move closer together, so they stay in front of their seat.
        static func gap(_ n: Int, _ w: Double) -> Double { min(34, (w - BidsTable.chip.width) / Double(max(1, n - 1))) }
        func x(_ i: Int) -> Double { box.midX + (Double(i) - Double(turns.count - 1) / 2) * Self.gap(turns.count, box.width) }
    }
    private struct Stake: Identifiable { let turn: AgentTurn, from, to, foot: CGPoint, width: Double, says, flip: Bool; var id: UInt32 { turn.id } }
    private struct Part: Identifiable { let id, name, much: String, box: CGRect; var turn: UInt32? }
    private static let chip = CGSize(width: 26, height: 5), seatHeight = 74.0

    private func bar(_ z: CGSize) -> CGRect { let h = min(104, max(54, (z.height - 2 * Self.seatHeight) * 0.27)); return CGRect(x: 28, y: (z.height - h) / 2, width: z.width - 56, height: h) }
    /// All of the memory, to scale: everyone else's, each running agent's, what is open, and what is always kept free.
    private func parts(_ z: CGSize, _ now: Date, _ moving: Bool) -> [Part] {
        let all = Double(max(1, total)), b = bar(z), run = state.sharing ? state.turns.filter { $0.state != .waiting }.prefix(24) : [], theirs = run.reduce(0) { $0 + max(0, $1.mb) }, others = max(0, total - state.keptFreeMB - state.roomMB - theirs)
        var list: [(String, String, Int, UInt32?)] = [("others", "You and your apps", others, nil)]; for t in run { list.append(("turn \(t.id)", AgentWords.name(t.agent), max(0, t.mb), t.id)) }
        list.append(("open", state.sharing ? "up for bids" : "free", state.roomMB, nil)); list.append(("house", "The house", state.keptFreeMB, nil))
        let f = list.map { motion.share($0.0, Double($0.2) / all, now, moving: moving) }, k = b.width / max(0.01, f.reduce(0, +)); var x = b.minX
        return zip(list, f).map { l, f in defer { x += f * k }; return Part(id: l.0, name: l.1, much: AgentWords.size(l.2), box: CGRect(x: x, y: b.minY, width: f * k, height: b.height), turn: l.3) }
    }
    private func places(_ z: CGSize) -> (list: [Place], more: Int) {
        let columns = min(6, max(1, Int((z.width - 24) / 178))), (seats, more) = BidTable.seats(state, most: columns * 2), up = (seats.count + 1) / 2, queue = BidTable.queue(state)
        return (seats.enumerated().map { i, s in
            let top = i % 2 == 0, wide = (z.width - 24) / Double(max(1, top ? up : seats.count - up)), w = min(250, wide) - 8, x = 12 + wide * (Double(i / 2) + 0.5) - w / 2, mine = state.turns.filter { $0.seat == s.id }, waiting = queue.filter { $0.seat == s.id }
            // The one that says its number is at the outside: on the right, or on the left near the table’s right edge.
            let first = waiting.first { $0.id == picked } ?? waiting.first, rest = mine.filter { $0.id != first?.id }, one = first.map { [$0] } ?? [], reach: Double = Double(mine.count - 1) / 2 * Place.gap(mine.count, w), flip = x + w / 2 + reach + 146 > z.width - 24, turns = flip ? one + rest : rest + one
            return Place(seat: s, box: CGRect(x: x, y: top ? 12 : z.height - 12 - Self.seatHeight, width: w, height: Self.seatHeight), top: top, turns: turns, main: mine.first { $0.id == picked } ?? first ?? mine.first, flip: flip)
        }, more)
    }
    private func win(_ id: UInt32?, _ now: Date) -> (BidNews.Win, Double)? { motion.news.won.first { $0.id == id }.map { ($0, now.timeIntervalSince($0.at)) }.flatMap { $0.1 < BidTable.said ? $0 : nil } }
    /// Where a claim's string starts and stops, and how thick it is. One that waits stops short of the memory, with its bid in front of it.
    private func string(_ t: AgentTurn, _ i: Int, _ q: Place, _ parts: [Part], _ z: CGSize, _ now: Date, _ moving: Bool) -> (from: CGPoint, to: CGPoint, foot: CGPoint, width: Double) {
        let b = bar(z), waits = t.state == .waiting, x = q.x(i), w = min(9, max(1.2, Lines.width(gb: Double(t.mb) / 1024, total: Double(total) / 1024)))
        let part = parts.first { waits ? $0.id == "open" : $0.turn == t.id }?.box ?? b, near = min(max(waits ? x : part.midX, part.minX + 8), max(part.minX + 8, part.maxX - 8))
        let from = CGPoint(x: x, y: q.top ? q.box.maxY + 5 : q.box.minY - 5), end = CGPoint(x: near, y: q.top ? b.minY - 3 : b.maxY + 3), tall = state.byBid && t.mayBid && !t.first ? Double(BidTable.chips(t.bid)) * 6 : 0
        func mix(_ a: CGPoint, _ b: CGPoint, _ e: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e) }
        let rest = !waits ? end : q.top ? CGPoint(x: x, y: end.y - 10 - w / 2 - max(22, tall)) : CGPoint(x: x, y: (from.y + end.y) / 2), foot = CGPoint(x: x, y: q.top ? end.y - 4 : rest.y - 4 - w / 2)
        guard moving else { return (from, rest, foot, w) }
        if let c = motion.news.came.first(where: { $0.id == t.id }) { let e = BidTable.eased(now.timeIntervalSince(c.at), BidTable.push); return (from, mix(from, rest, 0.08 + 0.92 * e), mix(CGPoint(x: x, y: from.y + (q.top ? 14 : -4)), foot, e), w) }
        if !waits, let n = win(t.id, now) { return (from, mix(from, rest, 0.5 + 0.5 * BidTable.eased(n.1, BidTable.push)), foot, w) }
        return (from, rest, foot, w)
    }

    private func cloth(_ z: CGSize, _ now: Date, _ moving: Bool) -> some View {
        let parts = parts(z, now, moving), (places, more) = places(z)
        let all: [Stake] = places.flatMap { q in q.turns.enumerated().map { i, t in let s = string(t, i, q, parts, z, now, moving); return Stake(turn: t, from: s.from, to: s.to, foot: s.foot, width: s.width, says: i == (q.flip ? 0 : q.turns.count - 1), flip: q.flip) } }
        let lines = all.map { s in
            let t = s.turn; return LineSpec(id: "bid \(t.id)", from: s.from, to: s.to, width: s.width, color: t.state == .running ? p.strong : p.line, swing: t.state == .running ? Lines.swing(load: t.load ?? 4) : 0,
                     felt: t.state != .running, feltAt: t.state == .waiting ? 0.5 : 0.8, feltColor: p.felt, feltSize: CGSize(width: 8, height: s.width + 14)) }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 44).fill(p.felt.opacity(0.17)).overlay(RoundedRectangle(cornerRadius: 44).strokeBorder(p.felt.opacity(0.5), lineWidth: 1.4)).overlay(RoundedRectangle(cornerRadius: 37).strokeBorder(p.felt.opacity(0.3)).padding(7)).accessibilityHidden(true)
            ForEach(parts) { q in stake(q, now, moving) }
            ForEach(places, id: \.seat.id) { q in seat(q, now, moving) }
            ForEach(all.filter { $0.turn.state == .waiting }) { s in bid(s.turn, at: s.foot, says: s.says, flip: s.flip) }
            if moving { ForEach(places, id: \.seat.id) { q in paying(q, parts, now) } }
            if places.isEmpty { empty(z) }
            if more > 0 { Text("\(more) more \(more == 1 ? "agent" : "agents") on the timeline").font(.system(size: 12)).foregroundStyle(p.quiet).position(x: z.width / 2, y: z.height + 10) }
        }
        .frame(width: z.width, height: z.height)
        .overlay { LineField(lines: lines, model: model, visible: seen) }
        .onContinuousHover { h in
            guard case .active(let q) = h else { LineField.drag(model, from: last, to: nil, []); last = nil; return }
            if !reduce { LineField.drag(model, from: last, to: q, lines.filter { !$0.felt }.map { .init($0) }) }; last = q
        }
    }
    private func stake(_ q: Part, _ now: Date, _ moving: Bool) -> some View {
        let open = q.id == "open", house = q.id == "house", w = max(0, q.box.width - 2), shape = RoundedRectangle(cornerRadius: 5), glow = moving ? win(q.turn, now).map { 1 - BidTable.eased($0.1 - BidTable.slide, 0.8) } ?? 0 : 0
        return ZStack(alignment: open ? .center : .topLeading) {
            shape.fill(house ? p.deep : open ? p.felt.opacity(0.12) : q.turn == nil ? p.wash : p.felt.opacity(0.3))
            shape.strokeBorder(open ? p.felt : house ? p.edge : .clear, lineWidth: open ? 1.6 : 1)
            if glow > 0 { shape.strokeBorder(p.heavy.opacity(glow), lineWidth: 2) }
            if open { if w > 76 { VStack(spacing: 2) { Text(q.much).font(.system(size: min(46, max(24, q.box.height * 0.44)), weight: .light)).monospacedDigit(); Text(q.name).font(.system(size: 12.5)) }.lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6) } }
            else if w > 44 { VStack(alignment: .leading, spacing: 2) { Text(house && w < 74 ? "House" : q.name).font(.system(size: 12)).foregroundStyle(p.quiet); Text(q.much).font(.system(size: w < 60 ? 11.5 : 13, weight: .medium)).monospacedDigit() }.lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, w < 60 ? 5 : 7).padding(.top, 7) }
            else if w > 17 {      // too narrow for words side by side, so they run up it
                (Text(house ? "House " : q.name + " ").foregroundStyle(p.quiet) + Text(q.much).fontWeight(.medium)).font(.system(size: 11.5)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: max(0, q.box.height - 10), height: w).rotationEffect(.degrees(-90)).frame(width: w, height: q.box.height)
            }
        }
        .frame(width: w, height: q.box.height).clipped()
        .help(house ? "\(q.much) is always kept free. No bid can touch it. Change it in Settings, under AI agents." : open ? "\(q.much) \(q.name)" : "\(q.name), \(q.much)")
        .accessibilityElement(children: .ignore).accessibilityLabel(open ? "\(q.much) \(q.name)" : "\(q.name), \(q.much)" + (house ? ", always kept free" : ""))
        .position(x: q.box.midX, y: q.box.midY)
    }

    // MARK: a seat

    private func seat(_ q: Place, _ now: Date, _ moving: Bool) -> some View {
        let t = q.main, won = win(t?.id, now), line = BidTable.line(t, q.seat, byBid: state.byBid, won: won?.0.paid), left = BidTable.left(q.seat.points, claims: q.turns.count), hot = (won?.0.paid ?? 0) > 0 && t?.state == .running
        let pushed = state.byBid ? q.turns.filter { $0.state == .waiting }.reduce(0) { $0 + $1.bid } : 0, on = t != nil && picked == t?.id, lit = t != nil && (over == q.seat.id || focus == q.seat.id), name = AgentWords.name(q.seat.agent)
        return HStack(spacing: 11) {
            Chips(points: q.seat.points - pushed, color: p.strong).frame(width: 26, height: 71, alignment: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14.5, weight: .medium))
                Text(AgentWords.ours(line)).font(.system(size: 12.5, weight: hot ? .medium : .regular)).foregroundStyle(hot ? p.heavy : p.ink)
                Text(left).font(.system(size: 12)).foregroundStyle(p.quiet).monospacedDigit()
            }.lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 11).padding(.trailing, 6).frame(width: q.box.width, height: q.box.height)
        .background(p.wash.opacity(on ? 1 : lit ? 0.6 : 0), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.ink, lineWidth: focus == q.seat.id ? 2 : 0)).contentShape(Rectangle())
        .focusable(t != nil).focused($focus, equals: q.seat.id).focusEffectDisabled()
        .onKeyPress(keys: [.return, .space]) { _ in guard let t else { return .ignored }; pick(t); return .handled }
        .onKeyPress(.escape) { if picked == nil { return .ignored }; picked = nil; return .handled }
        .onTapGesture { if let t { pick(t) } }.onHover { over = $0 ? q.seat.id : over == q.seat.id ? nil : over }
        .contextMenu { if let t { choices(t) } }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(line), \(left)").accessibilityAddTraits(t == nil ? [] : on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if let t { pick(t) } }
        .accessibilityActions { if let t { ForEach(AgentWords.choices(t).filter(\.enabled), id: \.title) { c in Button(c.title) { take(c, t) } } } }
        .position(x: q.box.midX, y: q.box.midY)
    }
    /// A bid on the cloth in front of its string: its chips, and what it counts for now.
    @ViewBuilder private func bid(_ t: AgentTurn, at foot: CGPoint, says: Bool, flip: Bool) -> some View {
        let n = state.byBid && t.mayBid && !t.first ? BidTable.chips(t.bid) : 0
        if n > 0 { Chips(points: t.bid, color: p.heavy).position(x: foot.x, y: foot.y - Double(n) * 3) }
        if says {
            VStack(alignment: flip ? .trailing : .leading, spacing: 0) { Text(BidTable.counts(t, byBid: state.byBid)).font(.system(size: 17, weight: .medium)); Text(BidTable.madeOf(t, byBid: state.byBid)).font(.system(size: 11.5)).foregroundStyle(p.quiet) }
                .monospacedDigit().lineLimit(1).frame(width: 126, alignment: flip ? .trailing : .leading).position(x: foot.x + (flip ? -83 : 83), y: foot.y - 12).accessibilityHidden(true)       // the seat and the list say it
        }
    }
    /// The winner pays the house what the next best bid, and keeps the rest.
    @ViewBuilder private func paying(_ q: Place, _ parts: [Part], _ now: Date) -> some View {
        if state.byBid, let t = q.main, let (w, age) = win(t.id, now), age < BidTable.slide, w.bid > 0, let house = parts.last?.box {
            let e = BidTable.eased(age, BidTable.slide), from = CGPoint(x: q.box.midX, y: q.top ? q.box.maxY + 34 : q.box.minY - 14), hand = CGPoint(x: q.box.minX + 24, y: q.box.maxY - 6), fade = 1 - max(0, e - 0.75) * 4
            if w.paid > 0 { Chips(points: w.paid, color: p.heavy).opacity(fade).position(x: from.x + (house.midX - from.x) * e, y: from.y + (house.midY - from.y) * e) }
            if w.bid > w.paid { Chips(points: w.bid - w.paid, color: p.strong).opacity(fade).position(x: from.x + (hand.x - from.x) * e, y: from.y + (hand.y - from.y) * e) }
        }
    }
    private struct Chips: View {
        let points: Int, color: Color
        @Environment(\.palette) private var p
        var body: some View {
            VStack(spacing: 1) { ForEach(0..<BidTable.chips(points), id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2.4).fill(color).overlay { HStack(spacing: 4.5) { Rectangle().frame(width: 2); Rectangle().frame(width: 7); Rectangle().frame(width: 2) }.foregroundStyle(p.ground.opacity(0.5)) }.frame(width: BidsTable.chip.width, height: BidsTable.chip.height)
            } }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }
    private func empty(_ z: CGSize) -> some View {
        let copy = { AgentsCopy.told(); Copied.show($copied) }
        return VStack(spacing: 0) {
            Text(state.sharing ? "No agent has sat down yet. Each one takes a seat when it first asks for memory." : "With sharing on, an agent asks before heavy work and waits when there’s no room.").font(.system(size: 14)).multilineTextAlignment(.center).frame(maxWidth: 560).frame(height: Self.seatHeight)
            Spacer()
            Group { if state.sharing { Button(copied ? "Copied" : "Copy what agents are told", action: copy).buttonStyle(PillButton()).tabbed(copy) } else { Button("Let agents share", action: deeds.share).buttonStyle(PillButton(prominent: true)).tabbed(deeds.share) } }.frame(height: Self.seatHeight)
        }.padding(.vertical, 12).padding(.horizontal, 40).frame(width: z.width, height: z.height)
    }

    // MARK: beside the table

    private var board: some View {
        let queue = BidTable.queue(state)
        return VStack(alignment: .leading, spacing: 0) {
            if let t = state.turns.first(where: { $0.id == picked }), state.sharing { why(t) } else {
                if state.sharing, !queue.isEmpty {
                    head("Next up"); ForEach(Array(queue.prefix(4).enumerated()), id: \.element.id) { i, t in next(i, t) }
                    if queue.count > 4 { Text("\(queue.count - 4) more").font(.system(size: 12.5)).foregroundStyle(p.quiet).padding(.leading, 20).padding(.top, 4) }
                    Color.clear.frame(height: 20)
                }
                head("Settled")
                if state.decisions.isEmpty { Text("Wins, prices and waits are written here.").font(.system(size: 13)).foregroundStyle(p.quiet) } else { settled }
            }
        }
    }
    private func head(_ s: String) -> some View { Text(s).font(.system(size: 14, weight: .medium)).accessibilityAddTraits(.isHeader).padding(.bottom, 8) }
    private func next(_ i: Int, _ t: AgentTurn) -> some View {
        let n = BidTable.counts(t, byBid: state.byBid), go = { pick(t) }
        return Button(action: go) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(i + 1)").foregroundStyle(p.quiet).frame(width: 20, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) { Text(AgentWords.name(t.agent)).fontWeight(.medium); Text(AgentWords.ours(AgentWords.doing(t))).font(.system(size: 12.5)).foregroundStyle(p.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 8); Text(n).font(.system(size: 14, weight: .medium)).monospacedDigit()
            }.font(.system(size: 13.5)).lineLimit(1).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain).tabbed(go).accessibilityElement(children: .ignore).accessibilityLabel("\(i + 1), \(AgentWords.name(t.agent)), \(n), \(AgentWords.doing(t))").accessibilityAddTraits(.isButton).accessibilityAction { go() }
    }
    private var settled: some View {
        let all = state.decisions.sorted { $0.date > $1.date }.prefix(60), today = all.allSatisfy { Calendar.current.isDateInToday($0.date) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) { ForEach(all) { d in
                VStack(alignment: .leading, spacing: 1) { Text(AgentTurns.time(d.date, today)).font(.system(size: 12)).foregroundStyle(p.quiet).monospacedDigit(); Text(AgentWords.ours(AgentWords.plain(d.text, 240))).font(.system(size: 13)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine)
            } }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
        }
    }
    private func why(_ t: AgentTurn) -> some View {
        let close = { picked = nil }
        return VStack(alignment: .leading, spacing: 8) {
            HStack { Text(AgentWords.name(t.agent)).font(.system(size: 17, weight: .medium)).lineLimit(1); Spacer(minLength: 4); Button("Close", action: close).buttonStyle(PlainWords()).tabbed(close) }
            Text(AgentWords.ours(AgentWords.because(t))).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
            Text(AgentWords.about(t)).font(.system(size: 13.5)).foregroundStyle(p.quiet).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) { ForEach(AgentWords.choices(t).filter(\.enabled), id: \.title) { c in Button(c.title) { take(c, t) }.buttonStyle(PillButton()).tabbed { take(c, t) } } }.padding(.top, 4)
        }
    }
    private func pick(_ t: AgentTurn) { picked = picked == t.id ? nil : t.id; if picked != nil { AccessibilityNotification.Announcement(AgentWords.because(t)).post() } }
    private func take(_ c: AgentChoice, _ t: AgentTurn) { if let a = c.act { deeds.act(a, t) } else { deeds.resume(t) } }
    @ViewBuilder private func choices(_ t: AgentTurn) -> some View {
        ForEach(AgentWords.choices(t), id: \.title) { c in
            if c.act == .neverBid { Divider() }
            Button(c.title, role: c.act == .neverBid && t.mayBid ? .destructive : nil) { take(c, t) }.disabled(!c.enabled)
        }
    }
}
