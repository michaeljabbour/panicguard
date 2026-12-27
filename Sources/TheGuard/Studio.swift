import AppKit
import TheGuardCore
import SwiftUI

/// Made-up situations, for demos, screenshots and design review. Nothing here touches a real app.
@MainActor enum Studio {
    static func sample(_ name: String) -> AlertItem {
        let path = ["/Applications/Blender.app", "/System/Applications/Music.app"].first { FileManager.default.fileExists(atPath: $0) }
        let app = Processes.name((path ?? "Blender.app") + "/")
        let u = Usage(name: app, bundlePath: path, memory: 14 << 30, cpu: 1100)
        let p = PausedApp(name: app, bundlePath: path, startedBy: nil, mainPid: 0, members: [:], memory: 14 << 30)
        switch name {
        case "critical": return AlertItem(kind: .paused(p), message: Words.paused(p), iconPath: path)
        case "stuck": return AlertItem(kind: .critical, message: Words.criticalNotPaused(u, automatic: true), iconPath: path)
        case "recovered": return AlertItem(kind: .good, message: Words.recovered([p]), iconPath: path)
        case "cpu": return AlertItem(kind: .warning, message: Words.cpu(u), iconPath: path)
        case "crash": let r = PanicReport(file: "/", date: Date(), process: "Safari", summary: ""); return AlertItem(kind: .crash(r), message: Words.crashed(r, before: Sample(Reading(freePercent: 70))))
        case "agent": let r = AgentAsk(who: "Claude", verb: "pause", app: app, reason: "Your build needs the memory for about ten minutes."); return AlertItem(kind: .ask(r), message: Words.asks(r.who, r.verb, r.app, reason: r.reason), iconPath: path)
        case "privacy": let x = Access(app: "Claude", uses: .screen, ai: true, since: 0); return AlertItem(kind: .privacy(x), message: Words.access(x, first: true), iconPath: "/Applications/Claude.app")
        case "back": return AlertItem(kind: .good, message: Words.back([app]), iconPath: path)
        case "update": return AlertItem(kind: .update, message: Words.newer("0.5", mine: "0.4"))
        case "agent-paused", "quit": return StudioMenu.alert(name)
        case "capture": return AlertItem(kind: .capture, message: Words.captureStuck)
        default: return AlertItem(kind: .warning, message: Words.runningOut(u, seconds: 42), iconPath: path)
        }
    }
    static let names = ["warning", "critical", "stuck", "recovered", "cpu", "crash", "capture", "agent", "privacy", "agent-paused", "quit", "back", "update"]

