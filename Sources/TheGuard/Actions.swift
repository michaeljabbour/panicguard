import AppKit
import AVFoundation
import SwiftUI
import TheGuardCore

// Everything a right-click offers, in one place. The same list makes the menu, the VoiceOver actions and the tests, so they can't drift apart.

struct PartAction: Identifiable {
    var id: Deed { deed }
    let deed: Deed
    var title: String, hint = "", tip = "", on = true, ticked = false
    let run: @MainActor () -> Void
    init(_ d: Deed, _ title: String? = nil, hint: String = "", tip: String = "", on: Bool = true, ticked: Bool = false, run: @escaping @MainActor () -> Void) { deed = d; self.title = title ?? d.title; self.hint = hint; self.tip = tip; self.on = on; self.ticked = ticked; self.run = run }
}

@MainActor enum Offers {
    /// Looked up when the menu opens, not for every row.
    static var agents = Agent.installed()
    static var agent: Agent? { let last = Prefs.d.string(forKey: "agent"); return agents.first { $0.name == last } ?? agents.first }
    static let sends = "Opens it in your terminal. App names, readings and crash reports leave your Mac if it uses an online model."

    /// For an app's line, its pause button, and its bundle in the console.
    static func app(_ a: AppLoad, _ w: Watch) -> [PartAction] {
        let kept = Prefs.protected.contains(a.name), ask = agent
        return [
            PartAction(.pause, Deed.pause(held: a.paused), hint: a.paused || a.can_pause ? "Space" : "Protected", tip: a.why_not ?? "", on: a.paused || a.can_pause) { w.toggle(a) },
            PartAction(.ask, Deed.ask(ask?.name), tip: ask == nil ? "No agent is installed." : sends, on: ask != nil) { if let ask { w.ask(ask, "What is the app named under 'about' doing on my Mac, and is it normal?", about: a.name) } },
            PartAction(.reveal, on: a.bundlePath != nil) { if let p = a.bundlePath, !w.demo { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } },
            PartAction(.neverPause, Deed.neverPause(kept: kept), on: kept || a.why_not == nil) { w.protect(a.name, !kept) },
            PartAction(.quit, Deed.quitIt, on: a.paused || a.canQuit) { w.askToQuit(a) },
        ]
    }
    static func mark(_ w: Watch, open: @escaping () -> Void, settings: @escaping () -> Void) -> [PartAction] {
        let quiet = (w.snoozedUntil ?? .distantPast) > Date()
        return [PartAction(.open, run: open), PartAction(.openConsole) { w.openConsole() }, PartAction(.snooze, quiet ? "Unsnooze" : "Snooze for an hour", tip: "Emergencies still get through.") { w.snooze(!quiet) },
                PartAction(.settings, "Settings\u{2026}", run: settings), PartAction(.leave, "Quit TheGuard") { NSApp.terminate(nil) }]
    }
    static func alert(_ w: Watch) -> [PartAction] {
        let quiet = (w.snoozedUntil ?? .distantPast) > Date()
        return [PartAction(.snoozeHour, quiet ? "Unsnooze" : nil, tip: "Emergencies still get through.") { w.snooze(!quiet) }, PartAction(.console) { w.openConsole() }]
    }
}

extension Watch {
    func snooze(_ on: Bool) { snoozedUntil = on ? Date().addingTimeInterval(3600) : nil }

    // MARK: quitting an app that isn't paused

