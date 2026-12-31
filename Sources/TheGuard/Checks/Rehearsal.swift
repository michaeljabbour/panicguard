import AppKit
import SwiftUI
import TheGuardCore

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
        let l = await labels(); check("drill: recovery offers to resume", l.contains("Resume Drill")); if !l.contains("Resume Drill") { print("      it shows \(l), the board has \(watch.alerts.map(\.key))") }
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
        guard Lit.shared.on else { print("The screen is locked or asleep, and macOS shows checks nothing then. Unlock it and try again."); exit(2) }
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
                check("recovered: offers Resume", l.contains { $0.hasPrefix("Resume") }); _ = await press("Keep paused"); watch.paused = []
            } else if name == "crash" { var reports = 0; let was = watch.openReports; watch.openReports = { reports += 1 }; let o = await press("See what happened"); watch.openReports = was; check("crash: See what happened opens the reports", o && reports == 1)
            } else { let o = await press(name == "capture" || name == "update" ? "Not now" : name == "agent" ? "Don’t allow" : name == "report" ? "Don’t send" : name == "quit" ? "Cancel" : name == "agent-paused" ? "Keep paused" : "OK"); check("\(name): closes", o) }
            await wait(); check("\(name): nothing left behind", watch.alerts.isEmpty && panel?.isVisible == false)
        }
        await fireDrill()
        await menuCloses()
        check("never took over from the app in front", grabs.isEmpty); if !grabs.isEmpty { print("      " + grabs.joined(separator: "\n      ")) }
        print(failures == 0 ? "Rehearsal passed." : "\(failures) problem(s)."); exit(failures == 0 ? 0 : 1)
    }
}