    static func panelWatch(_ state: Level, paused: Bool = false) -> Watch {
        let w = Watch(demo: true)
        w.level = state
        w.reading = state == .calm ? Reading(freePercent: 71, cpu: 18, gpu: 9) : Reading(freePercent: 11, pressure: 2, cpu: 64, gpu: 38, heat: 1)
        func a(_ n: String, _ p: String, _ mb: Int, _ m: Int, _ c: Int, _ g: Int, _ why: String? = nil) -> AppLoad {
            AppLoad(name: n, rag: Loads.rag(memory: m, cpu: c, gpu: g), memoryMB: mb, memory: m, cpu: c, gpu: g, paused: paused && n == "Music", whyNot: why, path: p)
        }
        let big = state != .calm
        w.apps = [a("Music", "/System/Applications/Music.app", big ? 9800 : 900, big ? 61 : 6, 3, 0), a("Preview", "/System/Applications/Preview.app", 1400, 9, big ? 55 : 12, 34),
                  a("Mail", "/System/Applications/Mail.app", 700, 4, 2, 0), a("Notes", "/System/Applications/Notes.app", 380, 2, 1, 0),
                  a("Terminal", "/System/Applications/Utilities/Terminal.app", 300, 2, 4, 0, "Pausing it could lock you out or break your Mac.")]
        w.privacyWorks = true; let t0 = Date()
        for (n, u, ai, ago, c) in [("Wispr Flow", Sense.microphone, true, 700.0, 9), ("TandemClick", .screen, true, 95, 41), ("Mac screenshot", .screen, false, 4000, 2)] as [(String, Sense, Bool, Double, Int)] { for _ in 0..<c { w.today.began(Access(app: n, uses: u, ai: ai, since: 0), t0.addingTimeInterval(-ago)) } }
        w.access = ["ChatGPT", "TandemClick", "Wispr Flow"].map { Access(app: $0, uses: .keyboard, ai: true, since: 0) }; w.recent = (0..<62).map { i in let x = Double(i); return Reading(time: Date().addingTimeInterval(x - 62), freePercent: 40, cpu: 38 + 22 * sin(x / 6) + 8 * sin(x / 2.3), gpu: 45 + 30 * sin(x / 9 + 1)) }
        if big { w.access += [Access(app: "Claude", uses: .screen, ai: true, since: 0), Access(app: "Music", uses: .microphone, ai: false, since: 0)] }
        if big && !paused { w.open = "Music"; w.trend = (0..<40).map { 2000 + $0 * $0 * 5 }; w.appReports = [] }
        w.events = [Event(text: "Memory is back to normal"), Event(date: Date().addingTimeInterval(-300), text: "Music is filling up memory fast")]
        if paused { w.paused = [PausedApp(name: "Music", bundlePath: "/System/Applications/Music.app", startedBy: nil, mainPid: 0, members: [:], memory: 14 << 30)] }
        return w
    }

    static func write<V: View>(_ v: V, _ url: URL, scale: CGFloat = 2) {
        let host = NSHostingView(rootView: v), size = host.fittingSize
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSApp.appearance; w.isOpaque = false; w.backgroundColor = .clear; w.contentView = host
        host.frame.size = size; host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        r.size = size; host.cacheDisplay(in: host.bounds, to: r)
        guard let d = r.representation(using: .png, properties: [:]) else { print("failed \(url.lastPathComponent)"); return }
        try? d.write(to: url)
    }
    static func snapshots(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        StudioMenu.pictures(to: dir); coming(dir); StudioAgents.pictures(to: dir)
        NSApp.appearance = NSAppearance(named: .aqua)
        ConsoleStudio.snapshots(to: dir)
        for t in Tone.allCases { try? t.wav().write(to: dir.appendingPathComponent("\(t.rawValue).wav")) }
    }
    /// First run, leaving, the marks and the icon.
    static func coming(_ dir: URL) {
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let back = scheme == .dark ? Color(white: 0.28) : Color(white: 0.8), store = Scratch()
            func panel(_ i: Int, _ change: (Welcome) -> Void = { _ in }) -> some View { let m = Welcome(store, upgrading: false, login: false) { _ in true }; m.step = i; m.held = i == 2; change(m); return WelcomeView(model: m, draws: false).finished().clipShape(RoundedRectangle(cornerRadius: 14)) }
            func card<V: View>(_ v: V) -> some View { v.finished().clipShape(RoundedRectangle(cornerRadius: 14)) }
            write(HStack(alignment: .top, spacing: 24) { ForEach(0..<4) { panel($0) }; panel(3) { $0.choices.share = false; $0.choices.login = false; $0.problem = "macOS didn’t allow that. Try System Settings > General > Login Items." } }.padding(24).background(back).environment(\.colorScheme, scheme), dir.appendingPathComponent("welcome-\(scheme).png"))
            let l = Leaving(); l.wave()
            write(HStack(alignment: .top, spacing: 24) { card(LeaveView(held: ["Music"])); card(LeaveView(held: ["Music", "Preview", "Notes"])); card(Farewell(leaving: l, menu: MenuPanel(watch: panelWatch(.calm)))) }.padding(24).background(back).environment(\.colorScheme, scheme), dir.appendingPathComponent("leaving-\(scheme).png"))
            func row(_ k: Double, _ drawn: [Double]) -> some View { HStack(spacing: 14) { ForEach(Mark.allCases, id: \.self) { m in ForEach(drawn, id: \.self) { Image(nsImage: m.image($0)).renderingMode(.template).resizable().frame(width: 22 * k, height: 15.4 * k) } } } }
            write(VStack(alignment: .leading, spacing: 18) { row(1, [1]); row(4, [1]); HStack(spacing: 14) { ForEach([0.12, 0.35, 0.65, 0.85, 1], id: \.self) { Image(nsImage: Mark.well.image($0)).renderingMode(.template).resizable().frame(width: 88, height: 61.6) } } }
                .foregroundStyle(scheme == .dark ? .white : .black).padding(16).background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.93)), dir.appendingPathComponent("marks-\(scheme).png"))
        }
        icon(to: dir.appendingPathComponent("icon.png"))
        write(HStack(alignment: .bottom, spacing: 12) { ForEach([16, 32, 64, 128], id: \.self) { n in Image(nsImage: NSImage(data: AppIcon.png()!)!).resizable().interpolation(.high).frame(width: CGFloat(n), height: CGFloat(n)) } }.padding(12).background(Color(white: 0.8)), dir.appendingPathComponent("icon-sizes.png"), scale: 1)
    }
    static func icon(to url: URL) { do { try AppIcon.png()?.write(to: url) } catch { print("failed \(url.lastPathComponent)") } }
}

