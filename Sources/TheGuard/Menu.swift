import AppKit
import TheGuardCore
import SwiftUI

extension Rag {
    /// A different shape each, for anyone who can't tell the colours apart.
    var symbol: String { switch self { case .green: return "circle.fill"; case .amber: return "triangle.fill"; case .red: return "octagon.fill" } }
    var word: String { switch self { case .green: return "light"; case .amber: return "heavy"; case .red: return "very heavy" } }
}

enum Measure: Hashable, CaseIterable {
    case memory, cpu, gpu
    var title: String { switch self { case .memory: return "Memory"; case .cpu: return "CPU"; case .gpu: return "GPU" } }
    func of(_ a: AppLoad) -> Int { switch self { case .memory: return a.memory_mb; case .cpu: return a.cpu_percent; case .gpu: return a.gpu_percent } }
    func total(_ a: [AppLoad]) -> String { let n = a.reduce(0) { $0 + of($1) }; return self == .memory ? Words.size(UInt64(n) << 20) : "\(min(100, n))%" }
    func word(_ a: AppLoad) -> String { self == .memory ? Words.size(UInt64(a.memory_mb) << 20) : "\(of(a))%" }
}

/// The four senses, drawn with the same round line as everything else. On a 16-point square.
struct SenseMark: Shape {
    let sense: Sense
    func path(in r: CGRect) -> Path {
        var p = Path(); func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Double) { p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: c, height: c)) }
        func line(_ q: CGPoint...) { p.move(to: q[0]); q.dropFirst().forEach { p.addLine(to: $0) } }
        switch sense {
        case .camera: box(1.6, 4.3, 8.6, 7.4, 1); line(at(10.2, 7.2), at(14.2, 4.9), at(14.2, 11.1), at(10.2, 8.8))
        case .screen: box(1.6, 3, 12.8, 8.4, 1); line(at(5.8, 14), at(10.2, 14))
        case .keyboard: box(1.4, 4, 13.2, 8, 1); for x in [4.2, 6.8, 9.3, 11.8] { line(at(x, 6.8), at(x + 0.1, 6.8)) }; line(at(5.6, 9.4), at(10.4, 9.4))
        default: box(5.9, 1.8, 4.2, 7.8, 2.1); p.move(to: at(3.6, 7.3)); p.addArc(center: at(8, 7.3), radius: 4.4, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true); line(at(8, 11.7), at(8, 14.2))
        }
        return p.applying(CGAffineTransform(scaleX: r.width / 16, y: r.height / 16).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)))
    }
}

/// A quiet button. It shows itself when pointed at.
struct SoftButton: ButtonStyle {
    var edge = false, full = false, height = 28.0, inset = 8.0
    @State private var over = false
    @Environment(\.palette) private var p
    func makeBody(configuration c: Configuration) -> some View {
        c.label.lineLimit(1).fixedSize(horizontal: !full, vertical: false).padding(.horizontal, inset).frame(minWidth: 28).frame(maxWidth: full ? .infinity : nil).frame(height: height)
            .background(p.ink.opacity(over ? p.finish.colors.wash : 0), in: RoundedRectangle(cornerRadius: 7))
            .overlay { if edge { RoundedRectangle(cornerRadius: 8).strokeBorder(p.edge) } }.opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()).onHover { over = $0 }
    }
}

struct MenuPanel: View {
    @ObservedObject var watch: Watch
    var openSettings: () -> Void, close: () -> Void
    @StateObject private var state: MenuState
    @Environment(\.accessibilityReduceMotion) private var still
    static let width = 316.0

    init(watch: Watch, openSettings: @escaping () -> Void = {}, close: @escaping () -> Void = {}, state: MenuState? = nil) {
        self.watch = watch; self.openSettings = openSettings; self.close = close; _state = StateObject(wrappedValue: state ?? MenuState(watch))
    }
    var body: some View {
        MenuBody(watch: watch, state: state).frame(width: Self.width).focusEffectDisabled()
            .background(KeyCatcher { state.press($0, back: $1) })
            .background(Seen { on in watch.popoverOpen = on; if !on && !watch.demo { watch.open = nil; state.reset() } })
            .finished(critical: watch.level == .critical)
            .animation(still ? nil : .easeInOut(duration: 0.4), value: watch.level)
            .onAppear { state.openSettings = openSettings; state.close = close; Offers.agents = Agent.installed() }
    }
}

