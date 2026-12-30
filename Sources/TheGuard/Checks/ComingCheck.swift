import AppKit
import TheGuardCore

/// Settings that are never written anywhere.
final class Scratch: UserDefaults {
    var held: [String: Any] = [:]
    override func object(forKey k: String) -> Any? { held[k] }
    override func set(_ v: Any?, forKey k: String) { held[k] = v }
    override func bool(forKey k: String) -> Bool { held[k] as? Bool ?? false }
    override func string(forKey k: String) -> String? { held[k] as? String }
}

/// Walks first run and quitting through the real windows, pressing buttons the way VoiceOver would. Settings and login are stand-ins.
/// scripts/check-coming.sh runs it, and checks what only another program can see.
@MainActor enum ComingCheck {
    static func run(_ app: AppDelegate, _ how: String) async {
        guard Lit.shared.on else { print("Unlock the display before testing the welcome and quit windows."); exit(2) }
        var bad = 0; func say(_ t: String, _ ok: Bool) { print((ok ? "ok    " : "FAIL  ") + t); fflush(stdout); if !ok { bad += 1 } }
        func wait(_ s: Double = 0.7) async { try? await Task.sleep(for: .seconds(s)) }
        func buttons() async -> [String] { for _ in 0..<12 { let l = Rehearsal.find(nil) + popover(nil); if !l.isEmpty { return l }; await wait(0.25) }; return [] }
        func press(_ n: String) async -> Bool { _ = await buttons(); let ok = Rehearsal.find(n) == ["pressed"] || popover(n) == ["pressed"]; await wait(); return ok }
        /// A popover hangs from the menu bar, so it isn't among the app's windows. This asks what is at each point of it instead.
        func popover(_ press: String?) -> [String] {
            func get(_ e: AXUIElement, _ k: String) -> String? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v as? String }
            guard let f = NSApp.windows.first(where: { $0.isVisible && "\(type(of: $0))".contains("Popover") })?.frame, let top = NSScreen.screens.first?.frame.maxY else { return [] }
            let me = AXUIElementCreateApplication(getpid()); var out: [String] = []
            for y in stride(from: f.minY + 8, to: f.maxY, by: 12) { for x in stride(from: f.minX + 8, to: f.maxX, by: 40) {
                var e: AXUIElement?; guard AXUIElementCopyElementAtPosition(me, Float(x), Float(top - y), &e) == .success, let e, get(e, kAXRoleAttribute) == kAXButtonRole else { continue }
                let n = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { get(e, $0) }.first { !$0.isEmpty } ?? ""
                if n == press { return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success ? ["pressed"] : [] }
                if !out.contains(n) { out.append(n) }
            } }
            return out
        }
        await wait(2)
        switch how {
        case "welcome":
            let d = Scratch(); var asked: [Bool] = [], allow = true
            func open(_ up: Bool = false, _ login: Bool = false) -> (Welcome, NSWindow) {
                let m = Welcome(d, upgrading: up, login: login) { asked.append($0); return allow }, w = Welcome.window(m); m.close = { [weak w] in w?.close() }
                w.alphaValue = 0.02; w.ignoresMouseEvents = true; w.orderFrontRegardless(); return (m, w)
            }
            func saved() -> Int { d.held.count }
            var (m, w) = open(); await wait()
            say("first run: is \(Int(w.frame.width)) wide", w.frame.width == 316)
            for (i, b) in ["Show me", "Next", "Next"].enumerated() { let ok = await press(b); say("first run: \(b) goes on", ok && m.step == i + 1) }
            say("first run: nothing is saved or switched on before Start", saved() == 0 && asked.isEmpty)
            w.close(); await wait(); say("first run: closing it changes nothing", saved() == 0 && asked.isEmpty)
            (m, w) = open(); m.step = 2; await wait(2.5); say("first run: the felt comes down", m.held); let up = await press("Let go"); say("first run: and can be lifted", up && !m.held)
            m.step = 1; await wait(); var rang = 0; let o = NotificationCenter.default.addObserver(forName: LineField.touched, object: nil, queue: nil) { n in let k = n.userInfo?["slips"] as? Int ?? 0; MainActor.assumeIsolated { rang += k } }
            for y in stride(from: 40.0, through: 180, by: 10) {      // the pointer, coming down across all five lines
                guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 150, y: 456 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { break }
                func tell(_ v: NSView) { if v is Pointer.V { v.mouseMoved(with: e) }; v.subviews.forEach(tell) }; w.contentView.map(tell); await wait(0.03)
            }
            NotificationCenter.default.removeObserver(o); say("first run: running the pointer across touches each line, \(rang) of 5", rang == 5)
            m.step = 3; await wait(); allow = false; let s = await press("Start")
            say("first run: if macOS says no to login, it says so and stays", s && asked == [true] && m.problem != nil && w.isVisible && d.bool(forKey: "welcomed")); let done = await press("Done"); say("first run: Done closes it", done && !w.isVisible)
            d.held = [:]; asked = []; allow = true; (m, w) = open(); m.step = 3; await wait(); let t = await press("Start")
            say("first run: Start saves, opens at login, and closes", t && asked == [true] && d.bool(forKey: "welcomed") && saved() == 1 && !w.isVisible)
            d.held = [:]; asked = []; d.set("ask", forKey: "agentsPause"); (m, w) = open(true, false); m.step = 3; await wait(); _ = await press("Start")
            say("upgrading: what was chosen before stays", asked.isEmpty && d.string(forKey: "agentsPause") == "ask" && saved() == 2)
        case "touch":       // for a hand, or a program with a pointer: says each time a line is touched, for a minute
            let m = Welcome(Scratch(), upgrading: false, login: false) { _ in true }, w = Welcome.window(m); m.step = 1; w.orderFrontRegardless()
            let o = NotificationCenter.default.addObserver(forName: LineField.touched, object: nil, queue: nil) { _ in print("touched"); fflush(stdout) }; await wait(60); NotificationCenter.default.removeObserver(o)
        case "stuck": await wait(6); sleep(60)
        default:
            let s = Studio.panelWatch(.calm, paused: how != "farewell"), w = AppDelegate.watch; w.apps = s.apps; w.reading = s.reading; w.paused = s.paused
            app.toggleMenu(); await wait(1)
            if how == "farewell" { print("going"); fflush(stdout); NSApp.terminate(nil); return }
            NSApp.terminate(nil); await wait(1)
            var b = await buttons(); say("quitting: asks, with \(b)", app.menuIsOpen && Set(b).isSuperset(of: ["Stay", "Quit"]))
            let stay = await press("Stay"); say("quitting: Stay stays", stay && !app.menuIsOpen)
            // As a menu command does: close the menu and quit in one go. The question must survive the menu's closing.
            app.toggleMenu(); await wait(1); app.toggleMenu(); NSApp.terminate(nil); await wait(1); b = await buttons(); say("quitting: asks again the next time, with \(b)", b.contains("Stay"))
            if bad > 0 { exit(1) }
            print("going"); fflush(stdout); if how == "signal" { kill(getpid(), SIGTERM) } else { _ = await press("Quit") }
            await wait(3); say("quitting: gone", false)
        }
        exit(bad == 0 ? 0 : 1)
    }
}
