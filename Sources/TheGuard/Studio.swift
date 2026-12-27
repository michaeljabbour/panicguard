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
        case "capture": return AlertItem(kind: .capture, message: Words.captureStuck)
        default: return AlertItem(kind: .warning, message: Words.runningOut(u, seconds: 42), iconPath: path)
        }
    }
    static let names = ["warning", "critical", "stuck", "recovered", "cpu", "crash", "capture", "agent", "privacy"]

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
        w.privacyWorks = true; w.recent = (0..<62).map { i in let x = Double(i); return Reading(time: Date().addingTimeInterval(x - 62), freePercent: 40, cpu: 38 + 22 * sin(x / 6) + 8 * sin(x / 2.3), gpu: 45 + 30 * sin(x / 9 + 1)) }
        if big { w.access = [Access(app: "Claude", uses: .screen, ai: true, since: 0), Access(app: "Music", uses: .microphone, ai: false, since: 0)] }
        if big && !paused { w.open = "Music"; w.trend = (0..<40).map { 2000 + $0 * $0 * 5 }; w.appReports = [] }
        w.events = [Event(text: "Memory is back to normal"), Event(date: Date().addingTimeInterval(-300), text: "Music is filling up memory fast")]
        if paused { w.paused = [PausedApp(name: "Music", bundlePath: "/System/Applications/Music.app", startedBy: nil, mainPid: 0, members: [:], memory: 14 << 30)] }
        return w
    }

    static func sampleConsole() -> ConsoleModel {
        let m = ConsoleModel(folder: nil), now = Date()
        func d(_ k: Diagnostic.Kind, _ n: String, _ ago: Double, _ a: String? = nil) -> Diagnostic { Diagnostic(file: "/example/\(n)-\(ago)", date: now.addingTimeInterval(-ago * 3600), kind: k, name: n, program: n, amount: a, span: 3400) }
        m.reports = [d(.macCrash, "macOS", 1), d(.appCrash, "Blender", 20), d(.appCrash, "Blender", 40), d(.heavyDisk, "Spotlight search", 2, "2.1 GB"), d(.heavyProcessor, "Photos", 5, "90 seconds")]
        for i in 0..<200 {
            let x = Double(i), free = i < 120 ? 70 - i / 4 : i < 150 ? max(5, 40 - (i - 120)) : 62
            let r = Reading(time: now.addingTimeInterval((x - 200) * 18), freePercent: free, cpu: 30 + 25 * sin(x / 9), gpu: 20 + 15 * cos(x / 14))
            m.samples.append(Sample(r))
        }
        m.loaded = true; m.picked = m.important.first?.id; return m
    }
    static func busyWatch() -> Watch { let w = panelWatch(.calm); w.reading.cpu = 100; w.apps = w.apps.map { var a = $0; if a.name == "Preview" { a.cpu_percent = 71; a.rag = .amber }; return a }; return w }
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
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            NSApp.appearance!.performAsCurrentDrawingAppearance {
                let back = scheme == .dark ? Color(white: 0.28) : Color(white: 0.8)
                let w = Watch(demo: true)
                write(VStack(spacing: 14) {
                    ForEach(names, id: \.self) { AlertCard(watch: w, item: sample($0), opaque: true) }
                    AlertCard(watch: w, item: sample("critical"), opaque: true, confirming: true)
                }.padding(24).background(back).environment(\.colorScheme, scheme), dir.appendingPathComponent("alerts-\(scheme).png"))
                write(HStack(alignment: .top, spacing: 20) {
                    ForEach(0..<3) { i in
                        MenuPanel(watch: i == 0 ? busyWatch() : panelWatch(.warning, paused: i == 2)).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
                    }
                }.padding(24).background(back).environment(\.colorScheme, scheme), dir.appendingPathComponent("menu-\(scheme).png"))
            }
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        for (i, n) in ["live", "console", "timeline"].enumerated() { write(ConsoleView(model: sampleConsole(), watch: panelWatch(.warning, paused: true), tab: i).frame(width: 860, height: 580).environment(\.colorScheme, .light), dir.appendingPathComponent("\(n).png")) }
        for t in Tone.allCases { try? t.wav().write(to: dir.appendingPathComponent("\(t.rawValue).wav")) }
    }
    static func icon(to url: URL) {
        write(ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous).fill(LinearGradient(colors: [Color(red: 0.20, green: 0.24, blue: 0.33), Color(red: 0.08, green: 0.10, blue: 0.15)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            Image(systemName: "shield.fill").font(.system(size: 560)).foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.80, blue: 0.42), Color(red: 0.98, green: 0.58, blue: 0.22)], startPoint: .top, endPoint: .bottom))
            HStack(spacing: 52) { ForEach(0..<2) { _ in RoundedRectangle(cornerRadius: 22).frame(width: 66, height: 220) } }.foregroundStyle(Color(red: 0.10, green: 0.12, blue: 0.18)).offset(y: -18)
        }.frame(width: 1024, height: 1024), url, scale: 1)
    }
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
    private static func find(_ press: String?) -> [String] {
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
        _ = await press("Don't Allow"); await wait(); check("agent: no means no", !state(p).hasPrefix("T") && watch.alerts.isEmpty)
        check("agent: no is respected for a while", watch.asked(.init(verb: "pause", app: "Drill", reason: "Please"), by: "Test Agent", Processes.snapshot(cpu: false)).status == "refused" && watch.alerts.isEmpty); watch.forgetRefusals()
        _ = watch.asked(.init(verb: "pause", app: "Drill", reason: "Again"), by: "Test Agent", Processes.snapshot(cpu: false)); await wait()
        _ = await press("Pause"); await wait(); check("agent: yes pauses it, and says who asked", state(p).hasPrefix("T") && watch.paused.first?.askedBy == "Test Agent")
        if let a = watch.paused.first { watch.resume(a) }; await wait()
        check("agent: protected and unknown apps are refused", ["Finder", "No Such App"].allSatisfy { watch.asked(.init(verb: "pause", app: $0, reason: ""), by: "Test Agent", Processes.snapshot(cpu: false)).status == "refused" })
        check("agent: quitting isn't possible", watch.asked(.init(verb: "quit", app: "Drill", reason: ""), by: "Test Agent", Processes.snapshot(cpu: false)).status == "invalid")
        feed(4, seconds: 12); await wait(1.5)
        check("drill: a second emergency pauses it again", state(p).hasPrefix("T"))
        _ = await press("Quit…"); await wait(); _ = await press("Quit Drill"); await wait(2.5)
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
                let q = await press("Quit…"); check("critical: Quit asks first", q); await wait(); shoot("critical-confirm")
                let c = await labels(); check("critical: Cancel is offered", c.contains("Cancel") && watch.alerts.count == 1)
                _ = await press("Cancel"); await wait()
                let k = await press("Keep Paused"); check("critical: Keep Paused closes the card", k)
            } else if name == "recovered" {
                check("recovered: offers Resume", l.contains { $0.hasPrefix("Resume") }); _ = await press("Not Yet"); watch.paused = []
            } else { let o = await press(name == "capture" ? "Not Now" : name == "agent" ? "Don't Allow" : "OK"); check("\(name): closes", o) }
            await wait(); check("\(name): nothing left behind", watch.alerts.isEmpty && panel?.isVisible == false)
        }
        await fireDrill()
        check("never took over from the app in front", grabs.isEmpty); if !grabs.isEmpty { print("      " + grabs.joined(separator: "\n      ")) }
        print(failures == 0 ? "Rehearsal passed." : "\(failures) problem(s)."); exit(failures == 0 ? 0 : 1)
    }
}