struct MenuBody: View {
    @ObservedObject var watch: Watch
    @ObservedObject var state: MenuState
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    private var settle: Animation? { still ? nil : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.36) }

    var body: some View {
        let rows = state.rows()
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.leading, 16).padding(.trailing, 12).padding(.top, 14)
            readings.padding(.horizontal, 8).padding(.top, 10).zIndex(3)
            senses.padding(.leading, 11).padding(.trailing, 8).padding(.top, 7).zIndex(2)
            keyRow.padding(.leading, 16).padding(.trailing, 8).padding(.top, 9)
            if state.key { KeyPage().padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10).transition(.opacity) }
            scrolling(rows).zIndex(1)
            if let v = watch.newer { Button { NSWorkspace.shared.open(Updates.page) } label: { Label("Version \(v) is available", systemImage: "arrow.down.circle").font(.system(size: 12.5)) }.buttonStyle(SoftButton()).padding(.horizontal, 8).padding(.top, 4) }
            footer.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 9)
        }.font(.system(size: 13)).background(Ground(color: NSColor(p.ground), dark: p.finish.isDark)).animation(settle, value: state.key).animation(settle, value: state.day)
    }

    // MARK: the top

    @ViewBuilder private func ring(_ s: MenuState.Spot, _ r: Double = 8) -> some View { RoundedRectangle(cornerRadius: r).strokeBorder(p.ink, lineWidth: state.cursor == s ? 2 : 0) }
    private func button<L: View>(_ s: MenuState.Spot, _ b: SoftButton = SoftButton(), @ViewBuilder _ l: () -> L) -> some View {
        Button { state.click(s) } label: { l() }.buttonStyle(b).overlay(ring(s))
    }

    private var header: some View {
        let h = Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow), ask = watch.alerts.first { if case .ask = $0.kind { return true }; return false }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(ask?.message.title ?? h.title).font(.system(size: 18, weight: .medium)).fixedSize(horizontal: false, vertical: true).padding(.top, 3).help(h.body).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let a = Offers.agent {
                    button(.ask, SoftButton(edge: true, inset: 12)) { Text("Ask").font(.system(size: 12.5, weight: .medium)) }.accessibilityLabel("Ask \(a.name)").help("Asks \(a.name). " + Offers.sends)
                        .contextMenu { Section("Sends app names, readings and reports to its maker") { ForEach(Offers.agents) { x in Button("Ask \(x.name)") { watch.ask(x, "How is my Mac doing?") } } } }
                }
            }
            if ask != nil || watch.level == .critical { Text(ask?.message.body ?? h.body).foregroundStyle(p.quiet).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.trailing, 4) }
            if let ask, case .ask(let r) = ask.kind {       // here as well as on the card, where the keyboard can reach it
                HStack(spacing: 8) {
                    Button { state.click(.deny) } label: { Text("Don\u{2019}t allow").frame(maxWidth: .infinity) }.buttonStyle(PlainButton(prominent: true)).overlay(ring(.deny, 9).padding(-3))
                    Button { state.click(.allow) } label: { Text(r.verb == "pause" ? "Pause" : "Resume").frame(maxWidth: .infinity) }.buttonStyle(PlainButton()).overlay(ring(.allow, 9))
                }.padding(.top, 14).padding(.bottom, 2).padding(.trailing, 4)
            }
        }
    }

    private var readings: some View {
        let r = watch.reading, heat = min(3, max(0, r.heat)), used = r.usedPercent
        return HStack(spacing: 4) {
            reading(.reading(.memory), "\(used)%", r.pressure >= 4 || r.freePercent <= 6 ? .red : r.pressure >= 2 || r.freePercent <= 15 ? .amber : .green)
            reading(.reading(.cpu), "\(Int(r.cpu))%", r.cpu >= 90 ? .amber : .green)
            reading(.reading(.gpu), "\(Int(r.gpu))%", r.gpu >= 95 ? .amber : .green)
            reading(.heat, ["Cool", "Warm", "Hot", "Too hot"][heat], heat == 3 ? .red : heat == 2 ? .amber : .green)
        }
    }
    private func reading(_ s: MenuState.Spot, _ word: String, _ g: Rag) -> some View {
        var name = "Heat", on = false; if case .reading(let m) = s { name = m.title; on = state.by == m }
        let c = g != .green ? p.color(g) : on ? p.ink : p.quiet
        return Button { state.click(s) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(word).font(.system(size: 22, weight: .light)).tracking(-0.5).monospacedDigit().lineLimit(1).fixedSize().modifier(Rolling())
                HStack(spacing: 4) { Text(name).font(.system(size: 11.5)); if g != .green { Image(systemName: g.symbol).font(.system(size: 7)) } }
            }.foregroundStyle(c).padding(.leading, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                .background(on ? Self.sunk(p.finish, g) ? p.deep : p.wash : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(ring(s)).onHover { state.point(at: $0 ? s : nil) }
            .accessibilityLabel(name).accessibilityValue(state.says(s) + (g == .green ? "" : ", needs attention")).accessibilityAddTraits(on ? .isSelected : [])
            .offers({ state.offer(s) }) { state.anchor(s, $0) }
            .overlay(alignment: .bottomLeading) { if state.hover == s, let n = state.note(s) { NoteCard(note: n).fixedSize().offset(x: s == .heat ? -170 : s == .reading(.gpu) ? -130 : 0, y: n.height + 4) } }
    }

    /// On rust, the lighter tile would leave brass too faint to read, so there the tile is darker instead.
    static func sunk(_ f: Finish, _ g: Rag) -> Bool { f == .rust && g != .green }

    private var senses: some View {
        let s = state.shown, now = state.users(s), last = watch.today.users(s).first
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(MenuState.senses, id: \.self) { x in
                    // Filled means happening now. An app that may follow the keyboard can do so all day, so that one only turns bright.
                    let using = !state.users(x).isEmpty, filled = using && x != .keyboard, spot = MenuState.Spot.sense(x)
                    Button { state.click(spot) } label: {
                        SenseMark(sense: x).stroke(filled ? p.ground : using || x == s ? p.ink : p.quiet, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 15, height: 15).frame(width: 26, height: 26)
                            .background(filled ? p.ink : x == s ? p.wash : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).overlay(ring(spot, 7).padding(-1)).onHover { state.point(at: $0 ? spot : nil) }
                        .accessibilityLabel(state.says(spot)).accessibilityAddTraits(x == s ? .isSelected : []).offers({ state.offer(spot) }) { state.anchor(spot, $0) }
                        .overlay(alignment: .bottomLeading) { if state.hover == spot, let n = state.note(spot) { NoteCard(note: n).fixedSize().offset(x: -4, y: n.height + 4) } }
                }
                Button { state.click(.who) } label: {
                    HStack(spacing: 4) {
                        Text(state.sentence(s)).font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.88).layoutPriority(1); Spacer(minLength: 0)
                        Text(now.isEmpty ? last.map { MenuState.clock($0.when) } ?? "" : s == .keyboard ? "" : "now").font(.system(size: 12)).foregroundStyle(p.quiet).monospacedDigit().fixedSize()
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet).rotationEffect(.degrees(state.day ? 90 : 0)).frame(width: 11)
                    }.frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(SoftButton(full: true, height: 26, inset: 5)).overlay(ring(.who, 7)).accessibilityLabel(state.says(.who)).accessibilityHint(state.day ? "Closes the list" : "Shows everyone who used it today")
            }.frame(height: 32)
            if state.day { today(s, now).padding(.leading, 5).padding(.trailing, 5).padding(.top, 4).padding(.bottom, 6).transition(.opacity) }
        }
    }
    /// Everyone who used it today, when someone opens it. Whoever is using it now comes first.
    private func today(_ s: Sense, _ now: [Access]) -> some View {
        let l = state.day(s), names = Set(now.map(\.app))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(l.prefix(6)) { d in let on = names.contains(d.app)
                HStack(spacing: 9) {
                    AppPicture(path: state.path(d.app), size: 17); Text(d.app).fontWeight(on ? .medium : .regular).lineLimit(1).truncationMode(.middle); if d.ai { AITag() }; Spacer(minLength: 6)
                    Text(s == .keyboard ? "allowed" : on ? "now" : (d.count > 1 ? "\(d.count) times, " : "") + MenuState.clock(d.when)).foregroundStyle(on ? p.ink : p.quiet).monospacedDigit()
                }.frame(height: 26).accessibilityElement(children: .combine)
            }
            HStack(spacing: 6) {
                Text(!state.can(s) ? "This account can\u{2019}t tell" : s == .keyboard ? l.isEmpty ? "No app can follow it" : "Can see what you type" : l.isEmpty ? "Nobody has used it today" : l.count > 6 ? "and \(l.count - 6) more today" : "Everyone today").foregroundStyle(p.quiet); Spacer()
                button(.access, SoftButton(height: 24)) { Text("Change access").fontWeight(.medium) }.padding(.trailing, -4)
            }.frame(height: 28)
        }.font(.system(size: 12.5))
    }

    /// The short key is always here. The full one opens under it.
    private var keyRow: some View {
        HStack(spacing: 6) {
            Glimpse(spot: .short).frame(width: 22, height: 10); Text("Memory"); Glimpse(spot: .wave).frame(width: 22, height: 10).padding(.leading, 8); Text("Work"); Spacer(minLength: 0)
            button(.key, SoftButton(height: 24)) { Text(state.key ? "Hide key" : "Key").foregroundStyle(p.ink).fontWeight(.medium) }.accessibilityHint("What the lines mean")
            button(.kinds, SoftButton(height: 24)) { Text(state.grouped ? "One list" : "By kind").foregroundStyle(p.ink).fontWeight(.medium) }.padding(.leading, -6)
        }.font(.system(size: 12)).foregroundStyle(p.quiet)
    }

    // MARK: the list

    @ViewBuilder private func scrolling(_ rows: [MenuState.Row]) -> some View {
        let h = (rows.last.map { $0.top + $0.height } ?? 60) + 2, room = (NSScreen.main?.visibleFrame.height ?? 900) - 300
        if h > room { ScrollViewReader { r in ScrollView { list(rows, h) }.frame(height: room).onChange(of: state.cursor) { _, c in if let c { r.scrollTo(c) } } } } else { list(rows, h) }
    }
    private func list(_ rows: [MenuState.Row], _ h: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty { Text("Looking\u{2026}").foregroundStyle(p.quiet).frame(maxWidth: .infinity, minHeight: 56) }
            ForEach(rows) { row($0).id($0.spot).transition(still ? .identity : .opacity) }
        }.padding(.top, rows.isEmpty ? 0 : 4).padding(.bottom, 2).frame(width: MenuPanel.width, height: h, alignment: .top)
            .background(alignment: .topLeading) { LineField(lines: lines(rows), model: state.lines, visible: watch.popoverOpen).frame(width: MenuPanel.width, height: h) }
            .overlay(alignment: .topLeading) { note(rows, h) }
            .contentShape(Rectangle()).onContinuousHover { if case .active(let q) = $0 { state.move(q, rows) } else { state.move(nil, rows) } }
            .animation(settle, value: rows.map { "\($0.id)\(Int($0.height))" })
    }
    /// Under the line it explains, or above the row if there's no room under it. Never on it.
    @ViewBuilder private func note(_ rows: [MenuState.Row], _ h: Double) -> some View {
        if let s = state.hover, let r = rows.first(where: { r in r.spot == s || { if case .pause(let n) = s { return r.spot == .app(n) }; return false }() }), let n = state.note(s) {
            NoteCard(note: n).frame(width: MenuPanel.width - 32).offset(x: 16, y: MenuNote.top(r, n, h)).transition(.opacity)
        }
    }
    private func lines(_ rows: [MenuState.Row]) -> [LineSpec] {
        var out: [LineSpec] = []
        for r in rows {
            func spec(_ id: String, _ y: Double, _ w: Double, _ c: Color) -> LineSpec { LineSpec(id: id, from: CGPoint(x: 16, y: y), to: CGPoint(x: MenuPanel.width - 16, y: y), width: w, color: c, swing: Lines.swing(load: Double(r.load)), glides: true) }
            let lit = state.hover == r.spot, dim = !lit && state.hover.map { h in rows.contains { $0.spot == h } } == true ? 0.4 : 1.0
            switch r.kind {
            case .app(let a):
                var l = spec(r.id, r.line, r.width, (lit ? p.ink : a.paused ? p.line : a.rag != .green ? p.color(a.rag) : a.memory_mb > 1024 || r.load > 4 ? p.strong : p.line).opacity(dim)); l.start = r.start.map { CGFloat($0) }
                l.felt = a.paused; l.feltAt = 278.0 / 284; l.feltColor = p.felt; l.bead = !state.beads(a).isEmpty; l.beadColor = p.ink; if a.rag == .red { l.beadRim = p.ground }; l.height = 44
                if state.isOpen(a), watch.trend.count > 2, let top = watch.trend.max(), top > 0 { l.trend = watch.trend.map { Double($0) / Double(top) } }
                out.append(l)
            case .group(_, let apps, let open):
                if open { for i in 0..<min(4, max(2, apps.count)) { var l = spec("\(r.id)#\(i)", r.line + (Double(i) - Double(min(4, max(2, apps.count)) - 1) / 2) * 2.4, 1, p.strong.opacity(0.4 * dim)); l.swing = 0.12; l.start = r.line; out.append(l) } }
                else { var l = spec(r.id, r.line, r.width, (lit ? p.ink : p.strong).opacity(0.9 * dim)); l.strands = min(6, apps.count); l.swing *= 0.8; l.bead = apps.contains { !state.beads($0).isEmpty }; l.beadColor = p.ink; out.append(l) }
            case .more: break
            }
        }
        return out
    }

    @ViewBuilder private func row(_ r: MenuState.Row) -> some View {
        switch r.kind {
        case .app(let a): appRow(a, r)
        case .group(let g, let apps, let open): groupRow(g, apps, open, r)
        case .more(let n): button(.more) { Text(state.more ? "Show fewer" : "Show \(n) more").fontWeight(.medium) }.padding(.leading, 8).frame(height: 32)
        }
    }
    private func appRow(_ a: AppLoad, _ r: MenuState.Row) -> some View {
        let spot = r.spot, open = state.isOpen(a)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button { state.click(spot) } label: {
                    HStack(spacing: 9) {
                        AppPicture(path: a.bundlePath, size: 17).saturation(a.paused ? 0 : 1).opacity(a.paused ? 0.7 : 1)
                        Text(a.name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6)
                        if a.rag != .green, !a.paused { Image(systemName: a.rag.symbol).font(.system(size: 8)).foregroundStyle(p.color(a.rag)) }
                        Text(state.figure(a)).font(.system(size: 12.5)).foregroundStyle(p.quiet).monospacedDigit().lineLimit(1).fixedSize()
                    }.frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(state.says(spot)).accessibilityHint(open ? "Hides its last hour" : "Shows its last hour").accessibilityActions { ForEach(state.offer(spot).filter(\.on).reversed()) { x in Button(x.title) { x.run() } } }
                if a.paused || a.can_pause {
                    Button { state.click(.pause(a.name)) } label: { Image(systemName: a.paused ? "play.fill" : "pause.fill").font(.system(size: 10)).frame(width: 12) }.buttonStyle(SoftButton(height: 26))
                        .accessibilityLabel(state.says(.pause(a.name))).accessibilityHint(a.paused ? "" : "Its calls and downloads may drop")
                } else { Color.clear.frame(width: 28, height: 26).accessibilityHidden(true) }
            }.padding(.top, 2).padding(.leading, 16).padding(.trailing, 8).frame(height: 31)
            if open { details(a).padding(.horizontal, 16).padding(.top, 61 + max(0, r.width - 7)).transition(.opacity) }
        }.frame(width: MenuPanel.width, height: r.height, alignment: .top).overlay(ring(spot).padding(.horizontal, 8).padding(.bottom, 1).allowsHitTesting(false))
            .overlay(RightClick(dark: p.finish.isDark, offer: { state.offer(spot) }, made: { state.anchor(spot, $0) }).accessibilityHidden(true))
    }
    private func details(_ a: AppLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(watch.trend.count > 2 ? "Last hour, highest \(Words.size(UInt64(watch.trend.max() ?? 0) << 20))" : "Its last hour isn\u{2019}t known yet").foregroundStyle(p.quiet).frame(height: 17)
            VStack(alignment: .leading, spacing: 2) { ForEach(state.story(a), id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } }.padding(.top, 6)
            HStack(spacing: 6) {
                ForEach(state.offer(.app(a.name)).filter { $0.on && ($0.deed == .ask || $0.deed == .neverPause || $0.deed == .quit && a.paused) }) { x in
                    Button(x.deed == .ask ? "Ask about it" : x.title) { x.run() }.buttonStyle(SoftButton(height: 26)).fontWeight(.medium).help(x.tip)
                }
            }.padding(.top, 7).padding(.leading, -8)
        }.font(.system(size: 12))
    }
    private func groupRow(_ g: AppGroup, _ apps: [AppLoad], _ open: Bool, _ r: MenuState.Row) -> some View {
        let worst = apps.map(\.rag).max() ?? .green, held = apps.contains(where: \.paused)
        return Button { state.click(r.spot) } label: {
            HStack(spacing: 9) {
                Text(g.title).fontWeight(.semibold).lineLimit(1)
                HStack(spacing: -4) { ForEach(apps.prefix(4)) { a in AppPicture(path: a.bundlePath, size: 15).background(p.ground, in: RoundedRectangle(cornerRadius: 5).inset(by: -1.5)) } }
                Spacer(minLength: 6)
                if held { Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(p.felt) } else if worst != .green { Image(systemName: worst.symbol).font(.system(size: 8)).foregroundStyle(p.color(worst)) }
                Text(state.by.total(apps)).font(.system(size: 12.5)).foregroundStyle(p.quiet).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 28).padding(.leading, -5)
            }.padding(.top, 2).padding(.leading, 16).padding(.trailing, 8).frame(height: 31).contentShape(Rectangle())
        }.buttonStyle(.plain).frame(height: 36, alignment: .top).overlay(ring(r.spot).padding(.horizontal, 8).padding(.bottom, 1))
            .accessibilityLabel("\(g.title), \(apps.count == 1 ? "1 app" : "\(apps.count) apps"), \(state.by.total(apps))\(held ? ", one is paused" : worst == .green ? "" : ", " + worst.word)").accessibilityHint(open ? "Closes" : "Opens")
            .offers({ state.offer(r.spot) }) { state.anchor(r.spot, $0) }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            button(.console) { Text("Console") }.help("Reports and history")
            button(.snooze) { Text(state.snoozed ? "Unsnooze" : "Snooze") }.help("No warnings for an hour. Emergencies still get through.")
            Spacer()
            button(.settings) { Text("Settings") }
            button(.quit) { Text("Quit") }.help("Resumes anything that is paused")
        }.font(.system(size: 12.5, weight: .medium))
    }
}