    /// Shows a card that asks first. Nothing is sent to the app until someone says yes there.
    func askToQuit(_ a: AppLoad) {
        if let p = paused.first(where: { $0.name == a.name }) { return ask(p) }
        guard a.canQuit, !alerts.contains(where: { if case .quit(let p) = $0.kind { return p.name == a.name }; return false }) else { return }
        guard let r = demo && a.name != Self.standIn ? nil : NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == a.bundlePath }) else {
            if demo { alerts.append(AlertItem(kind: .quit(PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: 0, members: [:], memory: 0)), message: Words.quit(a.name), iconPath: a.bundlePath)) } else { NSSound.beep() }
            return
        }
        let id = r.processIdentifier, p = PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: id, members: [id: Processes.startTime(id)], memory: UInt64(a.memory_mb) << 20)
        alerts.append(AlertItem(kind: .quit(p), message: Words.quit(a.name), iconPath: a.bundlePath))
    }
    /// The only app a rehearsal may really quit: one it started itself.
    static var standIn: String?
    /// Asks the app itself, the way its own menu does. It is never forced.
    func quitPolitely(_ card: UUID, _ a: PausedApp) {
        func alive() -> Bool { a.members[a.mainPid].map { $0 != 0 && Processes.startTime(a.mainPid) == $0 } ?? false }
        guard alive(), let r = NSRunningApplication(processIdentifier: a.mainPid) else { return dismiss(card) }
        quitting.insert(a.id); r.terminate(); note("You asked \(a.name) to quit")
        func look(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard self.alerts.contains(where: { $0.id == card }) else { self.quitting.remove(a.id); self.stubborn.remove(a.id); return }
                if !alive() { self.quitting.remove(a.id); self.stubborn.remove(a.id); self.dismiss(card) } else { if n >= 8 { self.stubborn.insert(a.id) }; look(n + 1) }
            }
        }
        look(0)
    }

    // MARK: being told every time

    func always(_ s: Sense) -> Bool { (Prefs.d.stringArray(forKey: "tellAlways") ?? []).contains(s.rawValue) }
    func tellAlways(_ s: Sense, _ on: Bool) { let l = Prefs.d.stringArray(forKey: "tellAlways") ?? []; Prefs.d.set(on ? l + [s.rawValue] : l.filter { $0 != s.rawValue }, forKey: "tellAlways"); objectWillChange.send() }

    /// Demos have nothing real to pause, but should look as if they do.
    func pretend(_ a: AppLoad) {
        guard let i = apps.firstIndex(where: { $0.name == a.name }), a.paused || a.can_pause else { return }
        apps[i].paused.toggle(); apps[i].can_pause = !apps[i].paused && apps[i].why_not == nil
        if apps[i].paused { var p = PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: 0, members: [:], memory: UInt64(a.memory_mb) << 20); p.askedBy = "You"; paused.append(p) } else { paused.removeAll { $0.name == a.name } }
    }
}

extension Words {
    /// What pointing at the mark says.
    static func mark(_ l: Level, paused: [PausedApp], _ a: [Access]) -> String {
        let h = headline(l, paused: paused.count), who = a.first { [.screen, .microphone, .camera].contains($0.uses) }
        return h.title + ". " + (paused.count == 1 && l != .critical ? "\(paused[0].name) is held until you resume it." : h.body) + (who.map { " \($0.app) is \(doing($0.uses))." } ?? "")
    }
    static func quit(_ n: String) -> Message { Message("Quit \(n)?", "It gets a chance to save your work first.") }
    static func agentPaused(_ who: String, _ app: String, reason: String) -> Message { Message("\(who) paused \(app)", (reason.isEmpty ? "It didn\u{2019}t say why." : "It says: \u{201C}\(reason)\u{201D}") + " Calls and downloads may drop until you resume it.") }
}

// MARK: the right-click menu

enum ActionMenu {
    private final class Row: NSMenuItem {
        let go: @MainActor () -> Void
        init(_ a: PartAction, dark: Bool) {
            go = a.run; super.init(title: a.title, action: #selector(fire), keyEquivalent: ""); target = self; isEnabled = a.on; state = a.ticked ? .on : .off; toolTip = a.tip.isEmpty ? nil : a.tip; representedObject = a.deed.rawValue
            let p = NSMutableParagraphStyle(); p.tabStops = [NSTextTab(textAlignment: .right, location: 215)]
            let c = Finish.black.colors, l = Finish.stone.colors, t = NSMutableAttributedString(string: a.title, attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: p])
            if a.deed.quits, a.on { t.addAttribute(.foregroundColor, value: NSColor(Color(hex: dark ? c.veryHeavy : l.veryHeavy)), range: NSRange(location: 0, length: t.length)) }
            if !a.hint.isEmpty { t.append(NSAttributedString(string: "\t" + a.hint, attributes: [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])) }
            attributedTitle = t
        }
        required init(coder: NSCoder) { fatalError() }
        @objc func fire() { let g = go; MainActor.assumeIsolated { g() } }
    }
    private static let breaks: Set<Deed> = [.ask, .neverPause, .snooze, .leave, .oneList, .monitor, .tellEveryTime]
    @MainActor static func make(_ l: [PartAction], dark: Bool) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false; m.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        for (i, a) in l.enumerated() { if i > 0, breaks.contains(a.deed) { m.addItem(.separator()) }; m.addItem(Row(a, dark: dark)) }
        return m
    }
}