/// Drives the real alert panel from inside the app: shows each card, presses its buttons the way VoiceOver would,
/// and checks what happens. Needs no permissions. Run with --rehearse <folder>.
@MainActor final class Rehearsal {
    private let watch: Watch, dir: URL
    private var failures = 0
    private var grabs: [String] = []
    /// Looks after every step, so a brief grab can't hide.
    private func watchFocus(_ at: String) {
        let f = NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        if f || NSApp.isActive || panel?.isKeyWindow == true { grabs.append("\(at): front \(f), active \(NSApp.isActive), key \(panel?.isKeyWindow == true)") }
    }
    init(_ w: Watch, _ dir: URL) { watch = w; self.dir = dir; try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

    private var panel: NSWindow? { NSApp.windows.first { $0.title == "TheGuard" && $0 is NSPanel } }
    /// Asks through the accessibility API, as VoiceOver does. An app may always inspect itself.
    static func find(_ press: String?) -> [String] {
        let app = AXUIElementCreateApplication(getpid())
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
        var out: [String] = [], done = false
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 25, !done else { return }
            if get(e, kAXRoleAttribute) as? String == kAXButtonRole {
                let n = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { get(e, $0) as? String }.first { !$0.isEmpty } ?? ""
                out.append(n)
                if n == press { done = AXUIElementPerformAction(e, kAXPressAction as CFString) == .success; out = done ? ["pressed"] : out }
            }
            for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, d + 1) }
        }
        for w in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
        return out
    }
    private func ask(_ press: String?) async -> [String] { Rehearsal.find(press) }
    /// macOS builds the accessibility tree when first asked, which takes a moment on a busy Mac.
    private func labels() async -> [String] {
        for _ in 0..<12 { let l = await ask(nil); if !l.isEmpty { return l }; await wait(0.25) }
        return []
    }
    private func press(_ n: String) async -> Bool { await ask(n) == ["pressed"] }
    private func shoot(_ name: String) {
        guard let v = panel?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }
    private func check(_ what: String, _ ok: Bool) { watchFocus(what); print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }
    private func wait(_ s: Double = 0.7) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private func state(_ p: Process) -> String { Processes.run("/bin/ps", ["-o", "state=", "-p", "\(p.processIdentifier)"]).trimmingCharacters(in: .whitespacesAndNewlines) }
    private func feed(_ free: Int, seconds: Int) { for _ in 0..<seconds / 2 { clock += 2; watch.take(Reading(time: clock, freePercent: free)) } }
    private var clock = Date()

    private func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
    /// A closed menu must cost nothing. It once went on updating for ever, because nothing told it that it had closed.
    private func menuCloses() async {
        let w = Studio.panelWatch(.warning), win = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 316, height: 700), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: MenuPanel(watch: w)); win.alphaValue = 0.02; win.ignoresMouseEvents = true; win.level = .statusBar; win.orderFrontRegardless(); await wait(1)
        check("menu: knows it's open", w.popoverOpen); win.orderOut(nil); await wait(1); check("menu: knows it has closed", !w.popoverOpen)
        let a = cpu(); await wait(4); let used = (cpu() - a) / 4 * 100; check(String(format: "menu: closed, it uses %.2f%% of a core", used), used < 1)
        win.orderFrontRegardless(); await wait(1); check("menu: knows it's open again", w.popoverOpen); win.close(); await wait(0.5)
    }

    /// The whole emergency, for real, on a throwaway program holding 2 GB.
    private func fireDrill() async {
        let exe = FileManager.default.temporaryDirectory.appendingPathComponent("Drill")
        try? FileManager.default.removeItem(at: exe); try? FileManager.default.copyItem(at: Bundle.main.executableURL!, to: exe)
        let p = Process(); p.executableURL = exe; p.arguments = ["--hold-memory"]
        guard (try? p.run()) != nil else { return check("drill: started", false) }
        defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) }; try? FileManager.default.removeItem(at: exe) }
        for _ in 0..<40 where (Processes.snapshot(cpu: false)[p.processIdentifier]?.memory ?? 0) < 2 << 30 { await wait(0.25) }
        watch.drill(on: p.processIdentifier)
        feed(4, seconds: 12); await wait(1.5); shoot("drill")
        check("drill: the program is really paused", state(p).hasPrefix("T") && watch.paused.map(\.name) == ["Drill"])
        feed(60, seconds: 20); await wait()
        let l = await labels(); check("drill: recovery offers to resume", l.contains("Resume Drill"))
        _ = await press("Resume Drill"); await wait()
        check("drill: it runs again", !state(p).hasPrefix("T") && p.isRunning && watch.paused.isEmpty && watch.alerts.isEmpty)
        let asked = watch.asked(.init(verb: "pause", app: "Drill", reason: "Testing\nthe request"), by: "Test Agent", Processes.snapshot(cpu: false)); await wait()
        check("agent: a pause waits for the person", asked.status == "asked" && !state(p).hasPrefix("T"))
        check("agent: a second request is held off", watch.asked(.init(verb: "pause", app: "Drill", reason: ""), by: "Other", Processes.snapshot(cpu: false)).status == "busy")
        _ = await press("Don’t allow"); await wait(); check("agent: no means no", !state(p).hasPrefix("T") && watch.alerts.isEmpty)
        check("agent: no is respected for a while", watch.asked(.init(verb: "pause", app: "Drill", reason: "Please"), by: "Test Agent", Processes.snapshot(cpu: false)).status == "refused" && watch.alerts.isEmpty); watch.forgetRefusals()
        _ = watch.asked(.init(verb: "pause", app: "Drill", reason: "Again"), by: "Test Agent", Processes.snapshot(cpu: false)); await wait()
        _ = await press("Pause"); await wait(); check("agent: yes pauses it, and says who asked", state(p).hasPrefix("T") && watch.paused.first?.askedBy == "Test Agent")
        if let a = watch.paused.first { watch.resume(a) }; await wait()
        check("agent: protected and unknown apps are refused", ["Finder", "No Such App"].allSatisfy { watch.asked(.init(verb: "pause", app: $0, reason: ""), by: "Test Agent", Processes.snapshot(cpu: false)).status == "refused" })
        check("agent: quitting isn't possible", watch.asked(.init(verb: "quit", app: "Drill", reason: ""), by: "Test Agent", Processes.snapshot(cpu: false)).status == "invalid")
        feed(4, seconds: 12); await wait(1.5)
        check("drill: a second emergency pauses it again", state(p).hasPrefix("T"))
        _ = await press("Quit it…"); await wait(); _ = await press("Quit Drill"); await wait(2.5)
        check("drill: quitting works from paused", !p.isRunning && watch.alerts.isEmpty && watch.paused.isEmpty)
    }

    func run() async {
        await wait(1); watchFocus("at launch, before any card")
        for name in Studio.names {
            let a = Studio.sample(name)
            if name == "recovered", case .paused(let p) = Studio.sample("critical").kind { watch.paused = [p] }
            watch.show(a.kind, a.message, icon: a.iconPath); await wait()
            let l = await labels(); shoot(name)
            check("\(name): card is visible with buttons \(l)", panel?.isVisible == true && !l.isEmpty)
            let f = panel?.frame ?? .zero, s = (NSScreen.main?.visibleFrame ?? .zero)
            check("\(name): fits on the screen", s.insetBy(dx: -1, dy: -1).contains(f) && f.height > 100)
            if name == "critical" {
                check("critical: can take the keyboard when asked", panel?.canBecomeKey == true)
                let q = await press("Quit it…"); check("critical: Quit asks first", q); await wait(); shoot("critical-confirm")
                let c = await labels(); check("critical: Cancel is offered", c.contains("Cancel") && watch.alerts.count == 1)
                _ = await press("Cancel"); await wait()
                let k = await press("Keep paused"); check("critical: Keep paused closes the card", k)
            } else if name == "recovered" {
                check("recovered: offers Resume", l.contains { $0.hasPrefix("Resume") }); _ = await press("Not yet"); watch.paused = []
            } else if name == "crash" { var reports = 0; let was = watch.openReports; watch.openReports = { reports += 1 }; let o = await press("See details"); watch.openReports = was; check("crash: See details opens the reports", o && reports == 1)
            } else { let o = await press(name == "capture" || name == "update" ? "Not now" : name == "agent" ? "Don’t allow" : name == "quit" ? "Cancel" : "OK"); check("\(name): closes", o) }
            await wait(); check("\(name): nothing left behind", watch.alerts.isEmpty && panel?.isVisible == false)
        }
        await fireDrill()
        await menuCloses()
        check("never took over from the app in front", grabs.isEmpty); if !grabs.isEmpty { print("      " + grabs.joined(separator: "\n      ")) }
        print(failures == 0 ? "Rehearsal passed." : "\(failures) problem(s)."); exit(failures == 0 ? 0 : 1)
    }
}

