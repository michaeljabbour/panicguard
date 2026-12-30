import AppKit
import SwiftUI
import TheGuardCore

/// How much is left, what holds the rest, who is watching, and any moment of the last week.
struct ConsoleNow: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @State private var lines = LineModel()
    @State private var seen = false
    @State private var over: String?             // the bundle being pointed at
    @State private var tip: String?              // the same, once the pointer has rested
    @State private var last: CGPoint?
    @State private var quitting: AppLoad?
    @FocusState private var focus: String?
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    static let record = 256.0, side = 268.0

    private var totalMB: Int { Int(watch.reading.totalBytes >> 20) }
    private var usedMB: Int { totalMB - Int(watch.reading.freeBytes >> 20) }
    private func width(_ b: Bundle256) -> Double { Self.wide(b.name) + 8 + Self.wide(watch.paused.contains { $0.name == b.name } ? "Paused" : size(b.mb)) + 36 }
    /// Text is measured once for each name.
    private static var wides: [String: Double] = [:]
    static func wide(_ s: String) -> Double { if let w = wides[s] { return w }; if wides.count > 500 { wides = [:] }; let w = Double((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width.rounded(.up)); wides[s] = w; return w }
    private func size(_ mb: Int) -> String { Words.size(UInt64(mb) << 20) }

    var body: some View {
        GeometryReader { g in
            let area = CGSize(width: g.size.width - Self.side, height: g.size.height - Self.record), then = model.pos.map { model.moment($0, totalMB: totalMB) }
            // One arrangement for the whole period, so nothing jumps while moving through it.
            let roomy = ([Bundle256.group(watch.apps.map { ($0.name, $0.memory_mb) }, usedMB: usedMB, totalMB: totalMB)] + probes).allSatisfy { HarpPlan.fits(area, $0, width: width) }
            let most = HarpPlan.rows(area, crowded: !roomy), b = then.map { $0?.bundles(most) ?? [] } ?? Bundle256.group(watch.apps.map { ($0.name, $0.memory_mb) }, usedMB: usedMB, totalMB: totalMB, most: most)
            let plan = HarpPlan(area, b, crowded: !roomy, width: width)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    top(area, b, plan, then).frame(width: area.width, height: area.height, alignment: .topLeading).clipped()
                    NowSide(watch: watch, notes: model.pos.map { SessionMoment.at($0, model.sessions) }, limits: model.pos.map { SessionMoment.limits(at: $0, model.sessions) } ?? [], at: model.pos).frame(width: Self.side, height: area.height)
                }
                ConsoleRecord(model: model, watch: watch, totalMB: totalMB).frame(height: Self.record)
            }
        }
        .background(Seen { seen = $0; watch.liveOpen = $0 })
        .onChange(of: focus) { model.keyed = focus }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(model.period == .hour ? 30 : 300)); if seen, !model.past { model.load() } } }
        .confirmationDialog(quitting.map { "Quit \($0.name)?" } ?? "", isPresented: Binding(get: { quitting != nil }, set: { if !$0 { quitting = nil } }), presenting: quitting) { a in
            Button("Quit \(a.name)", role: .destructive) { ConsoleDo.quit(a) }; Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It gets a chance to save your work.") }
    }
    private var probes: [[Bundle256]] { let n = max(1, model.named.count / 40); return stride(from: 0, to: model.named.count, by: n).map { let s = model.named[$0]; return Bundle256.group((s.a ?? [:]).map { ($0.key, $0.value) }, usedMB: s.u ?? s.m * totalMB / 100, totalMB: totalMB) } }

    // MARK: the top half

    private func top(_ area: CGSize, _ b: [Bundle256], _ plan: HarpPlan, _ then: Moment??) -> some View {
        let lit = over ?? model.follow, free = then.map { m in m.map { $0.totalMB - $0.usedMB } } ?? totalMB - usedMB
        return ZStack(alignment: .topLeading) {
            LineField(lines: strands(b, plan, lit), model: lines, visible: seen).frame(width: area.width, height: plan.lowest + 8)
            // One surface for the pointer. The names above it are what the keyboard and VoiceOver use.
            Color.clear.contentShape(Rectangle()).frame(width: area.width, height: plan.lowest + 8)
                .onContinuousHover { h in
                    guard case .active(let q) = h else { LineField.drag(lines, from: last, to: nil, []); over = nil; last = nil; return }
                    pluck(q, b, plan); last = q; let n = plan.hit(q, b, width: width)?.name; if n != over { over = n }
                }
                .onTapGesture { q in let n = plan.hit(q, b, width: width)?.name; model.follow = n == model.follow ? nil : n }
                .contextMenu { if let n = over, let x = b.first(where: { $0.name == n }), !x.isRest { ConsoleActs(acts: acts(x)) { run($0, x) } } }
                .accessibilityHidden(true)
            ForEach(Array(b.enumerated()), id: \.element.id) { i, x in label(x, plan, i, dim: lit != nil && lit != x.name).offset(x: plan.labels[i].x, y: plan.labels[i].y) }
            VStack(alignment: .leading, spacing: 4) {
                Text(free.map(size) ?? "Not recorded").font(.system(size: free == nil ? plan.font * 0.5 : plan.font, weight: .light)).tracking(free == nil ? -1 : -plan.font * 0.035).monospacedDigit().lineLimit(1).fixedSize().offset(x: -4).accessibilityIdentifier("console.free")
                Text(free == nil ? "Your Mac was asleep or off." : "free of \(size(totalMB)). Each line is \(Self.each(totalMB)).").font(.system(size: 14.5)).foregroundStyle(p.quiet).lineLimit(1).fixedSize()
            }.accessibilityElement(children: .combine).offset(x: plan.number.minX, y: plan.number.minY - plan.font * 0.12).allowsHitTesting(false)
            if let n = tip, let i = b.firstIndex(where: { $0.name == n }) { note(b[i]).offset(x: min(plan.left + Double(b[i].at + b[i].count) * plan.pitch + 8, area.width - 288), y: plan.ends[i] > 180 ? plan.ends[i] - 122 : plan.ends[i] + 10).transition(.opacity) }
        }
        .task(id: over) { guard over != tip else { return }; try? await Task.sleep(for: .milliseconds(over == nil ? 90 : tip == nil ? 260 : 40)); if !Task.isCancelled { withAnimation(still ? nil : .easeOut(duration: 0.15)) { tip = over } } }
        .accessibilityElement(children: .contain).accessibilityLabel("Memory, by app")
    }
    /// "a quarter of a gigabyte" on a 64 GB Mac, "64 MB" on a 16 GB one.
    static func each(_ totalMB: Int) -> String { let mb = Double(totalMB) / Double(Bundle256.lines); return mb == 256 ? "a quarter of a gigabyte" : mb == 512 ? "half a gigabyte" : mb == 1024 ? "a gigabyte" : "\(Int(mb.rounded())) MB" }

    private func load(_ b: Bundle256) -> AppLoad? { watch.apps.first { $0.name == b.name } }
    /// All of the memory, in one field: used lines hang long and bright, free ones short and faint.
    private func strands(_ b: [Bundle256], _ plan: HarpPlan, _ lit: String?) -> [LineSpec] {
        var out: [LineSpec] = []; out.reserveCapacity(Bundle256.lines); let used = b.last.map { $0.at + $0.count } ?? 0
        for (k, x) in b.enumerated() {
            let a = model.past || x.isRest ? nil : load(x), held = a?.paused == true, rag = a?.rag ?? Loads.rag(memory: x.isRest ? 0 : x.mb * 100 / max(1, totalMB), cpu: 0, gpu: 0), end = plan.ends[k]
            // What each app was working at isn't in the record, so lines from the past hang still.
            let swing = a.map { min(2.8, Lines.swing(load: Double(max($0.cpu_percent, $0.gpu_percent))) * 0.75) } ?? 0, seed = Double(x.name.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 997 }) / 997
            let c = (held ? p.line : lit == x.name ? p.ink : x.isRest ? p.quiet : p.color(rag)).opacity(lit == nil || lit == x.name ? 1 : 0.4)
            for j in 0..<x.count { let q = plan.left + Double(x.at + j) * plan.pitch
                out.append(LineSpec(id: "\(x.at + j)", from: CGPoint(x: q, y: 0), to: CGPoint(x: q, y: end), width: 1.35, color: c, swing: swing, felt: held, feltAt: max(0.1, (end - 12) / end), feltColor: p.felt, feltSize: CGSize(width: plan.pitch * 1.8, height: 13), like: seed, behind: Double(j) * 0.16)) }
        }
        for i in used..<max(used, Bundle256.lines) { let u = Double(i - used) / Double(max(1, Bundle256.lines - used)), q = plan.left + Double(i) * plan.pitch
            out.append(LineSpec(id: "\(i)", from: CGPoint(x: q, y: 0), to: CGPoint(x: q, y: plan.crowded ? plan.freeEnd : plan.freeEnd + 84 * pow(u, 1.8) + 12 * sin(u * 6.283 + 1)), width: 0.8, color: p.line.opacity(0.42))) }
        return out
    }
    /// Crossing a line catches it. Only the ones near the pointer are looked at. A sweep sounds once for each app it crosses.
    private func pluck(_ q: CGPoint, _ b: [Bundle256], _ plan: HarpPlan) {
        guard !still, last != q else { return }
        let l = last ?? q, a = Int(((min(l.x, q.x) - plan.left - 10) / plan.pitch).rounded(.down)), z = Int(((max(l.x, q.x) - plan.left + 10) / plan.pitch).rounded(.up)); guard z >= 0, a < Bundle256.lines else { LineField.drag(lines, from: last, to: q, []); return }
        let near: [LineModel.Wire] = (max(0, a)...min(Bundle256.lines - 1, max(0, z))).map { i in
            let k = b.firstIndex { i >= $0.at && i < $0.at + $0.count }, x = plan.left + Double(i) * plan.pitch, mb = k.map { b[$0].mb } ?? 0
            return .init("\(i)", CGPoint(x: x, y: 0), CGPoint(x: x, y: k.map { plan.ends[$0] } ?? plan.freeEnd), Lines.width(gb: Double(mb) / 1024, total: Double(totalMB) / 1024))
        }
        func app(_ s: LineModel.Slip) -> Int { Int(s.id).flatMap { i in b.firstIndex { i >= $0.at && i < $0.at + $0.count } } ?? -1 }
        let slips = LineField.drag(lines, from: last, to: q, near, sounds: false); guard !slips.isEmpty else { return }
        let notes = PluckedString.tune(b.map { Lines.width(gb: Double($0.mb) / 1024, total: Double(totalMB) / 1024) })
        var seen = Set<Int>(); LineSound.strum(slips.filter { seen.insert(app($0)).inserted }) { let i = app($0); return i < 0 ? 0 : notes[i] }
    }

    // MARK: a bundle

    private func face(_ x: Bundle256, _ rag: Rag, held: Bool, can: Bool, dim: Bool, pushed: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) { Text(x.name).fontWeight(.medium).foregroundStyle(dim ? p.quiet : p.ink); if rag != .green { Image(systemName: rag == .red ? "octagon.fill" : "triangle.fill").font(.system(size: 8)).foregroundStyle(p.color(rag)) } }
            Text(held ? "Paused" : size(x.mb)).foregroundStyle(p.quiet).monospacedDigit()
            if can { Button { toggle(x) } label: { Image(systemName: held ? "play.fill" : "pause.fill").font(.system(size: 10)).frame(width: 28, height: HarpPlan.labelHeight).contentShape(Rectangle()) }.buttonStyle(.plain).focusable(false).padding(.leading, -4).help(held ? "Lets \(x.name) carry on" : "Pausing \(x.name) keeps its windows. Calls and downloads may drop.").accessibilityHidden(true) }
        }
        .lineLimit(1).fixedSize().frame(height: HarpPlan.labelHeight).padding(.horizontal, 3).offset(x: -3)
        .background(pushed ? p.ground : .clear, in: RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.ink, lineWidth: focus == x.name ? 2 : 0).offset(x: -3)).contentShape(Rectangle())
    }
    private func label(_ x: Bundle256, _ plan: HarpPlan, _ i: Int, dim: Bool) -> some View {
        let a = model.past || x.isRest ? nil : load(x), held = a?.paused == true, rag = a?.rag ?? Loads.rag(memory: x.isRest ? 0 : x.mb * 100 / max(1, totalMB), cpu: 0, gpu: 0), can = a != nil && (held || a!.can_pause), list = acts(x)
        let weight: String = rag == .green ? "" : rag == .red ? ", very heavy" : ", heavy", spoken: String = "\(held ? "Paused, " : "")\(size(x.mb))\(weight)\(model.follow == x.name ? ", followed" : "")"
        return face(x, rag, held: held, can: can, dim: dim, pushed: plan.pushed[i])
        .onHover { over = $0 ? x.name : over == x.name ? nil : over }.onTapGesture { follow(x) }
        .focusable().focusEffectDisabled().focused($focus, equals: x.name)
        .onKeyPress(.space) { if can { toggle(x) }; return .handled }.onKeyPress(.return) { follow(x); return .handled }
        .accessibilityElement(children: .ignore).accessibilityLabel(x.name).accessibilityValue(spoken)
        .accessibilityHint(x.words).accessibilityAddTraits(.isButton).accessibilityAction { follow(x) }
        .modifier(MenuIf(on: !x.isRest, acts: list) { run($0, x) })
    }
    private struct MenuIf: ViewModifier { let on: Bool, acts: [ConsoleAct], run: (ConsoleAct) -> Void; func body(content: Content) -> some View { if on { content.consoleActs(acts, run) } else { content } } }
    private func note(_ x: Bundle256) -> some View {
        let a = model.past || x.isRest ? nil : load(x), work = a.map { max($0.cpu_percent, $0.gpu_percent) } ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(x.name).fontWeight(.medium); Text(x.words)
            if x.isRest { Text("macOS itself, and smaller apps") } else if let a { Text(a.paused ? "Held still, because it's paused" : work < 1 ? "Still, because it's idle" : "Moving with \(work)% of the \(a.gpu_percent > a.cpu_percent ? "graphics" : "processor")") }
            Text((model.follow == x.name ? "Click to stop following it." : "Click to follow it.") + (x.isRest ? "" : " Right-click for more.")).font(.system(size: 12)).foregroundStyle(p.quiet).padding(.top, 2)
        }.font(.system(size: 12.5)).padding(.horizontal, 13).padding(.vertical, 10).frame(width: 268, alignment: .leading).background(p.card, in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.28), radius: 14, y: 8).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func follow(_ x: Bundle256) { model.follow = model.follow == x.name ? nil : x.name }
    private func toggle(_ x: Bundle256) { guard !model.past, let a = load(x) else { return }; watch.toggle(a) }
    private func acts(_ x: Bundle256) -> [ConsoleAct] { ConsoleMenu.bundle(load(x), agent: ConsoleAsk.first()?.name, past: model.past, shielded: Prefs.protected.contains(x.name)) }
    private func run(_ act: ConsoleAct, _ x: Bundle256) { if act.verb == .quit { quitting = load(x) } else if act.verb == .pause || act.verb == .resume { toggle(x) } else { ConsoleDo.bundle(act.verb, load(x), x.name, watch) } }
}

