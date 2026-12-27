import AppKit
import TheGuardCore
import SwiftUI

extension Rag {
    var color: Color { switch self { case .green: return .green; case .amber: return .orange; case .red: return .red } }
    /// A different shape each, for anyone who can't tell the colours apart.
    var symbol: String { switch self { case .green: return "circle.fill"; case .amber: return "triangle.fill"; case .red: return "octagon.fill" } }
    var word: String { switch self { case .green: return "light"; case .amber: return "heavy"; case .red: return "very heavy" } }
}
private func rag(_ l: Level) -> Rag { l == .calm ? .green : l == .warning ? .amber : .red }

struct RoundButton: ButtonStyle {
    var on = false
    @State private var over = false
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 9.5, weight: .semibold)).frame(width: 22, height: 22)
            .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : .primary)
            .background(on ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.primary.opacity(over ? 0.18 : 0.1)), in: Circle())
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: focused ? 2 : 0)).opacity(c.isPressed ? 0.6 : 1).contentShape(Circle()).onHover { over = $0 }
    }
}

enum Measure {
    case memory, cpu, gpu
    func of(_ a: AppLoad) -> Int { switch self { case .memory: return a.memory_mb; case .cpu: return a.cpu_percent; case .gpu: return a.gpu_percent } }
    func total(_ a: [AppLoad]) -> String { let n = a.reduce(0) { $0 + of($1) }; switch self { case .memory: return Words.size(UInt64(n) << 20); case .cpu: return "\(min(100, n))% CPU"; case .gpu: return "\(min(100, n))% GPU" } }
    func word(_ a: AppLoad) -> String { switch self { case .memory: return Words.size(UInt64(a.memory_mb) << 20); case .cpu: return "\(a.cpu_percent)% CPU"; case .gpu: return "\(a.gpu_percent)% GPU" } }
}

