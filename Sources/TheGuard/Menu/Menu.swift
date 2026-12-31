import AppKit
import TheGuardCore
import SwiftUI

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
        MenuBody(watch: watch, state: state).frame(width: state.wide ? 645 : Self.width).focusEffectDisabled()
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
    @ObservedObject var feed: Feed
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    private var settle: Animation? { still ? nil : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.36) }

    init(watch: Watch, state: MenuState) { self.watch = watch; self.state = state; feed = watch.feed }

    /// Both sizes keep one order: who needs you, how much pressure there is, what holds the memory, who is watching, and what to do next.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.leading, 16).padding(.trailing, 12).padding(.top, 14)
            needs
            if state.wide {
                HStack(alignment: .top, spacing: 0) {
                    apps.frame(width: MenuPanel.width)
                    Color.clear.frame(width: 329).frame(minHeight: 350, idealHeight: 350, maxHeight: .infinity).overlay {
                        HStack(spacing: 0) {
                            Divider()
                            VStack(alignment: .leading, spacing: 0) { PressureMenu(watch: watch).padding(.horizontal, 16); overview }
                        }
                    }
                }.padding(.top, 6)
                Divider()
            } else { apps }
            senses.padding(.horizontal, 10).padding(.top, 8).zIndex(3)
            if watch.newer != nil { button(.update) { Label(watch.updateTitle, systemImage: "arrow.down.circle").font(.system(size: 12.5)) }.padding(.horizontal, 8).padding(.top, 4) }
            if state.extra { extras.padding(.horizontal, 8).padding(.top, 6).transition(.opacity) }
            footer.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 9)
        }.font(.system(size: 13)).animation(settle, value: state.key).animation(settle, value: state.day).animation(settle, value: state.extra)
            .background(Ground(color: NSColor(p.ground), dark: p.finish.isDark))
    }

    private var overview: some View {
        HStack {
            button(.connections) { Label("AI tools", systemImage: "link") }.accessibilityLabel(state.says(.connections))
            Spacer(minLength: 0)
            button(.agents) { Label("Open Agents", systemImage: "arrow.up.right.square") }.accessibilityLabel(state.says(.agents))
        }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 5).overlay(alignment: .top) { Divider() }
    }

    private var apps: some View {
        let rows = state.rows()
        return VStack(alignment: .leading, spacing: 0) {
            readings.padding(.horizontal, 8).padding(.top, 6).zIndex(2)
            if !state.wide, let l = state.link { pressure(l).padding(.horizontal, 8).padding(.top, 4) }
            Divider().padding(.horizontal, 16).padding(.top, 6)
            keyRow.padding(.leading, 16).padding(.trailing, 8).padding(.top, 9)
            if state.key { KeyPage().padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10).transition(.opacity) }
            scrolling(rows).zIndex(1)
        }
    }

    // MARK: agents

    @ViewBuilder private var needs: some View {
        let all = feed.needs, shown = state.needsShown
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { n in NeedRow(need: n, now: feed.now, show: { state.click(.need(n.id)) }, focused: state.cursor == .need(n.id)) }
                if all.count > shown.count { button(.allNeeds, SoftButton(height: 24)) { Text("\(all.count - shown.count) more in Agents").font(.system(size: 12, weight: .medium)) }.padding(.leading, 16) }
            }.padding(.horizontal, 10).padding(.vertical, 5).background(p.wash, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 10).padding(.top, 8)
                .accessibilityElement(children: .contain).accessibilityLabel(AgentNeed.title(all.count))
        }
    }
    /// The fullest context and the limit that runs out first. Large has all of them.
    private func pressure(_ l: MenuState.Spot) -> some View {
        Button { state.click(l) } label: {
            VStack(alignment: .leading, spacing: 9) {
                if let f = feed.fullest { Meter(title: "Context · \(f.row.name)", value: f.value, caption: "\(Int(f.value))% used") }
                if let t = PlanLimit.tightest(feed.limits, now: feed.now) { LimitMeter(limit: t, now: feed.now) }
                if feed.fullest == nil && feed.limits.isEmpty {
                    HStack { Text(l == .agents ? "Agents are running. Context isn\u{2019}t reported" : "Connect agents to see context and limits").foregroundStyle(p.quiet).lineLimit(1).minimumScaleFactor(0.85); Spacer(minLength: 4); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet) }.font(.system(size: 12.5))
                }
            }.padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(ring(l)).accessibilityLabel(state.says(l)).accessibilityHint("Opens Agents")
    }

    // MARK: the top

    @ViewBuilder private func ring(_ s: MenuState.Spot, _ r: Double = 8) -> some View { RoundedRectangle(cornerRadius: r).strokeBorder(p.ink, lineWidth: state.cursor == s ? 2 : 0) }
    private func button<L: View>(_ s: MenuState.Spot, _ b: SoftButton = SoftButton(), @ViewBuilder _ l: () -> L) -> some View {
        Button { state.click(s) } label: { l() }.buttonStyle(b).overlay(ring(s))
    }

    private var header: some View {
        let h = Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow, needs: feed.needs.count), ask = watch.alerts.first { if case .ask = $0.kind { return true }; return false }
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
            if let t = state.snoozedUntil { Text("Warnings are snoozed until \(MenuState.clock(t))").font(.system(size: 12.5)).foregroundStyle(p.quiet).padding(.top, 3) }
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
            .offers({ state.offer(s) }, facts: { state.facts(s) }) { state.anchor(s, $0) }
    }

    /// On rust, the lighter tile would leave brass too faint to read, so there the tile is darker instead.
    static func sunk(_ f: Finish, _ g: Rag) -> Bool { f == .rust && g != .green }

    private var senses: some View {
        let s = state.shown, now = state.users(s)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(MenuState.senses, id: \.self) { x in
                    // Filled means happening now. An app that may follow the keyboard can do so all day, so that one only turns bright.
                    let using = state.can(x) && !state.users(x).isEmpty, filled = using && x != .keyboard, spot = MenuState.Spot.sense(x)
                    Button { state.click(spot) } label: {
                        SenseMark(sense: x).stroke(filled ? p.ground : using || x == state.sense ? p.ink : p.quiet, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 15, height: 15).frame(width: 26, height: 26)
                            .background(filled ? p.ink : x == state.sense ? p.wash : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).overlay(ring(spot, 7).padding(-1)).onHover { state.point(at: $0 ? spot : nil) }
                        .accessibilityLabel(state.says(spot)).accessibilityAddTraits(x == state.sense ? .isSelected : []).offers({ state.offer(spot) }, facts: { state.facts(spot) }) { state.anchor(spot, $0) }
                }
                Button { state.click(.who) } label: {
                    HStack(spacing: 4) {
                        if !state.active.isEmpty { Circle().fill(p.heavy).frame(width: 6, height: 6) }
                        Text(state.accessTitle).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet).rotationEffect(.degrees(state.day ? 90 : 0)).frame(width: 11)
                    }.frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(SoftButton(full: true, height: 26, inset: 5)).overlay(ring(.who, 7)).accessibilityLabel(state.says(.who)).accessibilityHint(state.day ? "Closes the list" : "Shows active apps and recent access")
            }.frame(height: 34).padding(.horizontal, 4).background(p.wash, in: RoundedRectangle(cornerRadius: 9))
            if state.day {
                if state.sense == nil { accessList }
                else { today(s, now).padding(.horizontal, 10).padding(.vertical, 5) }
            }
        }
    }
    private var accessList: some View {
        let live = state.active
        let recent = watch.today.items.filter { $0.uses != .keyboard && !live.contains($0.app) }.sorted { $0.last > $1.last }
        let allowed = Set(state.users(.keyboard).map(\.app)).sorted()
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !watch.privacyWorks { Text("Live monitoring unavailable").foregroundStyle(p.quiet) }
                else if live.isEmpty { Text("No active capture detected").foregroundStyle(p.quiet) }
                ForEach(live, id: \.self) { name in
                    let uses = watch.access.filter { $0.app == name && $0.uses != .keyboard }
                    accessRow(name, uses.map { $0.uses.rawValue.capitalized }.sorted().joined(separator: " · "), uses.first?.uses ?? .screen, true)
                }
                if !allowed.isEmpty {
                    Divider()
                    Text("Keyboard and mouse · permission only").foregroundStyle(p.quiet)
                    ForEach(allowed, id: \.self) { name in accessRow(name, "Allowed", .keyboard, false) }
                }
                if !recent.isEmpty {
                    Divider()
                    Text("Earlier today").foregroundStyle(p.quiet)
                    ForEach(recent) { d in accessRow(d.app, d.uses.rawValue.capitalized + " · " + MenuState.clock(d.when), d.uses, false) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 10)
        }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 206).fixedSize(horizontal: false, vertical: true)
         .font(.system(size: 12))
    }

    private func accessRow(_ name: String, _ detail: String, _ target: Sense, _ live: Bool) -> some View {
        HStack(spacing: 9) {
            AppPicture(path: state.path(name), size: 25)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(name).lineLimit(1).fontWeight(.medium)
                    if Privacy.isAI(name) { AITag() }
                }
                Text(detail).foregroundStyle(p.quiet).font(.system(size: 11.5))
            }
            Spacer(minLength: 0)
            if live { Text("Now").foregroundStyle(p.heavy) }
            Button { NSWorkspace.shared.open(target.settings) } label: {
                Image(systemName: "gearshape").frame(width: 24, height: 24).background(p.wash, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Open " + target.rawValue + " settings for " + name)
        }.accessibilityElement(children: .contain)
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

    /// Large keeps the pressure column's height beside the list, so there the list never shrinks to less.
    @ViewBuilder private func scrolling(_ rows: [MenuState.Row]) -> some View {
        let h = (rows.last.map { $0.top + $0.height + $0.gap } ?? 60) + 2, room = max(state.wide ? 232 : 72, (NSScreen.main?.visibleFrame.height ?? 900) - 350 - (state.day ? 220 : 0) - (state.key ? 115 : 0) - (state.extra ? 66 : 0) - Double(state.needsShown.count) * 44)
        let height = state.grouped && !state.wide ? min(room, 236) : room
        if h > height { ScrollViewReader { r in ScrollView { list(rows, h) }.frame(height: height).onChange(of: state.cursor) { _, c in if let c { r.scrollTo(c) } } } } else { list(rows, h) }
    }
    private func list(_ rows: [MenuState.Row], _ h: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty { Text("Looking\u{2026}").foregroundStyle(p.quiet).frame(maxWidth: .infinity, minHeight: 56) }
            ForEach(rows) { row($0).padding(.top, $0.lead).padding(.bottom, $0.gap).id($0.spot).transition(still ? .identity : .opacity) }
        }.padding(.top, rows.isEmpty ? 0 : 4).padding(.bottom, 2).frame(width: MenuPanel.width, height: h, alignment: .top)
            .background(alignment: .topLeading) { LineField(lines: lines(rows), model: state.lines, visible: watch.popoverOpen).frame(width: MenuPanel.width, height: h) }
            .background(alignment: .topLeading) { ZStack(alignment: .topLeading) { ForEach(MenuState.trays(rows)) { t in      // without a stack of their own, macOS centers them on each other
                 GroupTray().frame(width: MenuPanel.width - 16, height: t.height).offset(x: 8, y: t.top).transition(still ? .identity : .opacity) } } }
            .contentShape(Rectangle()).onContinuousHover { if case .active(let q) = $0 { state.move(q, rows) } else { state.move(nil, rows) } }
            .animation(settle, value: rows.map { "\($0.id)\(Int($0.height))" })
    }
    private func lines(_ rows: [MenuState.Row]) -> [LineSpec] {
        var out: [LineSpec] = []
        for r in rows {
            func spec(_ id: String, _ y: Double, _ w: Double, _ c: Color) -> LineSpec { LineSpec(id: id, from: CGPoint(x: 16 + r.inset, y: y), to: CGPoint(x: MenuPanel.width - 16, y: y), width: w, color: c, swing: Lines.swing(load: Double(r.load)), glides: true) }
            let lit = state.hover == r.spot, dim = !lit && state.hover.map { h in rows.contains { $0.spot == h } } == true ? 0.4 : 1.0
            switch r.kind {
            case .app(let a):
                var l = spec(r.id, r.line, r.width, (lit ? p.ink : a.paused ? p.line : a.rag != .green ? p.color(a.rag) : a.memory_mb > 1024 || r.load > 4 ? p.strong : p.line).opacity(dim)); l.start = r.start.map { CGFloat($0) }
                l.felt = a.paused; l.feltAt = (278.0 - r.inset) / (284 - r.inset); l.feltColor = p.felt; l.bead = !state.beads(a).isEmpty; l.beadColor = p.ink; if a.rag == .red { l.beadRim = p.ground }; l.height = 44
                if state.isOpen(a), watch.trend.count > 2, let top = watch.trend.max(), top > 0 { l.trend = watch.trend.map { Double($0) / Double(top) } }
                out.append(l)
            case .group(_, let apps, let open):
                if !open { var l = spec(r.id, r.line, r.width, (lit ? p.ink : p.strong).opacity(0.9 * dim)); l.strands = min(6, apps.count); l.swing *= 0.8; l.bead = apps.contains { !state.beads($0).isEmpty }; l.beadColor = p.ink; out.append(l) }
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
            }.padding(.top, 2).padding(.leading, 16 + r.inset).padding(.trailing, 8).frame(height: 31)
            if open { details(a).padding(.leading, 16 + r.inset).padding(.trailing, 16).padding(.top, 61 + max(0, r.width - 7)).transition(.opacity) }
        }.frame(width: MenuPanel.width, height: r.height, alignment: .top).overlay(ring(spot).padding(.leading, 8 + r.inset).padding(.trailing, 8).padding(.bottom, 1).allowsHitTesting(false))
            .overlay(RightClick(dark: p.finish.isDark, offer: { state.offer(spot) }, facts: { state.facts(spot) }, made: { state.anchor(spot, $0) }).accessibilityHidden(true))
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
                if !open { HStack(spacing: -4) { ForEach(apps.prefix(4)) { a in AppPicture(path: a.bundlePath, size: 15).background(p.ground, in: RoundedRectangle(cornerRadius: 5).inset(by: -1.5)) } } }      // open, they are listed underneath
                Spacer(minLength: 6)
                if held { Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(p.felt) } else if worst != .green { Image(systemName: worst.symbol).font(.system(size: 8)).foregroundStyle(p.color(worst)) }
                Text(state.by.total(apps)).font(.system(size: 12.5)).foregroundStyle(p.quiet).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 28).padding(.leading, -5)
            }.padding(.top, 2).padding(.leading, 16).padding(.trailing, 8).frame(height: 31).contentShape(Rectangle())
        }.buttonStyle(.plain).frame(height: 36, alignment: .top).overlay(ring(r.spot).padding(.horizontal, 8).padding(.bottom, 1))
            .accessibilityLabel("\(g.title), \(apps.count == 1 ? "1 app" : "\(apps.count) apps"), \(state.by.total(apps))\(held ? ", one is paused" : worst == .green ? "" : ", " + worst.word)").accessibilityHint(open ? "Closes" : "Opens")
            .offers({ state.offer(r.spot) }, facts: { state.facts(r.spot) }) { state.anchor(r.spot, $0) }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            button(.console) { Text("Console") }.help("Now, agents and history")
            button(.snooze) { Text(state.snoozed ? "Unsnooze" : "Snooze") }.help(state.snoozed ? "Hear warnings again" : "No warnings for an hour. Emergencies still get through.")
            button(.settings) { Text("Settings") }
            Spacer(minLength: 0)
            Text(Watch.version).font(.system(size: 11.5, weight: .regular)).foregroundStyle(p.quiet).monospacedDigit().lineLimit(1).fixedSize().padding(.trailing, 2).help("TheGuard \(Watch.version)").accessibilityLabel("TheGuard version \(Watch.version)")
            if state.canExpand || state.wide {
                button(.size) { Image(systemName: state.wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 11)).frame(width: 14) }
                    .help(state.wide ? "Smaller" : "Larger, with subscription and sessions").accessibilityLabel(state.says(.size)).offers({ [] }, made: { state.anchor(.size, $0) })
            }
            button(.extra) { Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 14) }.help("Feedback, strings and quit").accessibilityLabel(state.says(.extra))
        }.font(.system(size: 12.5, weight: .medium))
    }
    private var extras: some View {
        VStack(spacing: 0) {
            if state.linksSetup || watch.newer == nil {
                HStack(spacing: 2) {
                    if state.linksSetup { button(.connections) { Text("AI tools") }.help("Connect agent apps and usage sources").accessibilityLabel(state.says(.connections)) }
                    Spacer(minLength: 0)
                    if watch.newer == nil { button(.update) { Text(watch.updateTitle) }.disabled(watch.checkingVersion).help("TheGuard " + Watch.version + ". Checks GitHub for a stable release").accessibilityLabel(watch.updateTitle + ", installed version " + Watch.version) }
                }
            }
            common
        }.font(.system(size: 12.5, weight: .medium)).padding(.vertical, 2).background(p.wash, in: RoundedRectangle(cornerRadius: 9))
    }
    private var common: some View {
        HStack(spacing: 2) {
            button(.feedback) { Text("Send feedback") }.help("Report an issue or suggest an idea")
            button(.sound) { Label(LineSound.on ? "Strings on" : "Strings off", systemImage: LineSound.on ? "speaker.wave.2.fill" : "speaker.slash.fill") }.help(LineSound.on ? "Strings sound when you touch them. Click to turn it off." : "Strings are quiet. Click to hear them when you touch them.").accessibilityLabel("Strings sound when you touch them").accessibilityValue(LineSound.on ? "on" : "off")
            Spacer(minLength: 0)
            button(.quit) { Text("Quit") }.help("Resumes anything that is paused")
        }
    }
}