/// Lets every click through except a right-click, or a click with Control held.
struct RightClick: NSViewRepresentable {
    let dark: Bool, offer: () -> [PartAction], made: (V) -> Void
    final class V: NSView {
        var offer: () -> [PartAction] = { [] }, dark = true
        /// Tests set this, so no menu has to appear and wait.
        static var instead: ((NSMenu) -> Void)?
        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control) else { return nil }
            return super.hitTest(p)
        }
        override func rightMouseDown(with e: NSEvent) { pop(convert(e.locationInWindow, from: nil)) }
        override func mouseDown(with e: NSEvent) { pop(convert(e.locationInWindow, from: nil)) }
        func pop(_ at: NSPoint? = nil) {
            let l = offer(); guard !l.isEmpty else { return }; let m = ActionMenu.make(l, dark: dark)
            if let i = V.instead { i(m) } else { m.popUp(positioning: nil, at: at ?? NSPoint(x: 40, y: bounds.midY), in: self) }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); updateNSView(v, context: context); made(v); return v }
    func updateNSView(_ v: V, context: Context) { v.offer = offer; v.dark = dark }
}
private struct Offered: ViewModifier {
    let offer: () -> [PartAction], made: (RightClick.V) -> Void
    @Environment(\.palette) private var p
    // SwiftUI hands them to VoiceOver last first, so they're given to it backwards. --check-menu listens to what comes out.
    func body(content: Content) -> some View { content.overlay(RightClick(dark: p.finish.isDark, offer: offer, made: made)).accessibilityActions { ForEach(offer().filter(\.on).reversed()) { a in Button(a.title) { a.run() } } } }
}
extension View {
    /// A right-click, and the same things for VoiceOver.
    func offers(_ l: @escaping () -> [PartAction], made: @escaping (RightClick.V) -> Void = { _ in }) -> some View { modifier(Offered(offer: l, made: made)) }
}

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

/// What pointing at something says.
struct Note: Equatable {
    enum Sign: Equatable { case thick(Double), wave(Double), flat, felt, bead }
    struct Line: Equatable { let sign: Sign, text: String }
    var lines: [Line], hint: String
    var height: Double { 40 + Double(lines.count) * 20 }
}

/// Everything the open menu remembers and does. The views only draw it, so the tests can drive it without a screen.
@MainActor final class MenuState: ObservableObject {
    enum Spot: Hashable { case ask, deny, allow, reading(Measure), heat, sense(Sense), who, access, key, kinds, group(AppGroup), app(String), pause(String), more, console, snooze, settings, quit }
    let watch: Watch
    var close: () -> Void = {}, openSettings: () -> Void = {}
    @Published var picked: Measure?
    @Published var sense: Sense?
    @Published var day = false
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
    func reset() { picked = nil; sense = nil; day = false; key = false; more = false; cursor = nil; point(at: nil); hover = nil }

    /// What the list is ranked by. Until someone picks, it follows whatever is under strain.
    var by: Measure { let r = watch.reading; return picked ?? (r.freePercent > 15 && r.cpu >= 90 ? .cpu : r.freePercent > 15 && r.gpu >= 95 ? .gpu : .memory) }
    /// Whoever is watching or listening comes first, so nobody has to look for it.
    var shown: Sense { sense ?? [Sense.screen, .microphone, .camera].first { s in watch.access.contains { $0.uses == s } } ?? .microphone }
    static let senses: [Sense] = [.microphone, .camera, .screen, .keyboard]
    func users(_ s: Sense) -> [Access] { watch.access.filter { $0.uses == s } }

    // MARK: the list