struct MenuPanel: View {
    @ObservedObject var watch: Watch
    var openSettings: () -> Void = {}
    var now = Date()
    @State private var more = false
    @State private var picked: Measure?
    @State private var sense: Sense?
    @AppStorage("grouped") private var grouped = false
    @AppStorage("openGroups") private var openGroups = ""
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            gauges.padding(.horizontal, 10).padding(.bottom, 8)
            waiting
            Divider()
            privacy.padding(.horizontal, 14).padding(.vertical, 6)
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text("Apps by \(by == .memory ? "memory" : by == .cpu ? "CPU" : "GPU")").font(.system(size: 11)).foregroundStyle(.secondary); Spacer()
                    Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { grouped.toggle() } } label: { Image(systemName: grouped ? "list.bullet" : "square.stack.3d.up").font(.system(size: 11)).frame(width: 22, height: 16).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).help(grouped ? "Show one list" : "Group by kind").accessibilityLabel(grouped ? "Show one list" : "Group by kind")
                }.padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 2)
                if grouped { groups } else { list }
            }.padding(.bottom, 5)
            Divider()
            if let v = watch.newer { Button { NSWorkspace.shared.open(Updates.page) } label: { HStack { Image(systemName: "arrow.down.circle"); Text("Version \(v) is available"); Spacer() }.font(.system(size: 12)).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(Color.accentColor).padding(.horizontal, 14).padding(.top, 9) }
            footer.padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 344)
        .animation(still ? nil : .snappy(duration: 0.2), value: watch.open).animation(still ? nil : .easeInOut(duration: 0.25), value: watch.paused.map(\.id))
        .background(Seen { on in watch.popoverOpen = on; if !on && !watch.demo { watch.open = nil; more = false; picked = nil; sense = nil } })
    }

    private var header: some View {
        let h = Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow), r = rag(watch.level)
        return HStack(spacing: 8) {
            Image(systemName: watch.paused.isEmpty ? watch.level.symbol : "pause.circle.fill").font(.system(size: 17)).foregroundStyle(watch.paused.isEmpty ? r.color : .orange)
                .modifier(Breathe(on: watch.level > .calm && watch.popoverOpen)).accessibilityHidden(true)
            Text(h.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(h.body)
            Spacer(minLength: 0)
            AskMenu(watch: watch, topic: "How is my Mac doing?", short: true)
        }
    }

    /// What the list is ranked by. Until someone picks, it follows whatever is under strain.
    private var by: Measure { picked ?? (watch.reading.freePercent > 15 && watch.reading.cpu >= 90 ? .cpu : watch.reading.freePercent > 15 && watch.reading.gpu >= 95 ? .gpu : .memory) }
    private func top(_ m: Measure) -> String { watch.apps.max { m.of($0) < m.of($1) }.map { m.of($0) > 0 ? " Most: \($0.name), \(m.word($0))." : "" } ?? "" }

    private var gauges: some View {
        let r = watch.reading, heat = min(3, max(0, r.heat))
        return HStack(spacing: 0) {
            Ring(name: "Memory", symbol: "memorychip", value: Double(100 - r.freePercent) / 100, word: "\(100 - r.freePercent)%", rag: r.pressure >= 4 || r.freePercent <= 6 ? .red : r.pressure >= 2 || r.freePercent <= 15 ? .amber : .green,
                 tip: "Memory in use: \(100 - r.freePercent)%.\(top(.memory)) Click to rank apps by memory.", picked: by == .memory) { picked = .memory }
            Spacer(minLength: 0)
            Ring(name: "CPU", symbol: "cpu", value: r.cpu / 100, word: "\(Int(r.cpu))%", rag: r.cpu >= 90 ? .amber : .green,
                 tip: "Processor: \(Int(r.cpu))% busy.\(top(.cpu)) A busy processor is slow, not dangerous. Click to rank apps by CPU.", picked: by == .cpu) { picked = .cpu }
            Spacer(minLength: 0)
            Ring(name: "GPU", symbol: "display", value: r.gpu / 100, word: "\(Int(r.gpu))%", rag: r.gpu >= 95 ? .amber : .green,
                 tip: "Graphics: \(Int(r.gpu))% busy.\(top(.gpu)) Click to rank apps by GPU.", picked: by == .gpu) { picked = .gpu }
            Spacer(minLength: 0)
            Ring(name: "Heat", symbol: "thermometer.medium", value: [0.15, 0.4, 0.75, 1][heat], word: ["Cool", "Warm", "Hot", "Too hot"][heat], rag: heat == 3 ? .red : heat == 2 ? .amber : .green,
                 tip: ["Temperature is normal.", "Warm. Normal when it's working.", "Hot. macOS is slowing things down to cool off.", "Too hot. Save your work and give it some air."][heat])
        }
    }

    /// Questions waiting for an answer are here as well as on the card, where the keyboard can reach them.
    @ViewBuilder private var waiting: some View {
        ForEach(watch.alerts) { a in
            if case .ask(let r) = a.kind {
                VStack(alignment: .leading, spacing: 7) {
                    Text(a.message.title).font(.system(size: 12.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(a.message.body).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack { Spacer(); Button(r.verb == "pause" ? "Pause" : "Resume") { watch.answer(a.id, r, true) }.buttonStyle(PlainButton()); Button("Don't Allow") { watch.answer(a.id, r, false) }.buttonStyle(PlainButton(prominent: true)) }
                }.padding(12).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
    }

    /// Now if it's in use, otherwise who was last today. Always there, so a glance is enough.
    private var privacy: some View {
        VStack(spacing: 1) { ForEach([Sense.microphone, .camera, .screen, .keyboard], id: \.self) { row($0) } }
            .animation(still ? nil : .easeInOut(duration: 0.2), value: sense)
    }
    private func names(_ a: [String]) -> String { a.count > 2 ? "\(a[0]), \(a[1]) and \(a.count - 2) more" : Words.list(a) }
    @ViewBuilder private func row(_ s: Sense) -> some View {
        let now = watch.access.filter { $0.uses == s }, day = watch.today.users(s), can = s == .keyboard || watch.privacyWorks, isOpen = sense == s, any = !now.isEmpty || !day.isEmpty
        let who = !can ? "Can't tell on this account" : !now.isEmpty ? names(now.map(\.app)) : day.first?.app ?? (s == .keyboard ? "Nobody following" : "Not used today")
        let time = !now.isEmpty ? "now" : day.first.map { $0.when.formatted(.dateTime.hour().minute()) } ?? ""
        VStack(spacing: 0) {
            Button { sense = isOpen ? nil : s } label: {
                HStack(spacing: 8) {
                    Image(systemName: s.symbol).font(.system(size: 10.5)).foregroundStyle(now.isEmpty ? Color.secondary : s.color).frame(width: 18).modifier(Breathe(on: !now.isEmpty && s != .keyboard && watch.popoverOpen))
                    Text(who).font(.system(size: 12)).foregroundStyle(any ? .primary : .secondary).lineLimit(1).truncationMode(.tail)
                    if (now.first?.ai ?? day.first?.ai) == true { AITag() }
                    Spacer(minLength: 6)
                    Text(time).font(.system(size: 11.5)).foregroundStyle(now.isEmpty || s == .keyboard ? Color.secondary : s.color).monospacedDigit()
                    if any { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0)) }
                }.padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!any).help(tip(s))
            .accessibilityLabel("\(s == .keyboard ? "Keyboard and mouse" : s.rawValue.capitalized): \(who) \(time)")
            if isOpen { VStack(spacing: 5) {
                ForEach(s == .keyboard ? now.map { DayUse(app: $0.app, uses: s, ai: $0.ai, count: 0, seconds: 0, last: 0) } : Array(day.prefix(6))) { d in
                    HStack(spacing: 6) {
                        Text(d.app).lineLimit(1); if d.ai { AITag() }; Spacer(minLength: 6)
                        if s != .keyboard { Text("\(d.count == 1 ? "once" : "\(d.count) times"), \(d.when.formatted(.dateTime.hour().minute()))").foregroundStyle(.secondary).monospacedDigit() }
                    }.font(.system(size: 11.5)).accessibilityElement(children: .combine)
                }
                HStack { Text(s == .keyboard ? "Can see what you type in any app" : "Today").foregroundStyle(.secondary); Spacer(); Button("Change Access") { NSWorkspace.shared.open(s.settings) }.buttonStyle(.plain).fontWeight(.medium) }.font(.system(size: 11.5))
            }.padding(.leading, 26).padding(.top, 2).padding(.bottom, 6) }
        }
    }
    private func tip(_ s: Sense) -> String { switch s { case .microphone: return "Who is using the microphone, or used it last today"; case .camera: return "Who is using the camera, or used it last today"; case .screen: return "Who is looking at the screen, or looked last today"; default: return "Apps that can follow your keyboard and mouse. Common for dictation, shortcuts and AI helpers" } }

    /// The same apps on shelves. Each shows its total, and opens like an accordion.
    private var groups: some View {
        let m = by, all = Dictionary(grouping: watch.apps) { AppGroup.of($0.name, path: $0.bundlePath) }, open = Set(openGroups.split(separator: ",").map(String.init))
        let order = all.keys.sorted { a, b in (a == .system ? 0 : 1, all[a]!.reduce(0) { $0 + m.of($1) }) > (b == .system ? 0 : 1, all[b]!.reduce(0) { $0 + m.of($1) }) }
        return VStack(spacing: 0) {
            ForEach(order, id: \.self) { g in
                let apps = all[g]!.sorted { (m.of($0), $0.memory_mb) > (m.of($1), $1.memory_mb) }, isOpen = open.contains(g.rawValue), worst = apps.map(\.rag).max() ?? .green, held = apps.contains(where: \.paused)
                Button { withAnimation(still ? nil : .snappy(duration: 0.22)) { openGroups = (isOpen ? open.subtracting([g.rawValue]) : open.union([g.rawValue])).sorted().joined(separator: ",") } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: g.symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 18)
                        Text(g.title).font(.system(size: 12.5, weight: .medium)); Text("\(apps.count)").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
                        Spacer(minLength: 6)
                        if held { Image(systemName: "pause.circle.fill").font(.system(size: 10)).foregroundStyle(.orange) } else if worst != .green { Image(systemName: worst.symbol).font(.system(size: 7.5)).foregroundStyle(worst.color) }
                        Text(m.total(apps)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 22)
                    }.padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(g.title), \(apps.count) apps, \(m.total(apps))\(held ? ", one is paused" : "")").accessibilityHint(isOpen ? "Closes" : "Opens")
                if isOpen { ForEach(apps.prefix(8)) { a in AppRow(watch: watch, app: a, by: m).padding(.leading, 12) } }
            }
        }
    }

    private var list: some View {
        // Paused apps first: they are waiting for an answer.
        // Then apps, and anything heavy. Quiet background services wait behind Show More.
        let quiet: (AppLoad) -> Bool = { !$0.can_pause && $0.rag == .green && ($0.bundlePath.map { Processes.isSystem($0 + "/") } ?? true) }
        let rest = watch.apps.filter { !$0.paused }, m = by, rank: ([AppLoad]) -> [AppLoad] = { $0.sorted { (m.of($0), $0.memory_mb) > (m.of($1), $1.memory_mb) } }
        let sorted = watch.apps.filter(\.paused) + rank(rest.filter { !quiet($0) || m.of($0) >= 10 && m != .memory }) + rank(rest.filter { quiet($0) && !(m.of($0) >= 10 && m != .memory) }), shown = Array(sorted.prefix(more ? 16 : 7))
        return VStack(spacing: 0) {
            if shown.isEmpty { Text("Looking…").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80) }
            ForEach(shown) { a in
                AppRow(watch: watch, app: a, by: m)
            }
            if sorted.count > 7 {
                Button(more ? "Show Fewer" : "Show More") { more.toggle() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.vertical, 8).frame(maxWidth: .infinity)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Console") { watch.openConsole() }.help("Crash reports and history")
            if let s = watch.snoozedUntil, s > now { Button("Unsnooze") { watch.snoozedUntil = nil } }
            else { Button("Snooze") { watch.snoozedUntil = Date().addingTimeInterval(3600) }.help("No warnings for an hour. Emergencies still get through.") }
            Spacer()
            Button("Settings") { openSettings() }
            Button("Quit") { NSApp.terminate(nil) }.help("Resumes anything that is paused")
        }.buttonStyle(.plain).font(.system(size: 12, weight: .medium))
    }
}

