import AppKit
import SwiftUI
import TheGuardCore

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
        offered = []
        await mouse(.leftMouseDown, .heat)
        await soon("Heat opens thermal details") { offered == ActionTable[.reading].more.map(\.rawValue) }
        await mouse(.leftMouseDown, .reading(.cpu)); await soon("A reading: a click ranks by it") { m.by == .cpu }; await key(18, [], "1"); await soon("1 ranks by memory") { m.by == .memory }
        await key(125); await soon("Down moves to the first app") { m.cursor == m.rows()[0].spot }; await key(49, [], " "); await soon("Space pauses it") { w.paused.count == 1 }; await key(49, [], " "); offered = []; await key(36, .control, "\r"); await soon("Control-Return opens its list") { offered == ActionTable[.line].more.map(\.rawValue) }
        await key(48, [], "\t"); await soon("Tab moves on") { m.cursor == m.rows()[1].spot }
        // What VoiceOver is told, asked the way VoiceOver asks.
        _ = actions(win); await rest(); let heard = actions(win)
        for (n, l) in [("Music, ", m.offer(.app("Music"))), ("CPU", m.offer(.reading(.cpu))), ("Camera", m.offer(.sense(.camera)))] { let want = l.filter(\.on).map(\.title), got = heard.first { $0.0.hasPrefix(n) }?.1 ?? []; say("VoiceOver: \(n.prefix { $0 != "," }) has everything on right-click, in order", got.filter(want.contains) == want) }
        let read = labels(win), told = read.contains("TheGuard version " + Watch.version); say("The menu shows which version this is", told); if !told { print("      read out: \(read)") }
        m.click(.feedback)
        await soon("Report sits beside the open menu") { app.menuIsOpen && app.reportFrame.map { !$0.intersects(win.frame) } == true }
        w.feedback.close()
        await soon("Closing feedback returns to the menu") { app.reportFrame == nil && app.menuIsOpen && win.isKeyWindow }
        m.canExpand = true; await rest()
        await mouse(.leftMouseDown, .size, x: 0.5)
        await soon("Large opens in place") {
            app.menuIsOpen && m.wide && win.frame.width >= 645
        }
        await key(53)
        await soon("Escape returns to the small menu") { !m.wide && win.frame.width < 400 && app.menuIsOpen }
        guard app.menuIsOpen else { return false }        // someone clicked elsewhere, which closes it, as it should
        await key(53); await key(53); try? await Task.sleep(for: .seconds(1)); say("Escape closes the menu", !app.menuIsOpen)
        offered = app.markMenu().items.compactMap { $0.representedObject as? String }; say("The mark: right-click offers what the table says", offered == ActionTable[.mark].more.map(\.rawValue))
        said.forEach { tell($0.0, $0.1) }; return true
    }
    /// The menu hangs from the menu bar, where asking from outside doesn't find it, so this asks its window.
    /// Everything that is read out. A plain text gives its label as its value.
    private static func labels(_ win: NSWindow) -> [String] {
        var out: [String] = []
        func walk(_ e: Any, _ d: Int) {
            guard d < 25, let o = e as? NSObject else { return }; func ask(_ s: String) -> Any? { o.responds(to: Selector((s))) ? o.perform(Selector((s)))?.takeUnretainedValue() : nil }
            for s in ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"] { if let l = ask(s) as? String, !l.isEmpty { out.append(l) } }
            for c in ask("accessibilityChildren") as? [Any] ?? [] { walk(c, d + 1) }
        }
        if let v = win.contentView { walk(v, 0) }; return out
    }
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
        guard Lit.shared.on else { print("The screen is locked or asleep, and macOS shows checks nothing then. Unlock it and try again."); exit(2) }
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