/// Opens and closes the real menu, through the same action a click uses, and checks that closing it leaves nothing behind.
/// Made-up data, and it's on screen for a moment.
@MainActor enum MenuCheck {
    /// Clicks, right-clicks and types in the real menu, with real events, and compares what VoiceOver is offered with the action table.
    private static func touch(_ app: AppDelegate, _ w: Watch, _ tell: (String, Bool) -> Void) async -> Bool {
        var said: [(String, Bool)] = []; func say(_ t: String, _ ok: Bool) { said.append((t, ok)) }
        guard let m = MenuState.latest, let win = m.view(.app("Music"))?.window else { return false }
        var offered: [String] = []; RightClick.V.instead = { offered = $0.items.compactMap { $0.representedObject as? String } }; defer { RightClick.V.instead = nil }
        /// Waits for it to be true, because a busy Mac takes its time.
        func soon(_ t: String, _ ok: () -> Bool) async { for _ in 0..<30 where !ok() { try? await Task.sleep(for: .milliseconds(100)) }; say(t, ok()) }
        func rest() async { try? await Task.sleep(for: .milliseconds(250)) }
        func mouse(_ t: NSEvent.EventType, _ s: MenuState.Spot, x: Double = 0.4) async {
            guard let v = m.view(s) else { return }; let p = v.convert(NSPoint(x: v.bounds.width * x, y: v.isFlipped ? 16 : v.bounds.height - 16), to: nil)
            for k in t == .rightMouseDown ? [t] : [t, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } }; await rest()
        }
        func key(_ c: UInt16, _ f: NSEvent.ModifierFlags = [], _ s: String = "") async { if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c) { NSApp.postEvent(e, atStart: false) }; await rest() }
        for (s, p) in [(MenuState.Spot.app("Music"), ActionRow.Part.line), (.reading(.cpu), .reading), (.sense(.camera), .sense)] { offered = []; await mouse(.rightMouseDown, s); await soon("\(ActionTable[p].name): right-click offers what the table says") { offered == ActionTable[p].more.map(\.rawValue) } }
        offered = []; await mouse(.rightMouseDown, .app("Music"), x: 0.94); await soon("The pause button: right-click offers the same as its line") { offered == ActionTable[.pauseButton].more.map(\.rawValue) }
        await mouse(.leftMouseDown, .app("Music")); await soon("An app's line: a click raises it") { w.open == "Music" }; await key(53); await soon("Escape lowers it, and the menu stays") { w.open == nil && app.menuIsOpen }
        await mouse(.leftMouseDown, .app("Music"), x: 0.94); await soon("The pause button: a click pauses") { w.paused.map(\.name) == ["Music"] }; await mouse(.leftMouseDown, .app("Music"), x: 0.94); await soon("The pause button: a second click resumes") { w.paused.isEmpty }
        await mouse(.leftMouseDown, .reading(.cpu)); await soon("A reading: a click ranks by it") { m.by == .cpu }; await key(18, [], "1"); await soon("1 ranks by memory") { m.by == .memory }
        await key(125); await soon("Down moves to the first app") { m.cursor == m.rows()[0].spot }; await key(49, [], " "); await soon("Space pauses it") { w.paused.count == 1 }; await key(49, [], " "); offered = []; await key(36, .control, "\r"); await soon("Control-Return opens its list") { offered == ActionTable[.line].more.map(\.rawValue) }
        await key(48, [], "\t"); await soon("Tab moves on") { m.cursor == m.rows()[1].spot }
        // What VoiceOver is told, asked the way VoiceOver asks.
        _ = actions(win); await rest(); let heard = actions(win)
        for (n, l) in [("Music, ", m.offer(.app("Music"))), ("CPU", m.offer(.reading(.cpu))), ("Camera", m.offer(.sense(.camera)))] { let want = l.filter(\.on).map(\.title), got = heard.first { $0.0.hasPrefix(n) }?.1 ?? []; say("VoiceOver: \(n.prefix { $0 != "," }) has everything on right-click, in order", got.filter(want.contains) == want) }
        guard app.menuIsOpen else { return false }        // someone clicked elsewhere, which closes it, as it should
        await key(53); await key(53); try? await Task.sleep(for: .seconds(1)); say("Escape closes the menu", !app.menuIsOpen)
        offered = app.markMenu().items.compactMap { $0.representedObject as? String }; say("The mark: right-click offers what the table says", offered == ActionTable[.mark].more.map(\.rawValue))
        said.forEach { tell($0.0, $0.1) }; return true
    }
    /// The menu hangs from the menu bar, where asking from outside doesn't find it, so this asks its window.
    private static func actions(_ win: NSWindow) -> [(String, [String])] {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); var out: [(String, [String])] = []
        func ask(_ o: NSObject, _ s: String) -> Any? { o.responds(to: Selector((s))) ? o.perform(Selector((s)))?.takeUnretainedValue() : nil }        // SwiftUI's own elements answer without saying they can
        func walk(_ e: Any, _ d: Int) {
            guard d < 25, let o = e as? NSObject else { return }
            if let l = (ask(o, "accessibilityCustomActions") as? [NSAccessibilityCustomAction])?.map(\.name), !l.isEmpty { out.append(((ask(o, "accessibilityLabel") ?? ask(o, "accessibilityTitle")) as? String ?? "", l)) }
            for c in ask(o, "accessibilityChildren") as? [Any] ?? [] { walk(c, d + 1) }
        }
        if let v = win.contentView { walk(v, 0) }; return out
    }
    static func run(_ app: AppDelegate) async {
        let w = AppDelegate.watch; w.level = .calm; var bad = 0; func say(_ t: String, _ ok: Bool) { print((ok ? "ok    " : "FAIL  ") + t); if !ok { bad += 1 } }
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        func views() -> Int { return NSApp.windows.filter { "\(type(of: $0))".contains("Popover") }.reduce(0) { $0 + hosts($1.contentView) } }
        func hosts(_ v: NSView?) -> Int { v.map { ("\(type(of: $0))".contains("Hosting") ? 1 : 0) + $0.subviews.reduce(0) { $0 + hosts($1) } } ?? 0 }
        let s = Studio.panelWatch(.calm); w.apps = s.apps; w.today = s.today; w.access = s.access; w.reading = s.reading; w.privacyWorks = true
        try? await Task.sleep(for: .seconds(2))
        for i in 1...3 {
            app.toggleMenu(); try? await Task.sleep(for: .seconds(1)); say("menu \(i): opens, and knows it", app.menuIsOpen && w.popoverOpen)
            app.toggleMenu(); try? await Task.sleep(for: .seconds(1)); say("menu \(i): closes, and knows it", !app.menuIsOpen && !w.popoverOpen)
        }
        var done = false
        for _ in 0..<5 where !done { if !app.menuIsOpen { app.toggleMenu() }; try? await Task.sleep(for: .seconds(1)); w.paused = []; w.apps = s.apps; w.open = nil; if app.menuIsOpen { done = await touch(app, w, say) } }
        say("menu: stayed open long enough to try everything", done); if app.menuIsOpen { app.toggleMenu(); try? await Task.sleep(for: .seconds(1)) }
        say("menu: nothing is left of it", views() == 0)
        let a = cpu(); try? await Task.sleep(for: .seconds(8)); let u = (cpu() - a) / 8 * 100; say(String(format: "menu: closed, the app uses %.2f%% of a core", u), u < 0.5); exit(bad == 0 ? 0 : 1)
    }
}