/// What the choices do, apart from pausing, which belongs to `Watch`.
@MainActor enum ConsoleDo {
    static func bundle(_ v: ConsoleAct.Verb, _ a: AppLoad?, _ name: String, _ watch: Watch) {
        switch v {
        case .ask: if let g = ConsoleAsk.first() { watch.ask(g, "What is '\(Words.clean(name, 60))' doing, and is it using more than it should?", about: name) }
        case .finder: if let f = a?.bundlePath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) }
        case .protect: watch.protect(name, true)
        case .allow: watch.protect(name, false)
        default: break
        }
    }
    /// Politely, so it can offer to save. A paused app has to wake up first, and its card does that.
    static func quit(_ a: AppLoad) {
        if let h = AppDelegate.watch.paused.first(where: { $0.name == a.name }) { AppDelegate.watch.quit(h); return }
        guard let f = a.bundlePath, !AppDelegate.watch.demo else { return }
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == f }.forEach { $0.terminate() }
    }
}

/// Microphone, screen, camera, keyboard: who has it now, or who had it at that moment.
struct ConsoleSenses: View {
    @ObservedObject var watch: Watch
    let at: Date?
    @Environment(\.palette) private var p
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 8) {
            GridRow { tile(.microphone).frame(maxWidth: .infinity, alignment: .leading); tile(.screen).frame(maxWidth: .infinity, alignment: .leading) }
            GridRow { tile(.camera).frame(maxWidth: .infinity, alignment: .leading); tile(.keyboard).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
    private func text(_ s: Sense) -> (who: String, how: String, on: Bool) {
        let verb = s == .microphone ? "listening" : s == .keyboard ? "following it" : "watching"
        if let t = at {
            guard s != .keyboard, watch.privacyWorks, Calendar.current.isDateInToday(t) else { return ("Not recorded", "back then", false) }
            let who = watch.today.spans.filter { $0.uses == s && Double($0.from) - 5 <= t.timeIntervalSince1970 && Double($0.to) + 5 >= t.timeIntervalSince1970 }.map(\.app)
            return who.isEmpty ? ("Nobody", verb + " then", false) : (Words.list(Array(Set(who)).sorted()), verb + " then", true)
        }
        let who = watch.access.filter { $0.uses == s }.map(\.app)
        if !who.isEmpty { return (Words.list(who), s == .keyboard ? verb : verb + " now", s != .keyboard) }
        if s == .keyboard { return ("Nobody", verb, false) }
        guard watch.privacyWorks else { return ("Can't tell", "on this account", false) }
        return watch.today.users(s).first.map { ($0.app, "last at \($0.when.formatted(.dateTime.hour().minute()))", false) } ?? ("Not used", "today", false)
    }
    private func tile(_ s: Sense) -> some View {
        let t = text(s), name = s == .keyboard ? "Keyboard and mouse" : s.rawValue.capitalized
        return HStack(spacing: 9) {
            SenseMark(sense: s).stroke(t.on ? p.ground : p.ink, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 15, height: 15).frame(width: 28, height: 28).background(t.on ? p.ink : p.wash, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 0) { Text(t.who).fontWeight(.medium).lineLimit(1).truncationMode(.tail); Text(t.how).foregroundStyle(p.quiet).lineLimit(1).minimumScaleFactor(0.92) }.font(.system(size: 12.5))
        }.contentShape(Rectangle()).help("\(name): \(t.who), \(t.how)").contextMenu { Button("Change access…") { NSWorkspace.shared.open(s.settings) } }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue("\(t.who), \(t.how)").accessibilityAction(named: "Change access") { NSWorkspace.shared.open(s.settings) }
    }
}