enum MenuNote {
    /// Where the note goes in the list: under the row's line, or above the row when the list ends too soon.
    static func top(_ r: MenuState.Row, _ n: Note, _ list: Double) -> Double { r.top + r.height + 3 + n.height > list + 40 ? r.top - n.height - 3 : r.top + r.height + 3 }
}

struct NoteCard: View {
    let note: Note
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(note.lines, id: \.text) { l in HStack(spacing: 10) { Glimpse(note: l.sign).frame(width: 34, height: 14); Text(l.text).lineLimit(1) }.frame(height: 20) }
            Text(note.hint).font(.system(size: 12)).foregroundStyle(p.quiet).lineLimit(1).padding(.top, 3).frame(height: 21)
        }.font(.system(size: 12.5)).padding(.horizontal, 12).padding(.vertical, 9.5).frame(maxWidth: .infinity, alignment: .leading)
            .background(p.card, in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.28), radius: 12, y: 6).allowsHitTesting(false).accessibilityHidden(true)      // VoiceOver already heard it from the row
    }
}

/// A small drawing of what a line can look like, for the key and the notes.
struct Glimpse: View {
    enum Spot { case short, thick, wave, heavy, veryHeavy, felt, bead, twist }
    var spot: Spot?, note: Note.Sign?
    init(spot: Spot) { self.spot = spot }
    init(note: Note.Sign) { self.note = note }
    @Environment(\.palette) private var p
    var body: some View {
        Canvas { c, s in
            let m = s.height / 2
            func flat(_ y: Double, _ w: Double, _ k: Color, inset: Double = 1) { var q = Path(); q.move(to: .init(x: inset + w / 2, y: y)); q.addLine(to: .init(x: s.width - inset - w / 2, y: y)); c.stroke(q, with: .color(k), style: .init(lineWidth: w, lineCap: .round)) }
            func wave(_ a: Double, _ turns: Double, _ w: Double = 1.4, shift: Double = 0) { var q = Path(); for i in 0...48 { let f = Double(i) / 48, z = CGPoint(x: 1 + (s.width - 2) * f, y: m - a * sin(f * turns * 2 * .pi + shift)); if i == 0 { q.move(to: z) } else { q.addLine(to: z) } }; c.stroke(q, with: .color(p.ink), style: .init(lineWidth: w, lineCap: .round)) }
            func felt() { c.fill(Path(roundedRect: CGRect(x: s.width / 2 - 5, y: m - 5.5, width: 10, height: 11), cornerRadius: 2.5), with: .color(p.felt)) }
            func bead(_ r: Double) { c.fill(Path(ellipseIn: CGRect(x: s.width / 2 - r, y: m - r, width: 2 * r, height: 2 * r)), with: .color(p.ink)) }
            switch spot {
            case .short: flat(2.5, 1, p.ink); flat(7, 4, p.ink)
            case .thick: flat(3, 1, p.ink); flat(11, 6, p.ink)
            case .wave: wave(m - 1.4, s.width > 40 ? 1.8 : 1.5, 1.3)
            case .heavy: flat(m, 4, p.heavy)
            case .veryHeavy: flat(m, 7, p.veryHeavy)
            case .felt: flat(m, 1.4, p.quiet); felt()
            case .bead: flat(m, 1.4, p.ink); bead(4)
            case .twist: wave(3, 1.6); wave(3, 1.6, shift: .pi)
            case nil: switch note {
                case .thick(let w): flat(m, w, p.ink)
                case .wave(let a): wave(a, 1.5)
                case .felt: flat(m, 1.4, p.quiet); felt()
                case .bead: flat(m, 1.2, p.ink); bead(3.5)
                default: flat(m, 1.4, p.ink) }
            }
        }.accessibilityHidden(true)
    }
}

