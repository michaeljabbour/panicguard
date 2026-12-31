import AppKit
import SwiftUI
import TheGuardCore

/// The time record: processor, graphics, memory, who watched or listened, and agents along one line of time. Click or drag to go there.
struct ConsoleRecord: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    let totalMB: Int
    @State private var peek: Date?               // where the pointer is
    @State private var asked: Date?              // where it was last, for the menu
    @FocusState private var focused: Bool
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    private static let left = 96.0, right = 24.0, rows: [(String, Double, Double, Track)] = [("CPU", 54, 30, .cpu), ("GPU", 90, 30, .gpu), ("Memory", 126, 22, .memory)], senses: [(String, Sense, Double)] = [("Mic", .microphone, 108), ("Camera", .camera, 123), ("Screen", .screen, 138)], context = (149.0, 18.0), agents = 175.0, tall = 16.0, foot = 197.0

    var body: some View {
        VStack(spacing: 0) {
            controls.frame(height: 50)
            GeometryReader { g in
                let w = g.size.width - Self.left - Self.right
                ZStack(alignment: .topLeading) {
                    ForEach(Self.rows, id: \.0) { r in Text(r.0).font(.system(size: 12.5)).foregroundStyle(p.quiet).offset(x: 24, y: r.1 - 50 + r.2 / 2 - 8) }
                    ForEach(Self.senses.map { ($0.0, $0.2) } + [("Context", Self.context.0 + 9), ("Sessions", Self.agents + 8)], id: \.0) { r in Text(r.0).font(.system(size: 12.5)).foregroundStyle(p.quiet).offset(x: 24, y: r.1 - 8) }
                    tracks(w).frame(width: w, height: 222).offset(x: Self.left)
                    surface(w).frame(width: w, height: Self.foot).offset(x: Self.left)
                    ForEach(model.marks) { mark($0).offset(x: Self.left + model.fraction($0.date) * w - 15, y: -3) }
                }.accessibilityElement(children: .contain)
            }
        }.background(p.deep)
    }

    // MARK: the controls

    private var controls: some View {
        HStack(spacing: 2) {
            ForEach(ConsoleModel.Period.allCases, id: \.self) { x in Button(x.name) { model.period = x }.buttonStyle(QuietButton(on: model.period == x, quiet: model.period != x)).accessibilityAddTraits(model.period == x ? .isSelected : []).accessibilityIdentifier("console.period.\(x.name)") }
            Button { model.playing ? model.stop() : model.replay(still: still) } label: { HStack(spacing: 7) { Image(systemName: model.playing ? "stop.fill" : "play.fill").font(.system(size: 9)); Text(model.playing ? "Stop" : "Replay") } }.buttonStyle(QuietButton()).padding(.leading, 8).help("Plays this period in about ten seconds").accessibilityIdentifier("console.replay")
            if let t = model.notable, !model.past { Button(t.title) { model.go(t.to) }.buttonStyle(QuietButton(quiet: true)).padding(.leading, 6).help(t.detail + " Click to go there.") }
            if let t = model.pos { ConsoleSessions(notes: SessionMoment.at(t, model.sessions), at: t).padding(.leading, 6) }
            Spacer(minLength: 12); readout
        }.padding(.leading, 14).padding(.trailing, 24)
    }
    /// The moment under the pointer. While it replays, the pointer says nothing.
    private var pointed: Date? { model.playing ? nil : peek }
    private var readout: some View {
        let t = pointed ?? model.pos, m = t.map { model.moment($0, totalMB: totalMB) }, r = watch.reading
        return HStack(spacing: 18) {
            Text(t.map { Moment.clock($0) } ?? "Now").fontWeight(.medium)
            if let m { if let m { Text("CPU \(m.cpu)%"); Text("GPU \(m.gpu)%"); Text("Memory \(m.memory)%") } else { Text("Nothing recorded").foregroundStyle(p.quiet) } }
            else { Text("CPU \(Int(r.cpu))%"); Text("GPU \(Int(r.gpu))%"); Text("Memory \(r.usedPercent)%") }
        }.monospacedDigit().lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }

    // MARK: the picture

    private func tracks(_ w: Double) -> some View {
        let r = model.range, span = max(1, r.upperBound.timeIntervalSince(r.lowerBound)), gap = max(120, span / 480 * 3), from = r.lowerBound.timeIntervalSince1970
        let ticks = Self.ticks(r, model.period).map { ($0, model.fraction($0) * w) }.filter { $0.1 > 4 && $0.1 < w - 40 }
        return Sketch { c, _ in
            for t in ticks { c.fill(Path(CGRect(x: t.1, y: 2, width: 1, height: Self.foot - 4)), with: .color(p.edge)) }
            for (i, k) in Self.rows.enumerated() {
                let y0 = k.1 - 50, h = k.2; func y(_ s: Sample) -> Double { y0 + h * (1 - Double(min(100, i == 0 ? s.c : i == 1 ? s.g : s.used(of: totalMB))) / 100) }
                // Lines break where nothing was recorded, so sleep looks like a gap and not a straight line.
                var line = Path(), fill = Path(), was: (Double, Double)?
                for s in model.points { let x = (Double(s.t) - from) / span * w, q = CGPoint(x: x, y: y(s))
                    if let a = was, (x - a.0) / w * span <= gap { line.addLine(to: q); fill.addLine(to: q) } else { if let a = was { fill.addLine(to: CGPoint(x: a.0, y: y0 + h)); fill.closeSubpath() }; line.move(to: q); fill.move(to: CGPoint(x: x, y: y0 + h)); fill.addLine(to: q) }
                    was = (x, Double(q.y)) }
                if let a = was { fill.addLine(to: CGPoint(x: a.0, y: y0 + h)); fill.closeSubpath() }
                c.fill(fill, with: .color(p.wash)); c.stroke(line, with: .color(p.strong), style: StrokeStyle(lineWidth: i == 2 ? 2.2 : 1.3, lineJoin: .round))
                // Where it was nearly all in use the line is heavier too, so the color is never the only sign.
                for rag in [Rag.amber, .red] { var hot = Path(), was: CGPoint?
                    for s in model.points { let x = (Double(s.t) - from) / span * w, q = CGPoint(x: x, y: y(s))
                        if s.strain(k.3) == rag { let a = was.flatMap { (x - $0.x) / w * span <= gap ? $0 : nil } ?? CGPoint(x: x - 1, y: q.y); hot.move(to: a); hot.addLine(to: q) }
                        was = q }
                    if !hot.isEmpty { c.stroke(hot, with: .color(p.color(rag)), style: StrokeStyle(lineWidth: i == 2 ? 3 : 2, lineCap: .round, lineJoin: .round)) } }
            }
            for (_, sense, mid) in Self.senses {
                let list = watch.today.stretches(sense, now: watch.privacyWorks ? watch.access : [], until: r.upperBound).filter { Double($0.to) >= from }
                var dots = Path(); for s in list { let a = max(0, (Double(s.from) - from) / span * w), b = min(w, (Double(s.to) - from) / span * w); dots.addPath(Path(roundedRect: CGRect(x: max(0, min(a, w - 7)), y: mid - 3.5, width: max(7, b - a), height: 7), cornerRadius: 3.5)) }
                if !dots.isEmpty { c.fill(dots, with: .color(p.felt)) }
            }
            // The fullest context of any session, and how many were there. A stretch waiting for approval is the heavy part.
            var full = Path(), near: [Rag: Path] = [:], before: CGPoint?; let floor = Self.context.0 + Self.context.1, tall = Self.tall, crowd = Double(max(4, model.sessions.map(\.x.count).max() ?? 0))
            for m in model.sessions { let x = (Double(m.t) - from) / span * w; guard x >= 0, x <= w else { continue }
                if let v = m.x.compactMap(\.c).max() { let q = CGPoint(x: x, y: floor - Self.context.1 * Double(min(100, v)) / 100); let a = before.flatMap { (x - $0.x) / w * span <= max(150, gap) ? $0 : nil }; if a != nil { full.addLine(to: q) } else { full.move(to: q) }; let rag = ContextBar.level(Double(v)); if rag != .green { near[rag, default: Path()].move(to: a ?? CGPoint(x: x - 1, y: q.y)); near[rag]!.addLine(to: q) }; before = q } else { before = nil }
                let wide = min(w - x, max(1, 60 / span * w) + 0.5), n = Double(m.x.count), held = Double(m.x.filter { $0.e == "approval" }.count); guard n > 0 else { continue }
                c.fill(Path(CGRect(x: x, y: Self.agents + tall * (1 - n / crowd), width: wide, height: tall * n / crowd)), with: .color(p.line))
                if held > 0 { c.fill(Path(CGRect(x: x, y: Self.agents + tall * (1 - held / crowd), width: wide, height: tall * held / crowd)), with: .color(p.heavy)) } }
            c.stroke(full, with: .color(p.strong), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            for (rag, line) in near { c.stroke(line, with: .color(p.color(rag)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)) }
            // Where the pointer is, because the time and readings above are of that moment and not of the handle's.
            if let t = pointed { c.fill(Path(CGRect(x: model.fraction(t) * w - 0.5, y: 2, width: 1, height: Self.foot - 4)), with: .color(p.quiet)) }
            let x = model.pos.map { model.fraction($0) * w } ?? w; c.fill(Path(CGRect(x: min(w - 1.5, max(0, x - 0.75)), y: -2, width: 1.5, height: Self.foot)), with: .color(p.ink)); c.fill(Path(roundedRect: CGRect(x: min(w - 8, max(0, x - 4)), y: 77, width: 8, height: 20), cornerRadius: 3), with: .color(p.ink))
        }.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) { ForEach(ticks, id: \.0) { t in Text(t.0.formatted(model.period.seconds > 86_400 ? .dateTime.weekday(.abbreviated) : .dateTime.hour().minute())).font(.system(size: 11.5)).foregroundStyle(p.quiet).fixedSize().offset(x: t.1 + 6, y: Self.foot + 4) }
                // An empty row would say that nobody used it.
                if !watch.privacyWorks { ForEach(Self.senses.filter { s in !watch.today.spans.contains { $0.uses == s.1 && Double($0.to) >= from } }, id: \.0) { s in Text("Can't tell on this account").font(.system(size: 11.5)).foregroundStyle(p.quiet).fixedSize().padding(.trailing, 6).background(p.deep).offset(x: 0, y: s.2 - 7) } } }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    /// Round times: each quarter of an hour, every four hours, or midnights.
    static func ticks(_ r: ClosedRange<Date>, _ p: ConsoleModel.Period, _ c: Calendar = .current) -> [Date] {
        let day = c.startOfDay(for: r.lowerBound), step: (Calendar.Component, Int, Int) = p == .hour ? (.minute, 15, 100) : p == .day ? (.hour, 4, 13) : (.day, 1, 9)
        return (0..<step.2).compactMap { c.date(byAdding: step.0, value: $0 * step.1, to: p == .hour ? c.dateInterval(of: .hour, for: r.lowerBound)!.start : day) }.filter(r.contains)
    }

    // MARK: moving through it

    private func arrow(_ k: KeyPress) -> KeyPress.Result {
        let far: Double = k.modifiers.contains(.shift) ? 10 : 1
        if k.key == .leftArrow { model.nudge(-far) } else { model.nudge(far) }
        return .handled
    }
    private func pad(_ w: Double, _ spot: Date, _ list: [ConsoleAct]) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.001)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.ink, lineWidth: focused ? 1.5 : 0)).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { focused = true; peek = nil; model.go(model.date($0.location.x / w)) })
            .onContinuousHover { h in if case .active(let q) = h { let d = model.date(q.x / w); peek = d; asked = d } else { peek = nil } }
            .contextMenu { ConsoleActs(acts: list) { run($0, spot) } }.help(pointed.map { watchers($0, w) } ?? "")
    }
    /// "Mic: Zoom. Screen: Claude." Empty when nobody was there. A dot is never narrower than 7 points, so all of it answers.
    private func watchers(_ t: Date, _ w: Double) -> String {
        let r = model.range, near = max(5, r.upperBound.timeIntervalSince(r.lowerBound) / max(1, w) * 7)
        return Self.senses.compactMap { n, s, _ in let who = watch.today.who(s, at: t, now: watch.privacyWorks ? watch.access : [], within: near, until: r.upperBound); return who.isEmpty ? nil : "\(n): \(Words.list(who))." }.joined(separator: " ")
    }
    private func surface(_ w: Double) -> some View {
        let spot = asked ?? model.pos ?? model.range.upperBound, list = ConsoleMenu.record(Moment.clock(spot), agent: ConsoleAsk.first()?.name)
        let here = model.pos ?? model.range.upperBound, mine = ConsoleMenu.record(Moment.clock(here), agent: ConsoleAsk.first()?.name)
        let spoken: String = model.pos.map { (t: Date) -> String in model.moment(t, totalMB: totalMB)?.text ?? "\(Moment.clock(t)): nothing recorded" } ?? "Now", seen = watchers(here, w)
        return pad(w, spot, list)
            .focusable().focusEffectDisabled().focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { k in arrow(k) }
            .onKeyPress(.home) { model.go(model.range.lowerBound); return .handled }.onKeyPress(.end) { model.toNow(); return .handled }
            .accessibilityElement().accessibilityLabel("Time record").accessibilityIdentifier("console.record").accessibilityValue(seen.isEmpty ? spoken : spoken + " " + seen).accessibilityHint("Moves through time")
            .accessibilityAdjustableAction { model.nudge($0 == .decrement ? -5 : 5) }
            .accessibilityActions { ForEach(mine) { a in Button(a.title) { run(a, here) } } }
    }
    private func mark(_ m: CrashMark) -> some View {
        Button { model.open(m) } label: { CrashShape(broken: m.isMac).stroke(p.deep, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 18, height: 12).frame(width: 30, height: 26).background(m.isMac ? p.veryHeavy : p.heavy, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }
            .buttonStyle(MarkButton()).focusable().onKeyPress(.return) { model.open(m); return .handled }.help(m.words).onHover { if $0 { peek = m.date; asked = m.date } }
            .accessibilityLabel(m.words).accessibilityHint("Opens its report").accessibilityIdentifier("console.mark")
            .consoleActs(ConsoleMenu.record(Moment.clock(m.date), agent: ConsoleAsk.first()?.name)) { run($0, m.date) }
            .onHover { if !$0 { peek = nil } }        // or the readout would keep showing that moment
    }
    private func run(_ a: ConsoleAct, _ t: Date) {
        let m = model.moment(t, totalMB: totalMB)
        switch a.verb {
        case .go: model.go(t)
        case .replay: model.replay(from: t, still: still)
        case .copy: copyText(m?.text ?? "\(Moment.clock(t)): nothing recorded.")
        case .ask: if let g = ConsoleAsk.first() { watch.ask(g, "What was my Mac doing at \(t.formatted(date: .abbreviated, time: .shortened))? 'about' has what was recorded then.", about: m?.text ?? "Nothing was recorded.") }
        default: break
        }
    }
}
/// How many agent sessions were reporting at that moment. Opens what each was doing.
struct ConsoleSessions: View {
    let notes: [SessionNote], at: Date
    @State private var open = false
    var body: some View {
        Button(notes.count == 1 ? "1 session" : "\(notes.count) sessions") { open.toggle() }.buttonStyle(QuietButton(on: open)).monospacedDigit().accessibilityIdentifier("console.sessions")
            .help("What each agent session was doing at that moment").popover(isPresented: $open, arrowEdge: .top) { SessionList(notes: notes, at: at) }
    }
}
struct SessionList: View {
    let notes: [SessionNote], at: Date
    static let shown = 5
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Agent sessions, \(Moment.clock(at))").font(.system(size: 14, weight: .medium)).accessibilityAddTraits(.isHeader)
            if notes.isEmpty { Text("No session was reporting then. Open Settings → AI tools to connect one.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            else if notes.count > Self.shown { ScrollView { rows }.frame(height: 330) } else { rows }
            Text("Memory is the agent’s program and everything it started.").font(.system(size: 12)).foregroundStyle(.secondary)
        }.font(.system(size: 13)).padding(16).frame(width: 440, alignment: .leading)
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(notes) { n in
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(n.name).fontWeight(.medium).lineLimit(1); Spacer(minLength: 12); Text(n.memory).fontWeight(.medium).fixedSize() }
                    HStack { Text(n.state).lineLimit(1); Spacer(minLength: 12); Text(n.shared).foregroundStyle(.secondary).fixedSize() }
                    Text(n.tokens).foregroundStyle(.secondary).lineLimit(1)
                }.monospacedDigit().accessibilityElement(children: .combine)
            }
        }
    }
}
private struct MarkButton: ButtonStyle { @Environment(\.isFocused) private var focused; @Environment(\.palette) private var p; func makeBody(configuration c: Configuration) -> some View { c.label.overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.ink, lineWidth: focused ? 2 : 0)).opacity(c.isPressed ? 0.6 : 1) } }
/// Small enough for a button: a line that has broken when the Mac went down, and one that only dips when an app did.
struct CrashShape: Shape {
    let broken: Bool
    func path(in r: CGRect) -> Path {
        let x = r.width / 18, y = r.height / 12; func q(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: r.minX + a * x, y: r.minY + b * y) }
        var p = Path(); guard broken else { p.move(to: q(1, 4)); p.addLine(to: q(5, 4)); p.addCurve(to: q(9, 9), control1: q(7, 4), control2: q(7.2, 9)); p.addCurve(to: q(13, 4), control1: q(10.8, 9), control2: q(11, 4)); p.addLine(to: q(17, 4)); return p }
        p.move(to: q(1, 8)); p.addLine(to: q(4.5, 8)); p.addCurve(to: q(6.5, 4), control1: q(7, 8), control2: q(7.7, 6.2)); p.move(to: q(17, 4.5)); p.addLine(to: q(13.5, 4.5)); p.addCurve(to: q(11.5, 8.5), control1: q(11, 4.5), control2: q(10.3, 6.3)); return p
    }
}
