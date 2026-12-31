import AppKit
import SwiftUI
import TheGuardCore

// MARK: the menu's keyboard, pointer and state

/// Hears the keys of its own window and no other. macOS only gives buttons the keyboard if a setting is on, and this has to work for everyone.
struct KeyCatcher: NSViewRepresentable {
    let press: (Press, Bool) -> Bool
    final class V: NSView {
        var press: ((Press, Bool) -> Bool)?, ear: Any?
        override func viewDidMoveToWindow() {
            if let e = ear { NSEvent.removeMonitor(e); ear = nil }
            guard window != nil else { return }
            ear = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.hears(e) == true } ? nil : e }
        }
        func hears(_ e: NSEvent) -> Bool {
            guard let window, e.window === window, e.modifierFlags.isDisjoint(with: [.command, .option]) else { return false }
            let k: Press? = [126: .up, 125: .down, 36: .enter, 76: .enter, 49: .space, 48: .tab, 53: .escape][e.keyCode] ?? ["1": .one, "2": .two, "3": .three][e.charactersIgnoringModifiers ?? ""]
            guard var k else { return false }; if e.modifierFlags.contains(.control) { guard k == .enter else { return false }; k = .more }
            return press?(k, e.modifierFlags.contains(.shift)) ?? false
        }
        deinit { if let e = ear { NSEvent.removeMonitor(e) } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.press = press; return v }
    func updateNSView(_ v: V, context: Context) { v.press = press }
}

/// What a right-click says about something, above what it offers.
struct Facts: Equatable {
    enum Sign: Equatable { case thick(Double), wave(Double), flat, felt, bead }
    struct Line: Equatable { let sign: Sign, text: String }
    var title: String, lines: [Line]
}

/// Everything the open menu remembers and does. The views only draw it, so the tests can drive it without a screen.
@MainActor final class MenuState: ObservableObject {
    enum Spot: Hashable { case ask, deny, allow, reading(Measure), heat, sense(Sense), who, access, key, kinds, group(AppGroup), app(String), pause(String), more, need(String), allNeeds, size, agents, connections, extra, feedback, update, console, snooze, sound, settings, quit }
    let watch: Watch
    var close: () -> Void = {}, openSettings: () -> Void = {}
    @Published var picked: Measure?
    @Published var sense: Sense?
    @Published var day = false
    var canExpand = false
    @Published var wide = false
    private var expandedHere = false
    @Published var extra = false            // the few things that are rarely needed
    @Published var key = false
    @Published var more = false
    @Published var hover: Spot?
    @Published var cursor: Spot?
    @Published var grouped: Bool { didSet { if grouped != oldValue { Prefs.d.set(grouped, forKey: "grouped") } } }
    @Published var opened: Set<String> { didSet { if opened != oldValue { Prefs.d.set(opened.sorted().joined(separator: ","), forKey: "openGroups") } } }
    let lines = LineModel()
    private var anchors: [Spot: () -> RightClick.V?] = [:], wait: DispatchWorkItem?, wanted: Spot?, was: CGPoint?

    /// The one on screen, for the check that clicks and types in the real menu.
    static weak var latest: MenuState?
    init(_ w: Watch) { defer { Self.latest = self }; watch = w; grouped = Prefs.d.bool(forKey: "grouped"); opened = Set((Prefs.d.string(forKey: "openGroups") ?? "").split(separator: ",").map(String.init)) }
    /// A closed menu starts afresh, apart from how the apps are gathered.
    func reset() { extra = false; picked = nil; sense = nil; day = false; key = false; more = false; cursor = nil; point(at: nil); hover = nil }