struct AppRow: View {
    @ObservedObject var watch: Watch
    let app: AppLoad
    var by = Measure.memory
    private var isOpen: Bool { watch.open == app.name }
    private var figure: String { app.paused ? Words.size(UInt64(app.memory_mb) << 20) : by.word(app) }
    private var senses: [Access] { watch.access.filter { $0.app == app.name && $0.uses != .location && $0.uses != .keyboard } }
    @State private var over = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { watch.look(at: app) } label: {
                    HStack(spacing: 8) {
                        icon
                        Text(app.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        ForEach(senses) { Image(systemName: $0.uses.symbol).font(.system(size: 9)).foregroundStyle($0.uses.color) }
                        Spacer(minLength: 6)
                        if app.rag != .green && !app.paused { Image(systemName: app.rag.symbol).font(.system(size: 7.5)).foregroundStyle(app.rag.color) }
                        Text(figure).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel("\(app.name), \(app.paused ? "paused" : app.rag.word), \(figure)" + senses.map { ", \(Words.doing($0.uses))" }.joined()).accessibilityHint(isOpen ? "Hides details" : "Shows details")
                if app.paused || app.can_pause {
                    Button { watch.toggle(app) } label: { Image(systemName: app.paused ? "play.fill" : "pause.fill") }.buttonStyle(RoundButton(on: app.paused))
                        .help(app.paused ? "Resume \(app.name)" : "Pause \(app.name). Its calls and downloads may drop.").accessibilityLabel((app.paused ? "Resume " : "Pause ") + app.name)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary).frame(width: 22, height: 22).help(app.why_not ?? "").accessibilityLabel("Can't be paused. \(app.why_not ?? "")")
                }
            }.padding(.leading, 9).padding(.trailing, 7).padding(.vertical, 3)
            .background(alignment: .leading) {      // how much of the Mac's memory it holds, as a quiet bar behind the row
                if app.memory_percent >= 10 { GeometryReader { g in RoundedRectangle(cornerRadius: 7).fill((app.rag == .green ? Color.primary : app.rag.color).opacity(app.rag == .green ? 0.07 : 0.2)).frame(width: g.size.width * min(1, Double(app.memory_percent) / 100)) } }
            }
            .background(Color.primary.opacity(over || isOpen ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 7)).onHover { over = $0 }
            if isOpen { details.padding(.leading, 35).padding(.trailing, 10).padding(.top, 6).padding(.bottom, 10) }
        }.padding(.horizontal, 5)
    }

    private var icon: some View {
        Group { if let i = appIcon(app.bundlePath) { Image(nsImage: i).resizable() } else { Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(2).foregroundStyle(.secondary) } }
            .frame(width: 18, height: 18).saturation(app.paused ? 0.1 : 1).opacity(app.paused ? 0.6 : 1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("\(Words.size(UInt64(app.memory_mb) << 20)) memory, \(app.cpu_percent)% CPU, \(app.gpu_percent)% GPU").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
            Text(app.rag == .green ? "Light on your Mac." : app.memory_percent >= 25 ? "Using \(app.memory_percent)% of your Mac's memory." : "Working your Mac hard. This isn't dangerous.").font(.system(size: 12))
            if watch.trend.count > 2, let top = watch.trend.max(), top > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    Spark(values: watch.trend).frame(height: 28)
                    Text("Memory over the last hour, highest \(Words.size(UInt64(top) << 20))").font(.system(size: 11)).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            }
            ForEach(watch.appReports.prefix(2), id: \.title) { r in
                Text(r.title + (r.times > 1 ? " \(Words.times(r.times))" : "") + " this week").font(.system(size: 11.5)).foregroundStyle(r.matters ? .primary : .secondary)
            }
            if let w = app.why_not { Text(w).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let p = watch.paused.first(where: { $0.name == app.name }) {
                HStack { if let w = p.askedBy { Text("Paused by \(w == "You" ? "you" : w)").font(.system(size: 11.5)).foregroundStyle(.secondary) }; Spacer(); Button("Quit…") { watch.ask(p) }.buttonStyle(PlainButton()) }
                if !Prefs.protected.contains(app.name) { Button("Never Pause This App Again") { watch.protect(app.name, true) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)) }
            } else if app.can_pause { HStack { AskMenu(watch: watch, topic: "What is the app named under 'about' doing on my Mac, and is it normal?", about: app.name); Spacer() }; Button("Never Pause This App") { watch.protect(app.name, true) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)) }
            else if Prefs.protected.contains(app.name) { Button("Allow Pausing") { watch.protect(app.name, false) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Spark: View {
    let values: [Int]
    var body: some View {
        GeometryReader { g in
            let top = Double(max(1, values.max() ?? 1)), step = g.size.width / Double(max(1, values.count - 1))
            Path { p in for (i, v) in values.enumerated() { let q = CGPoint(x: Double(i) * step, y: g.size.height * (1 - Double(v) / top * 0.94)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }
                .stroke(Color.accentColor, style: .init(lineWidth: 1.5, lineJoin: .round))
        }
    }
}

struct AITag: View { var body: some View { Text("AI").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1).background(Color.primary.opacity(0.13), in: Capsule()).fixedSize().accessibilityLabel("AI app") } }

/// Opens an agent the person already has, with what TheGuard knows.
struct AskMenu: View {
    let watch: Watch, topic: String
    var about: String?, report: String?, short = false
    @AppStorage("agent") private var last = ""
    var body: some View {
        let a = Agent.installed(), first = a.first { $0.name == last } ?? a.first
        if let first {
            Menu(short ? "Ask" : "Ask \(first.name)") { Section("Sends app names, readings and reports to its maker") { ForEach(a) { x in Button("Ask \(x.name)") { watch.ask(x, topic, about: about, report: report) } } } } primaryAction: { watch.ask(first, topic, about: about, report: report) }
                .menuStyle(.button).buttonStyle(.bordered).controlSize(.small).fixedSize().accessibilityLabel("Ask \(first.name)").help("Opens \(first.name) in your terminal. App names, readings and crash reports leave your Mac if it uses an online model.")
        }
    }
}