/// What an open menu costs, with everything changing. Nothing is shown: the window is there, but clear.
@MainActor enum MenuCost {
    static func measure(_ seconds: Double, every: Double) async {
        let w = Studio.panelWatch(.calm), state = MenuState(w); w.access = [Access(app: "Music", uses: .microphone, ai: false, since: 0)]
        let win = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 316, height: 700), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: MenuPanel(watch: w, state: state)); win.alphaValue = 0.02; win.ignoresMouseEvents = true; win.level = .floating; win.orderFrontRegardless()
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        try? await Task.sleep(for: .seconds(2)); let a = cpu(), began = Date(), end = began.addingTimeInterval(seconds), drawn = state.lines.frames
        while Date() < end {
            var r = w.reading; r.time = Date(); r.cpu = .random(in: 10...70); r.gpu = .random(in: 5...60); r.freePercent = .random(in: 68...72); w.reading = r
            w.apps = w.apps.map { var x = $0; x.memory_mb += .random(in: -20...20); x.cpu_percent = .random(in: 0...20); return x }
            try? await Task.sleep(for: .seconds(every))
        }
        let t = Date().timeIntervalSince(began); print(String(format: "open menu: %.1f%% of one core, drawing %.0f times a second%@", (cpu() - a) / t * 100, Double(state.lines.frames - drawn) / t, w.popoverOpen ? "" : ", but hidden")); exit(0)
    }
}