    /// What the list is ranked by. Until someone picks, it follows whatever is under strain.
    var by: Measure { let r = watch.reading; return picked ?? (r.freePercent > 15 && r.cpu >= 90 ? .cpu : r.freePercent > 15 && r.gpu >= 95 ? .gpu : .memory) }
    /// Whoever is watching or listening comes first, so nobody has to look for it.
    var shown: Sense { sense ?? [Sense.screen, .microphone, .camera].first { s in watch.access.contains { $0.uses == s } } ?? .microphone }
    nonisolated static func activeNames(_ access: [Access]) -> [String] {
        Set(access.filter { $0.uses != .keyboard }.map(\.app)).sorted()
    }
    var active: [String] { watch.privacyWorks ? Self.activeNames(watch.access) : [] }
    var accessTitle: String {
        guard watch.privacyWorks else { return "Access unavailable" }
        switch active.count {
        case 0: return "System access"
        case 1: return "1 app active"
        default: return "\(active.count) apps active"
        }
    }
    static let senses: [Sense] = [.microphone, .camera, .screen, .keyboard]
    func users(_ s: Sense) -> [Access] { watch.access.filter { $0.uses == s } }

    // MARK: the list

    struct Row: Identifiable, Equatable {
        enum Kind: Equatable { case app(AppLoad), group(AppGroup, [AppLoad], Bool), more(Int) }
        let kind: Kind, id: String; var top = 0.0, height = 36.0, line = 0.0, width = 0.0, load = 0, start: Double?, inset = 0.0, lead = 0.0, gap = 0.0      // an open group: how far in its apps are, and the space before and after it
        var spot: Spot { switch kind { case .app(let a): return .app(a.name); case .group(let g, _, _): return .group(g); case .more: return .more } }
    }
    static let cap = 9, step = 20.0
    /// An open group is a tray: its name on top, and its apps set in under it.
    struct Tray: Identifiable, Equatable { let id: String, top: Double, height: Double }
    static func trays(_ rows: [Row]) -> [Tray] {
        var out: [Tray] = [], from: Row?
        for r in rows { if case .group(_, _, true) = r.kind { from = r }; if r.gap > 0, let g = from { out.append(Tray(id: g.id, top: g.top - 2, height: r.top + r.height + 8 - g.top)); from = nil } }
        return out
    }
    func isOpen(_ a: AppLoad) -> Bool { watch.open == a.name }
    func rows() -> [Row] {
        let m = by, total = Double(max(1, watch.totalMB)) / 1024; var out: [Row] = [], y = 4.0
        func rank(_ l: [AppLoad]) -> [AppLoad] { l.sorted { a, b in a.paused != b.paused ? a.paused : (m.of(a), a.memory_mb, b.name) > (m.of(b), b.memory_mb, a.name) } }     // paused ones are waiting for an answer
        func add(_ a: AppLoad, _ from: Double? = nil, last: Bool = false) {
            let w = Lines.width(gb: Double(a.memory_mb) / 1024, total: total), x = max(0, w - 7), open = isOpen(a), h = 36 + x + (open ? 114 + Self.high(story(a), from == nil ? 0 : Self.step) : 0), gap = last ? 20.0 : 0
            out.append(Row(kind: .app(a), id: a.name, top: y, height: h, line: y + (open ? 86 : 32) + x / 2, width: w, load: max(a.cpu_percent, a.gpu_percent), start: from, inset: from == nil ? 0 : Self.step, gap: gap)); y += h + gap
        }
        if grouped {
            let kinds = Dictionary(grouping: watch.apps) { AppGroup.of($0.name, path: $0.bundlePath) }, sum = kinds.mapValues { $0.reduce(0) { $0 + m.of($1) } }
            for g in kinds.keys.sorted(by: { a, b in (a == .system ? 0 : 1, sum[a]!, b.rawValue) > (b == .system ? 0 : 1, sum[b]!, a.rawValue) }) {
                let l = rank(kinds[g]!), open = opened.contains(g.rawValue), lead = !open || out.last.map { $0.gap > 0 } == true ? 0 : out.isEmpty ? 5.0 : 10.0; y += lead; let at = y + 32
                out.append(Row(kind: .group(g, l, open), id: "g:" + g.rawValue, top: y, line: at, width: 1.1, load: l.map { max($0.cpu_percent, $0.gpu_percent) }.max() ?? 0, lead: lead)); y += 36
                if open { for a in l { add(a, at, last: a.name == l.last?.name) } }
            }
        } else {
            let l = rank(watch.apps)
            let cap = max(wide ? Self.cap : 5, l.prefix(while: \.paused).count)
            for a in l.prefix(more ? l.count : cap) { add(a) }
            if l.count > cap { out.append(Row(kind: .more(l.count - cap), id: "more", top: y, height: 32)); y += 32 }
        }
        return out
    }
    /// A few plain sentences under the chart.
    func story(_ a: AppLoad) -> [String] {
        var s = [a.memory_percent >= 25 ? "Using \(a.memory_percent)% of the memory." : a.rag == .green ? "\(a.cpu_percent)% CPU, \(a.gpu_percent)% GPU. Nothing to worry about." : "\(a.cpu_percent)% CPU, \(a.gpu_percent)% GPU. Working hard, but not in danger."]
        if let p = watch.paused.first(where: { $0.name == a.name }) { s.append(p.askedBy.map { "Paused by \($0 == "You" ? "you" : $0)." } ?? "Paused by TheGuard, because memory ran out.") }
        for r in watch.appReports.prefix(2) { s.append(r.title + (r.times > 1 ? " \(Words.times(r.times))" : "") + " this week") }
        if let w = a.why_not { s.append(w) }
        return s
    }
    static func high(_ s: [String], _ inset: Double = 0) -> Double {
        let box = NSSize(width: 278 - inset, height: 400), font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]; var sum = 0.0
        for t in s { let h = Double((t as NSString).boundingRect(with: box, options: .usesLineFragmentOrigin, attributes: font).height), lines = (h / 14.5).rounded(); sum += max(1.0, lines) * 17.0 }
        return sum
    }

    // MARK: click

    func click(_ s: Spot) {
        switch s {
        case .ask: if let a = Offers.agent { watch.ask(a, "How is my Mac doing?") }
        case .deny, .allow: for x in watch.alerts { if case .ask(let r) = x.kind { watch.answer(x.id, r, s == .allow); break } }
        case .reading(let m): picked = m
        case .heat: anchors[.heat]?()?.pop()
        case .sense(let x): if day && sense == x { sense = nil } else { sense = x; day = true }
        case .who: day.toggle(); sense = nil
        case .access: NSWorkspace.shared.open(shown.settings)
        case .key: key.toggle()
        case .kinds: grouped.toggle()
        case .group(let g): hover = nil; opened.formSymmetricDifference([g.rawValue])
        case .app(let n): if let a = app(n) { hover = nil; watch.look(at: a) }
        case .pause(let n): if let a = app(n), a.paused || a.can_pause { watch.toggle(a) }
        case .more: more.toggle()
        case .size:
            guard canExpand || wide else { return }
            hover = nil; cursor = .size
            wide.toggle()
            expandedHere = wide
            if !wide, let name = watch.open, !rows().contains(where: { $0.id == name }) { more = true }
            if !watch.demo { Prefs.d.set(wide, forKey: "widePressure") }
        case .need(let id): if let n = watch.feed.needs.first(where: { $0.id == id }) { SessionDoor.open(n, watch); if !watch.demo { close() } }
        case .allNeeds, .agents: watch.openAgents(.health)
        case .connections: watch.openTools()
        case .extra: extra.toggle()
        case .feedback: watch.feedback.beginAtMenu()
        case .update: watch.updateFromMenu()
        case .console: watch.openConsole()
        case .snooze: watch.snooze(!snoozed)
        case .sound: LineSound.turn(!LineSound.on); objectWillChange.send()
        case .settings: openSettings()
        case .quit: NSApp.terminate(nil)
        }
    }
    var snoozedUntil: Date? { watch.snoozedUntil.flatMap { $0 > Date() ? $0 : nil } }
    var snoozed: Bool { (watch.snoozedUntil ?? .distantPast) > Date() }
    private func app(_ n: String) -> AppLoad? { watch.apps.first { $0.name == n } }

    // MARK: right-click

    func offer(_ s: Spot) -> [PartAction] {
        switch s {
        case .app(let n), .pause(let n): return app(n).map { Offers.app($0, watch) } ?? []
        case .group: return [
            PartAction(.openKinds) { self.opened = Set(AppGroup.allCases.map(\.rawValue)) }, PartAction(.closeKinds) { self.opened = [] }, PartAction(.oneList) { self.grouped = false }]
        case .reading, .heat:
            var can = false; if case .reading = s { can = true }
            return [PartAction(.rank, "Rank apps by it", on: can) { self.click(s) }, PartAction(.history) { self.watch.openConsole() },
                    PartAction(.monitor) { if !self.watch.demo { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) } }]
        case .sense(let x): let on = watch.always(x)
            return [PartAction(.todaysUses) { self.sense = x; self.day = true }, PartAction(.access, "Change access\u{2026}") { if !self.watch.demo { NSWorkspace.shared.open(x.settings) } }, PartAction(.tellEveryTime, ticked: on) { self.watch.tellAlways(x, !on) }]
        default: return []
        }
    }
    func view(_ s: Spot) -> NSView? { anchors[s]?() }
    func anchor(_ s: Spot, _ v: RightClick.V) { anchors[s] = { [weak v] in v } }

    // MARK: point

    /// Waits a third of a second, so passing over a line changes nothing. Moving on from one to the next is quicker.
    func point(at s: Spot?) {
        guard s != wanted else { return }; wanted = s; wait?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if self?.hover != s { self?.hover = s } } }; wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (s == nil ? 0.09 : hover != nil ? 0.06 : 0.32), execute: w)
    }
    /// The pointer moved over the list. Crossing a line plucks it.
    func move(_ p: CGPoint?, _ rows: [Row]) {
        defer { was = p }; guard let p else { LineField.drag(lines, from: was, to: nil, []); return point(at: nil) }
        let r = rows.first { p.y >= $0.top && p.y < $0.top + $0.height }
        if let r, case .app(let a) = r.kind { point(at: isOpen(a) && p.y > r.top + 36 ? nil : p.x > 276 && (a.paused || a.can_pause) ? .pause(a.name) : isOpen(a) ? nil : .app(a.name)) } else if let r, case .group = r.kind { point(at: r.spot) } else { point(at: nil) }
        LineField.drag(lines, from: was, to: p, rows.compactMap { r in if case .more = r.kind { return nil }; return .init(r.id, CGPoint(x: 16 + r.inset, y: r.line), CGPoint(x: MenuPanel.width - 16, y: r.line), r.width) })
    }
    func facts(_ s: Spot) -> Facts? {
        let r = watch.reading
        func most(_ m: Measure) -> [Facts.Line] { watch.apps.filter { !$0.paused && m.of($0) > 0 }.sorted { (m.of($0), $1.name) > (m.of($1), $0.name) }.prefix(3).map { .init(sign: m == .memory ? .thick(thick($0)) : .wave(2), text: "\($0.name), \(m.word($0))") } }
        switch s {
        case .reading(.memory): return Facts(title: "\(Words.size(r.usedBytes ?? UInt64(Double(watch.totalMB) * Double(r.usedPercent) / 100) << 20)) of \(Words.size(UInt64(watch.totalMB) << 20)) in use", lines: most(.memory))
        case .reading(.cpu): return Facts(title: "\(Int(r.cpu))% of the processor is busy", lines: most(.cpu))
        case .reading(.gpu): return Facts(title: "\(Int(r.gpu))% of the graphics is busy", lines: most(.gpu))
        case .heat: return Facts(title: ["Temperature is normal", "Warm, which is normal when working", "Hot, so it has slowed down to cool", "Too hot. Save your work and give it air"][min(3, max(0, r.heat))], lines: [.init(sign: .flat, text: "macOS reports a thermal state, not a temperature in degrees.")] + most(.cpu))
        case .sense(let x):
            let now = users(x), names = Set(now.map(\.app)), last = watch.today.users(x).first
            let title = !can(x) ? "This account can\u{2019}t tell who is using it" : !now.isEmpty ? "\(Self.names(now.map(\.app))) \(now.count == 1 ? "is" : "are") using it now" : last.map { "\($0.app), last at \(Self.clock($0.when))" } ?? (x == .keyboard ? "Nobody is following it" : "Not used today")
            return Facts(title: title, lines: x == .keyboard ? [] : day(x).prefix(4).map { d in .init(sign: names.contains(d.app) ? .bead : .flat, text: d.app + (names.contains(d.app) ? ", now" : ", " + (d.count > 1 ? "\(d.count) times, last at " : "at ") + Self.clock(d.when))) })
        case .pause(let n): return facts(.app(n))
        case .group(let g):
            guard let r = rows().first(where: { $0.spot == s }), case .group(_, let l, _) = r.kind else { return nil }
            let top = l.prefix(5).map { Facts.Line(sign: $0.paused ? .felt : .thick(thick($0)), text: "\($0.name), \(Words.size(UInt64($0.memory_mb) << 20))") }
            return Facts(title: "\(g.title): \(l.count == 1 ? "1 app" : "\(l.count) apps"), \(Words.size(UInt64(l.reduce(0) { $0 + $1.memory_mb }) << 20))", lines: top + (l.count > 5 ? [.init(sign: .flat, text: "and \(l.count - 5) more")] : []))
        case .app(let n): guard let a = app(n) else { return nil }
            let load = max(a.cpu_percent, a.gpu_percent)
            var l = [Facts.Line(sign: .thick(thick(a)), text: "\(Words.size(UInt64(a.memory_mb) << 20)) of memory" + (a.memory_percent > 0 ? ", \(a.memory_percent)% of this Mac" : ""))]
            l.append(a.paused ? .init(sign: .felt, text: watch.paused.first { $0.name == n }.map { "Paused by \($0.askedBy.map { $0 == "You" ? "you" : $0 } ?? "TheGuard"). Resume it whenever you like" } ?? "Paused") : load < 1 ? .init(sign: .flat, text: "Idle") : .init(sign: .wave(min(3, 1 + Double(load) * 0.1)), text: "Working: \(a.cpu_percent)% CPU" + (a.gpu_percent > 0 ? ", \(a.gpu_percent)% GPU" : "")))
            for x in beads(a) { l.append(.init(sign: .bead, text: Words.doing(x.uses).prefix(1).uppercased() + Words.doing(x.uses).dropFirst())) }
            if !a.paused { l.append(.init(sign: .flat, text: a.why_not ?? "Pausing it may drop calls and downloads")) }
            return Facts(title: n, lines: l)
        default: return nil
        }
    }
    /// As thick as its line, but small enough for a list.
    private func thick(_ a: AppLoad) -> Double { min(4.5, max(0.9, Lines.width(gb: Double(a.memory_mb) / 1024, total: Double(watch.totalMB) / 1024) * 0.7)) }
    /// Listening and looking. Following the keyboard goes on all day, so it gets no bead.
    func beads(_ a: AppLoad) -> [Access] { watch.access.filter { $0.app == a.name && [.camera, .microphone, .screen].contains($0.uses) } }
    func can(_ s: Sense) -> Bool { s == .keyboard || watch.privacyWorks }
    /// Who has it now, or who had it last. It always says what they did, so a name is never left next to the wrong picture.
    func sentence(_ s: Sense) -> String {
        guard can(s) else { return "Can\u{2019}t tell on this account" }
        let now = Array(Set(users(s).map(\.app))).sorted(), one = now.count == 1
        if now.isEmpty {
            guard let l = watch.today.users(s).first else { return s == .keyboard ? "Nobody can follow it" : s == .microphone ? "Nobody has listened today" : s == .camera ? "No camera use today" : "Nobody has watched today" }
            return l.app + (s == .microphone ? " listened" : s == .camera ? " used the camera" : " saw your screen")
        }
        return Self.names(now) + (s == .microphone ? one ? " is listening" : " are listening" : s == .camera ? one ? " is on camera" : " are on camera" : s == .screen ? one ? " sees your screen" : " see your screen" : " can see typing")
    }
    /// Everyone who used it today, whoever is using it now first.
    func day(_ s: Sense) -> [DayUse] {
        var seen = Set<String>(); let past = watch.today.users(s)
        let now = users(s).filter { seen.insert($0.app).inserted }.map { a in past.first { $0.app == a.app } ?? DayUse(app: a.app, uses: s, ai: a.ai, count: 1, seconds: 0, last: 0) }
        return now + (s == .keyboard ? [] : past.filter { !seen.contains($0.app) })
    }
    /// Where an app is, for its picture.
    func path(_ n: String) -> String? { app(n)?.bundlePath ?? NSWorkspace.shared.runningApplications.first { $0.bundleURL.map { Processes.name($0.path + "/") } == n }?.bundleURL?.path }
    static func names(_ a: [String]) -> String { a.count > 2 ? "\(a.count) apps" : Words.list(a) }
    static func clock(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }

    // MARK: agents

    var needsShown: [AgentNeed] { Array(watch.feed.needs.prefix(2)) }
    /// Where the pressure of agents leads in the small menu: to the sessions, or to where they are connected. Nil when no AI is about, so nobody else is bothered with it.
    /// Whether the rarely needed things have to hold the way to the setup, because nothing else here does.
    var linksSetup: Bool { !wide && link != .connections }
    var link: Spot? { !watch.feed.active.isEmpty || !watch.feed.limits.isEmpty ? .agents : watch.apps.contains { Privacy.isAI($0.name) } ? .connections : nil }

    // MARK: keyboard

    /// Where Tab goes, in order.
    func spots() -> [Spot] {
        var s: [Spot] = Offers.agent == nil ? [] : [.ask]
        if watch.alerts.contains(where: { if case .ask = $0.kind { return true }; return false }) { s += [.deny, .allow] }
        s += needsShown.map { .need($0.id) }
        if watch.feed.needs.count > needsShown.count { s.append(.allNeeds) }
        s += [.reading(.memory), .reading(.cpu), .reading(.gpu), .heat]
        if !wide, let l = link { s.append(l) }
        s += [.key, .kinds]
        s += rows().map(\.spot)
        if wide { s += [.connections, .agents] }
        for sense in Self.senses { s.append(.sense(sense)) }
        s.append(.who)
        if day { s.append(.access) }
        if watch.newer != nil { s.append(.update) }
        if extra {
            if linksSetup { s.append(.connections) }
            if watch.newer == nil { s.append(.update) }
            s += [.feedback, .sound, .quit]
        }
        s += [.console, .snooze, .settings]
        if canExpand || wide { s.append(.size) }
        s.append(.extra)
        return s
    }
    /// True if the key meant something here.
    func press(_ k: Press, back: Bool = false) -> Bool {
        switch k {
        case .one: click(.reading(.memory)); case .two: click(.reading(.cpu)); case .three: click(.reading(.gpu))
        case .up, .down:
            let l = rows().map(\.spot); guard !l.isEmpty else { return true }
            go(l[min(l.count - 1, max(0, cursor.flatMap { l.firstIndex(of: $0) }.map { $0 + (k == .down ? 1 : -1) } ?? (k == .down ? 0 : l.count - 1)))])
        case .tab: let l = spots(); go(l[((cursor.flatMap { l.firstIndex(of: $0) } ?? (back ? 0 : -1)) + (back ? -1 : 1) + l.count) % l.count])
        case .enter: guard let c = cursor else { return false }; click(c)
        case .space: guard let c = cursor else { return false }; if case .app(let n) = c { click(.pause(n)) } else { click(c) }
        case .more: guard let c = cursor, let v = anchors[c]?() else { return false }; v.pop()
        case .escape:
            if expandedHere { click(.size) } else if hover != nil || extra || key || day || watch.open != nil { point(at: nil); hover = nil; extra = false; key = false; day = false; watch.open = nil } else { close() }
        default: return false
        }
        return true
    }
    private func go(_ s: Spot) {
        cursor = s; hover = nil
        if NSWorkspace.shared.isVoiceOverEnabled { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: says(s), .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
    }
    /// The words for VoiceOver: name, state, number.
    func says(_ s: Spot) -> String {
        switch s {
        case .app(let n): guard let a = app(n) else { return n }
            return ([a.name, a.paused ? "paused" : a.rag.word, figure(a)] + beads(a).map { Words.doing($0.uses) } + (a.paused || a.can_pause ? [] : ["can\u{2019}t be paused"])).joined(separator: ", ")
        case .group(let g): return "\(g.title), " + (facts(s)?.lines.map(\.text).joined(separator: ". ") ?? "")
        case .sense(let x): return "\(x == .keyboard ? "Keyboard and mouse" : x.rawValue.capitalized), \(facts(s)?.title ?? "")"
        case .reading, .heat: return facts(s)?.title ?? ""
        case .pause(let n): return (app(n)?.paused == true ? "Resume " : "Pause ") + n
        case .ask: return "Ask \(Offers.agent?.name ?? "")"; case .deny: return "Don\u{2019}t allow"; case .allow: for x in watch.alerts { if case .ask(let r) = x.kind { return r.verb == "pause" ? "Pause" : "Resume" } }; return "Allow"; case .access: return "Change access"; case .who: return accessTitle + ", " + sentence(shown)
        case .key: return key ? "Hide key" : "Key"; case .kinds: return grouped ? "One list" : "By kind"; case .more: return more ? "Show fewer" : "Show more"
        case .size: return wide ? "Small menu" : "Large menu, with subscription and sessions"
        case .need(let id): return watch.feed.needs.first { $0.id == id }.map { "Show \($0.name). \($0.words(watch.feed.now))" } ?? "Show"
        case .allNeeds: return "Open every agent that needs you"
        case .extra: return extra ? "Fewer choices" : "More choices"
        case .connections: return "AI tools in Settings, for agent apps and AI sources"
        case .agents: return "Open agent sessions" + (wide ? "" : [watch.feed.fullest.map { ". Context, \($0.row.name), \(Int($0.value))% used" }, PlanLimit.tightest(watch.feed.limits, now: watch.feed.now).map { ". \($0.source), \($0.title), \(Int($0.used))% used. \($0.words(watch.feed.now))" }].compactMap { $0 }.joined())
        case .feedback: return "Report an issue or suggest an idea"
        case .update: return watch.updateTitle
        case .console: return "Console"; case .snooze: return snoozed ? "Unsnooze" : "Snooze"; case .sound: return "Strings sound when you touch them, \(LineSound.on ? "on" : "off")"; case .settings: return "Settings"; case .quit: return "Quit"
        }
    }
    func figure(_ a: AppLoad) -> String {
        guard a.paused else { return by.word(a) }
        if let w = watch.paused.first(where: { $0.name == a.name })?.askedBy, w != "You" { return "Paused by \(w)" }
        return "Paused, \(Words.size(UInt64(a.memory_mb) << 20))"
    }
}