    struct Row: Identifiable, Equatable {
        enum Kind: Equatable { case app(AppLoad), group(AppGroup, [AppLoad], Bool), more(Int) }
        let kind: Kind, id: String; var top = 0.0, height = 36.0, line = 0.0, width = 0.0, load = 0, start: Double?
        var spot: Spot { switch kind { case .app(let a): return .app(a.name); case .group(let g, _, _): return .group(g); case .more: return .more } }
    }
    static let cap = 9
    func isOpen(_ a: AppLoad) -> Bool { watch.open == a.name }
    func rows() -> [Row] {
        let m = by, total = Double(max(1, watch.totalMB)) / 1024; var out: [Row] = [], y = 4.0
        func rank(_ l: [AppLoad]) -> [AppLoad] { l.sorted { a, b in a.paused != b.paused ? a.paused : (m.of(a), a.memory_mb, b.name) > (m.of(b), b.memory_mb, a.name) } }     // paused ones are waiting for an answer
        func add(_ a: AppLoad, _ from: Double? = nil) {
            let w = Lines.width(gb: Double(a.memory_mb) / 1024, total: total), x = max(0, w - 7), open = isOpen(a), h = 36 + x + (open ? 114 + Self.high(story(a)) : 0)
            out.append(Row(kind: .app(a), id: a.name, top: y, height: h, line: y + (open ? 86 : 32) + x / 2, width: w, load: max(a.cpu_percent, a.gpu_percent), start: from)); y += h
        }
        if grouped {
            let kinds = Dictionary(grouping: watch.apps) { AppGroup.of($0.name, path: $0.bundlePath) }, sum = kinds.mapValues { $0.reduce(0) { $0 + m.of($1) } }
            for g in kinds.keys.sorted(by: { a, b in (a == .system ? 0 : 1, sum[a]!, b.rawValue) > (b == .system ? 0 : 1, sum[b]!, a.rawValue) }) {
                let l = rank(kinds[g]!), open = opened.contains(g.rawValue), at = y + 32
                out.append(Row(kind: .group(g, l, open), id: "g:" + g.rawValue, top: y, line: at, width: 1.1, load: l.map { max($0.cpu_percent, $0.gpu_percent) }.max() ?? 0)); y += 36
                if open { for a in l { add(a, at) } }
            }
        } else {
            let l = rank(watch.apps); for a in l.prefix(more ? 99 : Self.cap) { add(a) }
            if l.count > Self.cap { out.append(Row(kind: .more(l.count - Self.cap), id: "more", top: y, height: 32)); y += 32 }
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
    static func high(_ s: [String]) -> Double {
        let box = NSSize(width: 278, height: 400), font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]; var sum = 0.0
        for t in s { let h = Double((t as NSString).boundingRect(with: box, options: .usesLineFragmentOrigin, attributes: font).height), lines = (h / 14.5).rounded(); sum += max(1.0, lines) * 17.0 }
        return sum
    }

    // MARK: click

    func click(_ s: Spot) {
        switch s {
        case .ask: if let a = Offers.agent { watch.ask(a, "How is my Mac doing?") }
        case .deny, .allow: for x in watch.alerts { if case .ask(let r) = x.kind { watch.answer(x.id, r, s == .allow); break } }
        case .reading(let m): picked = m
        case .heat: break
        case .sense(let x): if sense == x { day.toggle() } else { sense = x }
        case .who: day.toggle()
        case .access: NSWorkspace.shared.open(shown.settings)
        case .key: key.toggle()
        case .kinds: grouped.toggle()
        case .group(let g): opened.formSymmetricDifference([g.rawValue])
        case .app(let n): if let a = app(n) { hover = nil; watch.look(at: a) }
        case .pause(let n): if let a = app(n), a.paused || a.can_pause { watch.toggle(a) }
        case .more: more.toggle()
        case .console: watch.openConsole()
        case .snooze: watch.snooze(!snoozed)
        case .settings: openSettings()
        case .quit: NSApp.terminate(nil)
        }
    }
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

    /// Waits a third of a second, so passing over a line says nothing. Moving on from one note to the next is quicker.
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
        LineField.drag(lines, from: was, to: p, rows.compactMap { r in if case .more = r.kind { return nil }; return .init(r.id, CGPoint(x: 16, y: r.line), CGPoint(x: MenuPanel.width - 16, y: r.line), r.width) })
    }
    func note(_ s: Spot) -> Note? {
        let r = watch.reading, more = "Right-click for more."
        func one(_ g: Note.Sign, _ t: String, _ h: String) -> Note { Note(lines: [.init(sign: g, text: t)], hint: h) }
        switch s {
        case .reading(.memory): return one(.thick(5), "\(Words.size(r.usedBytes ?? UInt64(Double(watch.totalMB) * Double(r.usedPercent) / 100) << 20)) of \(Words.size(UInt64(watch.totalMB) << 20)) in use", "Click to rank apps by it. " + more)
        case .reading(.cpu): return one(.wave(5), "\(Int(r.cpu))% of the processor is busy", "Click to rank apps by it. " + more)
        case .reading(.gpu): return one(.wave(5), "\(Int(r.gpu))% of the graphics is busy", "Click to rank apps by it. " + more)
        case .heat: return one(.flat, ["Temperature is normal", "Warm, which is normal when working", "Hot, so it has slowed down to cool", "Too hot. Save your work and give it air"][min(3, max(0, r.heat))], more)
        case .sense(let x):
            let now = users(x), last = watch.today.users(x).first
            return one(now.isEmpty ? .flat : .bead, !can(x) ? "This account can\u{2019}t tell who is using it" : !now.isEmpty ? "\(Self.names(now.map(\.app))) \(now.count == 1 ? "is" : "are") using it now" : last.map { "\($0.app), last at \(Self.clock($0.when))" } ?? (x == .keyboard ? "Nobody is following it" : "Not used today"), "Click to see who. " + more)
        case .pause(let n): guard let a = app(n) else { return nil }
            return one(.felt, a.paused ? "Lifts the felt, and \(n) carries on" : "Calls and downloads may drop", "Click to \(a.paused ? "resume" : "pause"), or press Space.")
        case .group(let g):
            guard let r = rows().first(where: { $0.spot == s }), case .group(_, let l, let open) = r.kind else { return nil }; _ = g
            return Note(lines: [.init(sign: .flat, text: l.count == 1 ? "One line, for one app" : "\(l.count) lines twisted, one for each app"), .init(sign: .thick(4), text: "Together: \(Words.size(UInt64(l.reduce(0) { $0 + $1.memory_mb }) << 20)) of memory")], hint: "Click to \(open ? "close" : "open"). " + more)
        case .app(let n): guard let a = app(n) else { return nil }
            let load = max(a.cpu_percent, a.gpu_percent), what = a.gpu_percent > a.cpu_percent ? "graphics" : "processor"
            var l = [Note.Line(sign: .thick(min(7, max(0.9, Lines.width(gb: Double(a.memory_mb) / 1024, total: Double(watch.totalMB) / 1024)))), text: "Thickness: \(Words.size(UInt64(a.memory_mb) << 20)) of memory")]
            l.append(a.paused ? .init(sign: .felt, text: "Felt: held still until you resume it") : load < 1 ? .init(sign: .flat, text: "Movement: none, it is idle") : .init(sign: .wave(min(5.5, 1 + Double(load) * 0.16)), text: "Movement: \(load)% of the \(what)"))
            for x in beads(a) { l.append(.init(sign: .bead, text: "Bead: \(Words.doing(x.uses))")) }
            return Note(lines: l, hint: "Click for its last hour. " + more)
        default: return nil
        }
    }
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