private struct KeyPage: View {
    static let all: [(Glimpse.Spot, String)] = [(.thick, "Thicker holds more memory"), (.wave, "Moving is working"), (.heavy, "Heavy"), (.veryHeavy, "Very heavy"), (.felt, "Felt means paused"), (.bead, "A bead is watching or listening"), (.twist, "A twist is several apps of one kind")]
    var body: some View { VStack(alignment: .leading, spacing: 9) { ForEach(Self.all, id: \.1) { x in HStack(spacing: 14) { Glimpse(spot: x.0).frame(width: 58, height: 16); Text(x.1).font(.system(size: 12.5)) }.accessibilityElement(children: .combine) } } }
}

/// An app's own icon, or a plain gear for things that have none.
struct AppPicture: View {
    let path: String?, size: Double
    var body: some View { Group { if let i = appIcon(path) { Image(nsImage: i).resizable() } else { Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(2).foregroundStyle(.secondary) } }.frame(width: size, height: size).accessibilityHidden(true) }
}

/// Gives the popover, arrow and all, the menu's own colour.
struct Ground: NSViewRepresentable {
    let color: NSColor, dark: Bool
    final class V: NSView {
        let sheet = NSView(); var color = NSColor.clear, dark = true
        override func viewDidMoveToWindow() { lay() }
        func lay() {
            guard let c = window?.contentView, let f = c.superview, "\(type(of: f))".contains("Popover") else { return }
            if sheet.superview !== f { sheet.wantsLayer = true; sheet.frame = f.bounds; sheet.autoresizingMask = [.width, .height]; f.addSubview(sheet, positioned: .below, relativeTo: c) }
            sheet.layer?.backgroundColor = color.cgColor; window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.color = color; v.dark = dark; v.lay() }
}

struct AITag: View { var body: some View { Text("AI").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1).background(Color.primary.opacity(0.13), in: Capsule()).fixedSize().accessibilityLabel("AI app") } }
