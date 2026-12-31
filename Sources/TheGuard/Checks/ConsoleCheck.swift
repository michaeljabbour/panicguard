import AppKit
import SwiftUI
import TheGuardCore

/// Drives the real console from inside the app: presses its parts the way VoiceOver does, drags along the record, and checks what changes.
/// Made-up data, a window too faint to see, and nothing takes the keyboard. Run with --check-console.
@MainActor enum ConsoleCheck {
    private struct Part { let e: AXUIElement, role, name, value, id: String, actions: [String] }
    private static func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
    private static func parts() -> [Part] {
        let app = AXUIElementCreateApplication(getpid()); AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); var out: [Part] = []
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 40 else { return }; var a: CFArray?; AXUIElementCopyActionNames(e, &a); func s(_ k: String) -> String { get(e, k) as? String ?? "" }
            let t = s(kAXTitleAttribute), d2 = s(kAXDescriptionAttribute); out.append(Part(e: e, role: s(kAXRoleAttribute), name: d2.isEmpty ? t : d2, value: s(kAXValueAttribute), id: s("AXIdentifier"), actions: a as? [String] ?? []))
            for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, d + 1) }
        }
        for w in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] where get(w, kAXTitleAttribute) as? String == "TheGuard Console" { walk(w, 0) }
        return out
    }
    private static func part(_ s: String) -> Part? { parts().first { $0.id == s || $0.name == s } }
    /// Custom actions are listed as "Name:<title>" and a few lines more.
    private static func offers(_ p: Part) -> [String] { p.actions.compactMap { a in a.hasPrefix("Name:") ? String(a.dropFirst(5).prefix { $0 != "\n" }) : nil } }
    @discardableResult private static func press(_ s: String, _ act: String? = nil) async -> Bool {
        guard let p = part(s) else { return false }; let a = act.flatMap { x in p.actions.first { $0.hasPrefix("Name:" + x) } } ?? (act == nil ? kAXPressAction : act!)
        let ok = AXUIElementPerformAction(p.e, a as CFString) == .success; await wait(0.4); return ok
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }

    static func run(_ app: AppDelegate) async {
        var bad = 0; func say(_ t: String, _ ok: Bool, _ more: String = "") { print((ok ? "ok    " : "FAIL  ") + t + (ok || more.isEmpty ? "" : ": " + more)); if !ok { bad += 1 } }
        guard Lit.shared.on else { print("The screen is locked or asleep, and macOS shows checks nothing then. Unlock it and try again."); exit(2) }
        setvbuf(stdout, nil, _IOLBF, 0); app.makeConsole()
        guard let w = app.console, let m = app.model, let v = w.contentView else { print("FAIL  no console"); exit(1) }
        w.alphaValue = 0.02; w.ignoresMouseEvents = true; w.level = .floating; w.saysKey = true; w.orderFrontRegardless(); NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w); await wait(1.5)
        let watch = AppDelegate.watch; m.period = .day; let day = ConsoleStudio.model(.day); m.range = day.range; m.points = day.points; m.named = day.named; m.marks = day.marks; m.reports = day.reports; await wait(0.6)
        // Past the window, which holds back the first click on a window that isn't in front. This one never is.
        var held: NSView?
        func mouse(_ t: NSEvent.EventType, _ x: Double, _ y: Double) { if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: v.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseUp ? 0 : 1) { if t == .leftMouseDown { held = v.hitTest(v.convert(e.locationInWindow, from: nil)) }; t == .leftMouseDown ? held?.mouseDown(with: e) : t == .leftMouseUp ? held?.mouseUp(with: e) : held?.mouseDragged(with: e) } }

        // C1
        let free = parts().first { $0.value.contains("free of") || $0.name.contains("free of") }; say("now: says how much is free", (free.map { $0.name + $0.value } ?? "").contains("46 GB"), "\(String(describing: free))")
        say("now: opens AI tools in Settings", await press("console.connections") && m.tab == .settings && m.section == .tools)
        say("settings: both permissions are available", part("Connect Antigravity MCP") != nil && part("Connect Antigravity usage") != nil)
        say("settings: one button checks every connection", part("console.tools.repair") != nil)
        say("settings: the instructions can be copied", part("Copy instructions") != nil)
        m.tab = .now; await wait(0.5)
        say("now: opens AI activity", await press("console.activity") && m.tab == .agents && m.agentPage == .health)
        say("agents: no second setup page", part("Setup") == nil && part("Manage all") == nil)
        m.tab = .now; await wait(0.5)
        say("now: opens this computer", await press("console.computer") && m.tab == .computer)
        say("computer: readings without registration controls", parts().contains { ($0.name + $0.value).contains("Memory available") } && part("AI tools") == nil && part("Connect Antigravity MCP") == nil)
        say("computer: container details", await press("Containers") && parts().contains { ($0.name + $0.value).contains("Docker") })
        say("computer: hardware details", await press("Hardware") && part("How to read the gauges") != nil)
        say("computer: disk use", await press("Disk use") && (part("Measure again") ?? part("Measure")) != nil)
        say("computer: open ports", await press("Ports") && parts().contains { ($0.name + $0.value).contains("Open ports") })
        watch.resources.failures = [LaunchIssue(app: "Blender", detail: "It stopped within ten seconds.", repeated: true)]; await wait(0.4)
        say("computer: an app that failed to start can be investigated", parts().contains { ($0.name + $0.value).contains("Repeated startup failures") } && part("console.investigate") != nil); watch.resources.failures = []
        m.tab = .now; await wait(0.5)
        // C2, and the action table's rows for a bundle and the record
        let bundle = part("Music"); say("bundle: offers everything without a mouse", bundle.map { Set(["Pause", "Show in Finder", "Never pause it", "Quit it…"]).isSubset(of: offers($0)) } ?? false, "\(bundle?.actions ?? [])")
        say("bundle: a protected one offers no pause", part("Terminal").map { !offers($0).contains("Pause") } ?? false)
        await press("Music"); say("bundle: click follows it", m.follow == "Music"); await press("Music"); say("bundle: click again lets go", m.follow == nil)
        func key(_ c: Int, _ s: String) { if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: UInt16(c)) { w.sendEvent(e) } }
        // A made-up Tab only starts the keyboard off in a window that isn't really in front. After that, this is what Tab does.
        // Return is only pressed on an app: the buttons on the way there open other things.
        var stops = 0; key(48, "\t"); await wait(0.2)
        while m.keyed == nil, stops < 40 { stops += 1; w.selectNextKeyView(nil); await wait(0.1) }
        let on = m.keyed; if on != nil { key(36, "\r"); await wait(0.2) }
        say("bundle: Tab reaches it and Return follows it", on != nil && m.follow == on && m.tab == .now, "on \(on ?? "nothing") after \(stops), following \(m.follow ?? "nothing"), \(m.tab)"); m.follow = nil
        let rec = 56 + (v.bounds.height - 56 - 256) + 120, left = 96.0, wide = v.bounds.width - 120
        mouse(.leftMouseDown, left + wide * 0.8, rec); mouse(.leftMouseUp, left + wide * 0.8, rec); await wait(0.4); say("record: click goes there", m.pos.map { abs(m.fraction($0) - 0.8) < 0.01 } ?? false, "\(String(describing: m.pos))")
        let one = part("Xcode")?.value; mouse(.leftMouseDown, left + wide * 0.8, rec); for i in 1...10 { mouse(.leftMouseDragged, left + wide * (0.8 - Double(i) * 0.06), rec) }; mouse(.leftMouseUp, left + wide * 0.2, rec); await wait(0.4)
        say("record: dragging redraws the bundles as they were", m.pos.map { abs(m.fraction($0) - 0.2) < 0.01 } ?? false && one != nil && part("Xcode")?.value != one, "\(one ?? "-") then \(part("Xcode")?.value ?? "gone")")
        say("past: nothing can be paused", !parts().contains { offers($0).contains("Pause") || offers($0).contains("Resume") || offers($0).contains("Quit it…") }); say("past: Back to now is there", part("console.now") != nil)
        let r = part("console.record"); say("record: offers everything without a mouse", r.map { p in let o = offers(p); return o.contains { $0.hasPrefix("Go to") } && o.contains("Replay from here") && o.contains("Copy this moment") } ?? false, "\(r?.actions ?? [])")
        let p0 = m.pos; await press("console.record", kAXIncrementAction); say("record: VoiceOver moves through time", m.pos != p0 && m.past)
        await press("console.now"); say("past: Back to now goes back", !m.past)
        // Replay
        let began = Date(); await press("console.replay"); say("replay: starts from the beginning", m.playing && m.pos.map { m.fraction($0) < 0.15 } ?? false); await press("console.replay"); say("replay: stops where it is", !m.playing && m.past)
        await press("console.now"); let t0 = Date(); await press("console.replay"); while m.playing, Date().timeIntervalSince(t0) < 15 { await wait(0.05) }; let took = Date().timeIntervalSince(t0)
        say(String(format: "replay: a whole day takes %.1f seconds and ends at now", took), abs(took - 10) < 1 && !m.past); _ = began
        await wait(0.3)      // the bundles are drawn as of now again
        // Right-click, without showing anything
        func menu(_ x: Double, _ y: Double) -> [String] { guard let e = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: x, y: v.bounds.height - y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return [] }
            var h = v.hitTest(v.convert(e.locationInWindow, from: nil)); while let x = h { if let n = x.menu(for: e), !n.items.isEmpty { n.update(); return n.items.map(\.title) }; h = x.superview }; return [] }
        let got = menu(left + wide * 0.5, rec); say("record: right-click offers the same", got.contains("Replay from here") && got.contains("Copy this moment"), "\(got)")
        // Where its name is, asked of the window itself, so a new arrangement doesn't move it out from under the click.
        func place(_ s: String) -> CGPoint? {
            guard let e = part(s)?.e, let a = get(e, kAXPositionAttribute), let b = get(e, kAXSizeAttribute), let top = NSScreen.screens.first?.frame.maxY else { return nil }
            var o = CGPoint.zero, z = CGSize.zero; AXValueGetValue(a as! AXValue, .cgPoint, &o); AXValueGetValue(b as! AXValue, .cgSize, &z)
            return CGPoint(x: o.x - w.frame.minX + min(20, z.width / 2), y: o.y + z.height / 2 - (top - w.frame.maxY))
        }
        let at = place("Music"), g2 = at.map { menu($0.x, $0.y) } ?? []; say("bundle: right-click offers the same", g2.first == "Pause" && g2.last == "Quit it…", "\(g2) at \(String(describing: at))")
        mouse(.leftMouseDown, left + wide * 0.5, rec); mouse(.leftMouseUp, left + wide * 0.5, rec); await wait(0.4); let k0 = m.pos; key(123, "\u{F702}"); await wait(0.3); let k1 = m.pos; key(124, "\u{F703}"); key(124, "\u{F703}"); await wait(0.3)
        say("record: Left goes back and Right goes on", k0 != nil && k1 != nil && k1! < k0! && m.pos! > k0!, "\(String(describing: k0)) \(String(describing: k1)) \(String(describing: m.pos))"); m.toNow(); await wait(0.3)
        // C3, a crash mark and a report
        let mark = part("console.mark"); say("crash mark: says what crashed, and when", mark?.name.contains("3 app crashes") ?? false, mark?.name ?? "none"); say("crash mark: offers the record's choices", mark.map { offers($0).contains("Replay from here") } ?? false)
        await press("console.mark"); say("crash mark: opens its report", m.tab == .history && m.current != nil && part("console.story") != nil); say("report: an agent can investigate it", part("console.investigate") != nil)
        say("report: the raw text isn't the first thing shown", !parts().contains { $0.value.contains("bug_type") }); await press("console.raw"); say("report: and is one click away", parts().contains { $0.value.contains("bug_type") })
        let rep = part("console.report"); say("report: offers everything without a mouse", rep.map { Set(["Show in Finder", "Copy the report"]).isSubset(of: offers($0)) } ?? false, "\(rep?.actions ?? [])")
        let rows = parts().filter { $0.id == "console.report" }; if let x = rows.last { AXUIElementPerformAction(x.e, kAXPressAction as CFString) }; await wait(0.4); say("report: click shows what happened", m.picked == ConsoleModel.notes)
        // C4
        m.tab = .settings; w.setContentSize(ConsoleView.least); await wait(0.4)
        // Whatever doesn't fit the smallest window has to be within reach of scrolling, so the part that scrolls must end inside the window.
        func scrolling(_ x: NSView) -> [NSScrollView] { ((x as? NSScrollView).map { [$0] } ?? []) + x.subviews.flatMap(scrolling) }
        for s in SettingsSection.allCases {
            await press("console.section." + s.rawValue); let a = scrolling(v).map { ($0.convert($0.bounds, to: nil), $0.documentView?.frame.height ?? 0) }.filter { $0.0.minX > 200 }
            say("settings: all of \(s.rawValue) can be reached in the smallest window", m.section == s && !a.isEmpty && a.allSatisfy { $0.0.minY >= -1 && $0.0.height > 60 }, "\(a)")
        }
        func ground() -> String { let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: b); let c = b.colorAt(x: 20, y: b.pixelsHigh - 20)!; return "\(Int(c.redComponent * 255)),\(Int(c.greenComponent * 255)),\(Int(c.blueComponent * 255))" }
        let dark = ground(); Prefs.d.setVolatileDomain(["finish": "navy", "movement": true, "protected": [String](), "agentsPause": "ask"], forName: UserDefaults.argumentDomain); NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: Prefs.d); await wait(0.8); say("settings: a new finish shows at once", ground() != dark, "\(dark) then \(ground())")
        // The bar at the top is under the window's own title bar. It has to get the clicks.
        w.setContentSize(ConsoleView.usual); await wait(0.5)
        let bar = place("console.tab.Now") ?? .zero
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: bar.x, y: v.bounds.height - bar.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) } }; await wait(0.5); say("tabs: a click gets through the title bar", m.tab == .now)
        // Feedback. In made-up data its browser and its GitHub do nothing.
        let desk = watch.feedback; await press("console.feedback"); say("feedback: its button opens it", desk.showing && part("feedback") != nil)
        await press("Continue on GitHub"); say("feedback: with nothing written, nothing goes", desk.book.reports.isEmpty)
        for c in "Slow" { key(0, String(c)); await wait(0.05) }; say("feedback: typing goes straight in", desk.text == "Slow", "\(desk.text) \(String(describing: w.firstResponder))"); desk.text = "The menu opens slowly. Every time."
        await press("Idea"); say("feedback: the kinds can be pressed", desk.kind == .idea); await press("See exactly what goes"); let all = parts().map { $0.name + $0.value }.joined(separator: "\n")
        say("feedback: shows word for word what goes", all.contains("The menu opens slowly. Every time.") && all.contains(desk.systemLine) && all.contains(desk.note.code)); await press("Back"); await press("Continue on GitHub")
        say("feedback: then it waits to be sent there", desk.tab == .yours && desk.book.reports.map(\.status) == [.waiting] && part("Open it again") != nil); await press("Remove"); say("feedback: and can be taken away", desk.book.reports.isEmpty)
        await press("Close feedback"); say("feedback: closes", !desk.showing && part("feedback") == nil)
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        await wait(2); var a = cpu(); await wait(5); print(String(format: "      open, with every line moving: %.1f%% of one core", (cpu() - a) / 5 * 100))
        // A week of the record, read while the window goes on answering.
        let big = FileManager.default.temporaryDirectory.appendingPathComponent("theguard-check-\(getpid())"), now = Date(), who = ConsoleStudio.apps.map { Usage(name: $0.0, bundlePath: nil, memory: UInt64($0.2 * 1_073_741_824)) }
        let wrote = await Task.detached { let r = Recorder(folder: big); for i in 0..<120_960 { r.add(Sample(Reading(time: now.addingTimeInterval(Double(i - 120_960) * 5), cpu: Double(i % 90), usedBytes: 18 << 30), apps: i % 12 == 0 ? who : nil)) }; r.flush(); return true }.value
        let q = ConsoleModel(folder: big); var last = Date(), worst = 0.0; q.period = .week; while wrote, q.named.isEmpty || !q.loaded, Date().timeIntervalSince(now) < 40 { await wait(0.005); worst = max(worst, Date().timeIntervalSince(last)); last = Date() }
        try? FileManager.default.removeItem(at: big); say(String(format: "a week loads, and the window never waits more than %.0f ms", worst * 1000), q.named.count > 4000 && q.points.count > 400 && worst < 0.1, "\(q.named.count) \(q.points.count)")
        w.saysKey = false; w.orderOut(nil); await wait(1); a = cpu(); await wait(4); let u = (cpu() - a) / 4 * 100; say(String(format: "hidden, it uses %.2f%% of a core", u), u < 1); w.close(); await wait(0.3); say("closed means gone", app.console == nil && app.model == nil)
        _ = watch; print(bad == 0 ? "The console works." : "\(bad) problem(s)."); exit(bad == 0 ? 0 : 1)
    }
}