    // MARK: keyboard

    /// Where Tab goes, in order.
    func spots() -> [Spot] {
        var s: [Spot] = Offers.agent == nil ? [] : [.ask]
        if watch.alerts.contains(where: { if case .ask = $0.kind { return true }; return false }) { s += [.deny, .allow] }
        s += [.reading(.memory), .reading(.cpu), .reading(.gpu), .heat] + Self.senses.map { .sense($0) } + [.who] + (day ? [.access] : []) + [.key, .kinds]
        return s + rows().map(\.spot) + [.console, .snooze, .settings, .quit]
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
            if hover != nil || key || day || watch.open != nil { point(at: nil); hover = nil; key = false; day = false; watch.open = nil } else { close() }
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
        case .group(let g): return "\(g.title), " + (note(s)?.lines.map(\.text).joined(separator: ". ") ?? "")
        case .sense(let x): return "\(x == .keyboard ? "Keyboard and mouse" : x.rawValue.capitalized), \(note(s)?.lines[0].text ?? "")"
        case .reading, .heat: return note(s)?.lines[0].text ?? ""
        case .pause(let n): return (app(n)?.paused == true ? "Resume " : "Pause ") + n
        case .ask: return "Ask \(Offers.agent?.name ?? "")"; case .deny: return "Don\u{2019}t allow"; case .allow: for x in watch.alerts { if case .ask(let r) = x.kind { return r.verb == "pause" ? "Pause" : "Resume" } }; return "Allow"; case .access: return "Change access"; case .who: let l = watch.today.users(shown).first; return sentence(shown) + (users(shown).isEmpty && l != nil ? ", \(Self.clock(l!.when))" : "")
        case .key: return key ? "Hide key" : "Key"; case .kinds: return grouped ? "One list" : "By kind"; case .more: return more ? "Show fewer" : "Show more"
        case .console: return "Console"; case .snooze: return snoozed ? "Unsnooze" : "Snooze"; case .settings: return "Settings"; case .quit: return "Quit"
        }
    }
    func figure(_ a: AppLoad) -> String {
        guard a.paused else { return by.word(a) }
        if let w = watch.paused.first(where: { $0.name == a.name })?.askedBy, w != "You" { return "Paused by \(w)" }
        return "Paused, \(Words.size(UInt64(a.memory_mb) << 20))"
    }
}
