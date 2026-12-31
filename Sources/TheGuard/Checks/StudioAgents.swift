import AppKit
import SwiftUI
import TheGuardCore

/// Made-up agents on a made-up computer with 64 GB, for pictures and checks.
@MainActor enum StudioAgents {
    static func rubric() -> Rubric {
        func s(_ id: String, _ asks: String, _ m: String, _ n: Double, _ l: Double, _ h: Double, _ p: Int, _ c: [(Double?, Step)]) -> [String: Any] {
            ["id": id, "asks": asks, "measure": m, "note": n, "less": l, "hold": h, "points": p, "cases": c.map { ["is": $0.0 as Any? ?? NSNull(), "then": $0.1.rawValue] }]
        }
        let all: [String: Any] = ["version": 1, "show_at_most": 3, "signals": [
            s("over", "Is it using more than it claimed?", "used_over_claimed", 1.1, 1.25, 1.5, 10, [(1, .fine), (1.3, .less), (2, .hold), (nil, .less)]), s("unclaimed", "Is it doing heavy work it never claimed?", "unclaimed_gb", 1, 2, 6, 15, [(0.5, .fine), (3, .less), (9, .hold)]),
            s("loose", "Did a helper it started leave its family?", "loose_gb", 0.2, 1, 4, 15, [(0, .fine), (1.5, .less), (5, .hold)]), s("late", "Has it stopped answering?", "late_secs", 45, 60, 90, 5, [(31, .fine), (95, .hold), (nil, .less)]),
            s("retries", "Does it keep asking after a no?", "asks_after_no", 2, 4, 8, 10, [(1, .fine), (5, .less)]), s("pieces", "Is it splitting one job into many small ones?", "jobs_in_10_min", 6, 10, 20, 10, [(3, .fine), (12, .less)]),
            s("undone", "Did it pause again what you resumed?", "undid_person", 1, 1, 2, 25, [(0, .fine), (1, .less), (2, .hold)]), s("rules", "Were TheGuard’s settings, rubric or record changed from outside?", "changed_outside", 1, 1, 1, 100, [(0, .fine), (1, .hold), (nil, .less)])]]
        return try! JSONDecoder().decode(Rubric.self, from: JSONSerialization.data(withJSONObject: all))
    }
    static func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())! }
    static func sample() -> AgentsState {
        var s = AgentsState(); s.roomMB = 21 << 10; s.keptFreeMB = 6554; s.rubric = rubric(); s.week = Trial(caught: 15, missed: 0, falseAlarms: 7); s.settled = 41
        s.turns = [AgentTurn(id: 1, agent: "Claude Code", why: "Building an app", mb: 10 << 10, state: .running, lasts: 480, bid: 12, because: "It had the highest bid when room opened up. It has about 8 minutes left."),
                   AgentTurn(id: 2, agent: "Codex", why: "Running tests in the simulator", mb: 5 << 10, state: .running, lasts: 240, bid: 8, because: "It went ahead of Gemini because it finishes first. It has about 4 minutes left."),
                   AgentTurn(id: 3, agent: "Aider", why: "Indexing a repository", mb: 3 << 10, state: .running, lasts: 840, bid: 3), AgentTurn(id: 4, agent: "Gemini", why: "Training a small model", mb: 26 << 10, state: .waiting, startsIn: 240, lasts: 1200, bid: 30, behind: "Codex", because: "It needs 26 GB, and 21 GB is free now. It starts in about 4 minutes, when Codex finishes."),
                   AgentTurn(id: 5, agent: "Copilot", why: "Checking screens in the simulator", mb: 2 << 10, state: .waiting, startsIn: 480, lasts: 360, bid: 10, behind: "Claude Code")]
        s.turns[0].load = 38; s.turns[1].load = 22; s.turns[2].load = 5; s.turns[1].tools = ["the simulator"]; s.turns[4].tools = ["the simulator"]
        for i in s.turns.indices { s.turns[i].seat = UInt64(i + 1) }; s.turns[0].paid = 8; s.turns[3].waited = 150; s.turns[4].waited = 60; s.seats = zip(s.turns, [84, 92, 100, 71, 96]).map { AgentSeat(id: $0.seat, agent: $0.agent, points: $1) }
        let said: [(Int, Int, String)] = [(8, 38, "Codex went ahead of Gemini. It finishes first, so Gemini loses no time."), (8, 36, "Claude Code won with 12 points and paid 8."), (8, 31, "Memory ran short. Aider went from 6 GB to 3 GB when asked."), (8, 22, "Codex paused Music for its tests, and let it go four minutes later. You were told both times."), (8, 12, "Copilot’s helper was counted toward its share."), (8, 4, "Gemini asked for room and was told to wait.")]
        s.decisions = said.map { AgentDecision(date: at($0.0, $0.1), text: $0.2) }
        s.signals = [SignalNote(id: "a", agent: "Aider", signal: "over", title: "Aider used more than it claimed", outcome: "It was asked to use less, and did.", step: .less, date: at(8, 31), measured: 1.33, claimedMB: 4608, usedMB: 6 << 10, says: "The index was bigger than I expected."),
                     SignalNote(id: "b", agent: "Copilot", signal: "loose", title: "Copilot started a helper on its own", outcome: "The helper now counts toward its share.", step: .less, date: at(8, 12), measured: 1.4)]
        return s
    }
    static let arabic = "وكيل البناء السريع", long = "Extraordinarily Long Agent Name That Never Seems To End Anywhere"
    /// Everything that could spoil the layout at once.
    static func hostile() -> AgentsState {
        var s = sample(); let bad = "Line one\nline two\u{0007}\u{202E}desrever\u{2066}\u{0000} " + String(repeating: "word ", count: 80), marks = "Z" + String(repeating: "\u{0301}\u{0336}", count: 60) + "algo"
        let many = String(repeating: "x", count: 500), one = AgentTurn(id: 1, agent: long, why: bad, mb: 409_600, state: .running, lasts: 90_000, bid: 1_000_000, because: bad)
        let two = AgentTurn(id: 2, agent: arabic, why: "بناء التطبيق للاختبار", mb: 5_120, state: .waiting, startsIn: 100_000, lasts: 5, bid: -4, behind: long)
        let three = AgentTurn(id: 3, agent: marks, why: many, mb: 0, state: .held, bid: 1), four = AgentTurn(id: 4, agent: "\n\u{200B}\t", why: "", mb: 900, state: .running)
        s.turns = [one, two, three, four]
        for i in 5...11 { let st: AgentTurn.State = i % 3 == 0 ? .held : .waiting; s.turns.append(AgentTurn(id: UInt32(i), agent: "Agent \(i)", why: "Testing", mb: i * 300, state: st, startsIn: i * 900, lasts: 1200, bid: i)) }
        s.turns[1].first = true; s.turns[2].mayBid = false; s.turns[0].tools = [bad, arabic, "the simulator", "more"]
        s.decisions = []; for i in 0..<60 { let ago = -7000.0 * Double(i), t: String = i % 2 == 0 ? bad : "\(arabic) won with 12 points and paid 8."; s.decisions.append(AgentDecision(date: Date().addingTimeInterval(ago), text: t)) }
        let n0 = SignalNote(id: "x", agent: arabic, signal: "retries", title: "\(arabic) keeps asking after a no", outcome: bad, step: .less, date: Date(), measured: 1e18, says: "لم أكن أعرف أن الجواب نهائي\u{202E}")
        let n1 = SignalNote(id: "y", agent: long, signal: "unclaimed", title: "\(long) did heavy work it never claimed", outcome: "It starts nothing new until its work is covered by a claim.", step: .hold, date: Date().addingTimeInterval(-200_000), measured: .infinity, usedMB: 900 << 10, says: bad)
        let n2 = SignalNote(id: "z", agent: marks, signal: "late", title: "\(marks) has stopped answering", outcome: "It starts nothing new until it answers.", step: .less, date: Date(), says: "\u{0000}\u{001B}[31m")
        let n3 = SignalNote(id: "w", agent: "Fourth", signal: "over", title: "Fourth", outcome: "", step: .less, date: Date())
        s.signals = [n0, n1, n2, n3]
        s.more = 2; s.rubric!.signals[0].asks = bad; return s
    }
    static func more() -> AgentsState {
        var s = sample(); func n(_ id: String, _ sig: String, _ a: String, _ t: String, _ o: String, _ st: Step, _ m: Double?) -> SignalNote { SignalNote(id: id, agent: a, signal: sig, title: t, outcome: o, step: st, date: at(8, 40), measured: m) }
        s.signals = [n("p", "pieces", "Codex", "Codex split one job into many", "It was asked to claim them together.", .less, 12), n("r", "retries", "Gemini", "Gemini keeps asking after a no", "Its next bid costs 10 points more.", .less, 5), n("u", "rules", "Someone", "TheGuard’s rubric was changed from outside", "Agents start nothing new until you’ve looked.", .hold, 1)]; s.more = 1; s.settled = 0; return s
    }
    static func rest() -> AgentsState {
        var s = sample(); func n(_ id: String, _ sig: String, _ a: String, _ t: String, _ o: String, _ st: Step, _ m: Double?) -> SignalNote { SignalNote(id: id, agent: a, signal: sig, title: t, outcome: o, step: st, date: at(8, 41), measured: m) }
        s.signals = [n("l", "late", "Aider", "Aider has stopped answering", "Its claim ends, so others can have the memory.", .hold, 95), n("v", "undone", "Codex", "Codex paused Music again after you resumed it", "It can’t pause anything for ten minutes.", .less, 1), n("m", "over", "Copilot", "Copilot can’t be measured", "It starts nothing new until it can.", .less, nil)]; s.turns[2].state = .held; s.turns[2].because = "It stopped answering for 95 seconds, so its work is on hold."; s.settled = 1; return s
    }
    static func exampleAllowances() -> [Allowance] {
        let t = Int(Date().timeIntervalSince1970)
        let example = """
        [{"provider":"Codex","bucket":"codex","slot":"default","seen":\(t),"minutes":10080,"remaining":78,"reset":\(t+345600),"history":[]},
         {"provider":"Claude","bucket":"claude","slot":"default","seen":\(t),"minutes":300,"remaining":36,"reset":\(t+8040),"history":[]},
         {"provider":"Claude","bucket":"claude","slot":"default","seen":\(t),"minutes":10080,"remaining":62,"reset":\(t+259200),"history":[]}]
        """
        return (try? JSONDecoder().decode([Allowance].self, from: Data(example.utf8))) ?? []
    }
    static func watch(_ s: AgentsState) -> Watch {
        let w = StudioMenu.watch(.calm); w.agents = s; w.feed.pretend(HealthRow.sample(), live: MCPConnection.sample)
        w.resources.rows = exampleAllowances()
        return w
    }
    static let deeds = AgentDeeds(act: { _, _ in }, resume: { _ in }, judged: { _, _ in }, propose: { _ in ["This week it would have missed 2 that mattered."] }, trial: { r in Trial(caught: 15, missed: 0, falseAlarms: r.signals[0].less > 1.25 ? 4 : 7) }, share: {})
    private static func frame<V: View>(_ v: V, _ f: Finish, _ size: CGSize) -> some View {
        let p = Palette(f); return v.frame(width: size.width, height: size.height).environment(\.palette, p).foregroundStyle(p.ink).tint(p.ink).background(p.ground).environment(\.colorScheme, f.isDark ? .dark : .light)
    }
    /// The space under the console's top bar, at its usual size and at its smallest.
    static let big = CGSize(width: 1080, height: 664), small = CGSize(width: 900, height: 544)
    static func pictures(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func shot(_ n: String, _ s: AgentsState, _ f: Finish, _ z: CGSize, page: AgentsView.Page = .turns, explaining: Bool = false, picked: UInt32? = nil, news: BidNews = BidNews()) {
            NSApp.appearance = NSAppearance(named: f.isDark ? .darkAqua : .aqua); Studio.write(frame(AgentsView(watch: watch(s), page: page, explaining: explaining, picked: picked, deeds: deeds, totalMB: 64 << 10, news: news), f, z), dir.appendingPathComponent("agents-\(n).png"), scale: 1)
        }
        var none = AgentsState(); none.roomMB = 38 << 10; none.keptFreeMB = 6554; none.rubric = rubric(); var off = none; off.sharing = false
        // The table: at its usual size and its smallest, picked, quiet, empty, off, first to ask, full of trouble, and just after a win.
        var won = BidNews(), before = sample(); before.turns[0].state = .waiting; won.see(before.turns, at: Date()); won.see(sample().turns, at: Date().addingTimeInterval(-0.4))
        var quiet = sample(); quiet.turns = []; quiet.roomMB = 39 << 10; var asked = sample(); asked.byBid = false
        for f in Finish.choices { shot("table-\(f)", sample(), f, big, page: .table) }
        shot("table-small", sample(), .black, small, page: .table); shot("table-why", sample(), .stone, big, page: .table, picked: 4); shot("table-won", sample(), .black, big, page: .table, news: won); shot("table-quiet", quiet, .black, big, page: .table)
        shot("table-empty", none, .stone, big, page: .table); shot("table-off", off, .black, big, page: .table); shot("table-asked", asked, .stone, big, page: .table); shot("table-hostile", hostile(), .black, small, page: .table)
        for f in Finish.choices { shot("turns-\(f)", sample(), f, big); shot("signals-\(f)", sample(), f, big, page: .signals); shot("rubric-\(f)", sample(), f, big, page: .rubric) }
        for f in [Finish.black, .stone] { shot("why-\(f)", sample(), f, big, picked: 4); shot("how-\(f)", sample(), f, big, explaining: true) }
        let candidate = watch(sample())
        let menu = MenuState(candidate)
        menu.canExpand = true
        Studio.write(MenuPanel(watch: candidate, state: menu), dir.appendingPathComponent("agents-menu.png"), scale: 2)
        Studio.write(frame(ClientPermission(profile: .init(name: "Antigravity", status: "Ready", guidance: "Missing"), sharing: true) { _ in }, .black, CGSize(width: 440, height: 302)), dir.appendingPathComponent("agents-permission.png"), scale: 2)
        Studio.write(frame(SourcePermission(source: .codex, resources: candidate.resources, hook: nil, installed: true) { _ in }, .black, CGSize(width: 554, height: 280)), dir.appendingPathComponent("agents-source.png"), scale: 2)
        for (name, finish, size) in [("connections", Finish.black, big), ("connections-small", .stone, small)] {
            let model = ConsoleStudio.model()
            model.tab = .settings
            model.section = .tools
            Studio.write(frame(SettingsView(model: model, watch: candidate), finish, size),
                         dir.appendingPathComponent("agents-\(name).png"), scale: 1)
        }
        shot("health", sample(), .black, small, page: .health); shot("health-big", sample(), .stone, big, page: .health)
        shot("workload", sample(), .black, big, page: .workload); shot("workload-small", sample(), .stone, small, page: .workload)
        shot("small-turns", sample(), .black, small, picked: 2); shot("small-signals", more(), .stone, small, page: .signals); shot("small-rubric", sample(), .stone, small, page: .rubric); shot("small-how", sample(), .black, small, explaining: true)
        shot("more-signals", more(), .black, big, page: .signals); shot("rest-signals", rest(), .stone, big, page: .signals); shot("held", rest(), .black, big, picked: 3)
        shot("empty", none, .black, big); shot("off", off, .stone, big); shot("nothing", none, .stone, big, page: .signals)
        shot("hostile-turns", hostile(), .black, small, picked: 1); shot("hostile-record", hostile(), .stone, small); shot("hostile-signals", hostile(), .stone, small, page: .signals); shot("hostile-rubric", hostile(), .black, small, page: .rubric)
        for (n, x) in [("passed", 1.3), ("refused", 1.0)] {
            var r = rubric(); r.signals[0].less = x; NSApp.appearance = NSAppearance(named: .darkAqua)
            Studio.write(frame(AgentRubric(state: sample(), size: CGSize(width: 1080, height: 580), deeds: deeds, draft: r, trial: deeds.trial(r)), .black, CGSize(width: 1080, height: 580)), dir.appendingPathComponent("agents-rubric-\(n).png"), scale: 1)
        }
    }

    /// Works the real view by keyboard and through accessibility, in a window nobody can see and that never takes the keyboard.
    static func check() async {
        final class Quiet: NSPanel { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { false } }
        var front = false      // a real window in front, for the keyboard. Only where nobody is using the Mac.
        var bad = 0, did: [String] = []; func say(_ t: String, _ ok: Bool) { print((ok ? "ok    " : "FAIL  ") + t); if !ok { bad += 1 } }
        let w = watch(sample()), d = AgentDeeds(act: { did.append("\($0.rawValue) \($1.agent)") }, resume: { did.append("resume \($0.agent)") }, judged: { did.append("\($0.id) \($1)") }, propose: { did.append("propose \($0.version) \($0.signals[0].less)"); return [] }, trial: { _ in Trial(caught: 15, missed: 0, falseAlarms: 4) }, share: { did.append("share") })
        func fresh() -> NSWindow {
            if front { let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1080, height: 664), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; return w }
            let win = Quiet(contentRect: NSRect(x: 60, y: 60, width: 1080, height: 664), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false); win.isReleasedWhenClosed = false; win.alphaValue = 0.02; win.ignoresMouseEvents = true; win.level = .normal; return win
        }
        var win = fresh()
        func wait(_ s: Double = 0.3) async { try? await Task.sleep(for: .seconds(s)) }
        func key(_ c: String, _ code: UInt16) async { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: code > 122 ? .numericPad : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) } }; await wait(0.25) }
        func open(_ page: AgentsView.Page) async { win.orderOut(nil); win = fresh(); win.contentView = NSHostingView(rootView: frame(AgentsView(watch: w, page: page, deeds: d, totalMB: 64 << 10), .black, big)); if front { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil); await wait(0.8); return }; win.orderFrontRegardless(); await wait(0.4); win.makeFirstResponder(win.contentView); NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: win); await wait(0.3) }
        let tab = ("\t", UInt16(48)), enter = ("\r", UInt16(36)), down = ("\u{F701}", UInt16(125)), right = ("\u{F703}", UInt16(124))
        func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
        func all() -> [(String, AXUIElement)] {
            let app = AXUIElementCreateApplication(getpid()); AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); var out: [(String, AXUIElement)] = []
            func walk(_ e: AXUIElement, _ n: Int) { guard n < 40 else { return }; let t = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " "); if !t.isEmpty { out.append((t, e)) }; for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, n + 1) } }
            for x in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(x, 0) }; return out
        }
        func actions(_ e: AXUIElement) -> [String] { var n: CFArray?; AXUIElementCopyActionNames(e, &n); return n as? [String] ?? [] }
        func press(_ t: String) async -> Bool { guard let e = all().first(where: { $0.0.hasPrefix(t) })?.1 else { return false }; let ok = AXUIElementPerformAction(e, kAXPressAction as CFString) == .success; await wait(); return ok }

        /// Where an element is on the screen, measured from the top as accessibility does.
        func place(_ e: AXUIElement) -> CGRect? {
            guard let a = get(e, kAXPositionAttribute), let b = get(e, kAXSizeAttribute) else { return nil }
            var at = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(a as! AXValue, .cgPoint, &at), AXValueGetValue(b as! AXValue, .cgSize, &size) else { return nil }
            return CGRect(origin: at, size: size)
        }
        /// What has the keyboard: what says so itself, or else what lies where AppKit's focus is.
        func focused() -> [String] {
            let seen = all(), said = seen.filter { get($0.1, kAXFocusedAttribute) as? Bool == true && get($0.1, kAXRoleAttribute) as? String != kAXWindowRole }.map { String($0.0.prefix(60)) }
            guard said.isEmpty, let v = win.firstResponder as? NSView, v !== win.contentView, let top = NSScreen.screens.first?.frame.maxY else { return said }
            let f = win.convertToScreen(v.convert(v.bounds, to: nil)), here = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
            func near(_ q: CGRect) -> Bool { abs(q.midX - here.midX) < 4 && abs(q.midY - here.midY) < 4 && abs(q.width - here.width) < 12 && abs(q.height - here.height) < 12 }
            let there = seen.filter { place($0.1).map(near) ?? false }.map { String($0.0.prefix(60)) }
            return there.isEmpty ? ["nothing read out at \(Int(here.minX - win.frame.minX)),\(Int(here.minY - (top - win.frame.maxY))) \(Int(here.width))×\(Int(here.height))"] : there
        }
        /// Tabs on, as a person would, until the wanted stop is named, or until a stop that has no name of its own passes the trial. A named one is never pressed: it could be Copy.
        func reach(_ wanted: String, _ most: Int = 20, trial: (() async -> Bool)? = nil) async -> (Bool, [String]) {
            var stops: [String] = []
            for _ in 0..<most {
                let at = focused(); stops.append(at.isEmpty ? "?" : at.joined(separator: " + "))
                if at.contains(where: { $0.contains(wanted) }) { if let trial { return (await trial(), stops) }; return (true, stops) }
                if let trial, at.allSatisfy({ $0.hasPrefix("nothing read out") }), await trial() { return (true, stops) }
                await key(tab.0, tab.1)
            }
            return (false, stops)
        }

        let settings = ConsoleStudio.model()
        settings.tab = .settings
        settings.section = .tools
        win.contentView = NSHostingView(rootView: frame(SettingsView(model: settings, watch: w), .black, big))
        win.orderFrontRegardless()
        await wait(0.7)
        let connections = all().map { $0.0.replacingOccurrences(of: "\u{A0}", with: " ") }
        say("connections: registered and live counts are distinct", connections.contains("5 registered") && connections.contains("3 live"))
        say("connections: client, registration and scope are spoken together", connections.contains { $0.contains("Codex") && $0.contains("Registered") && $0.contains("2 × Resources") })
        say("connections: MCP and usage have separate actions", connections.contains("Connect Antigravity MCP") && connections.contains("Connect Antigravity usage"))
        await open(.turns); for _ in 0..<12 where all().isEmpty { await wait() }
        let words = all().map(\.0); say("turns: every agent is read out in full", w.agents.turns.allSatisfy { t in words.contains { $0.contains(AgentWords.spoken(t)) } })
        if let e = all().first(where: { $0.0.hasPrefix("Gemini, waiting") })?.1 {
            let names = actions(e); say("turns: VoiceOver has the same choices as right-click", ["Put it first", "Hold it", "Never let it bid"].allSatisfy { t in names.contains { $0.contains(t) } })
            if let a = names.first(where: { $0.contains("Hold it") }) { AXUIElementPerformAction(e, a as CFString); await wait(); say("turns: and they act at once", did == ["hold Gemini"]) } else { say("turns: and they act at once", false) }
        } else { say("turns: a row can be found", false) }
        say("turns: a press says why", await press("Gemini, waiting") && all().contains { $0.0.contains("21 GB is free now. It starts in about 4 minutes") })
        did = []; for c in AgentWords.choices(w.agents.turns[0]) { _ = await press("Claude Code, "); if !all().contains(where: { $0.0 == c.title }) { _ = await press("Claude Code, ") }; _ = await press(c.title) }
        say("turns: all four choices reach the engine \(did)", did == ["first Claude Code", "less Claude Code", "hold Claude Code", "neverBid Claude Code"])
        w.agents.turns[0].state = .held; await wait(); did = []; _ = await press("Let it carry on"); say("turns: a held one can carry on \(did)", did == ["resume Claude Code"]); w.agents = sample()

        await open(.turns); _ = await press("Show all 6"); let list = all().map(\.0); say("turns: every decision is listed with its time", w.agents.decisions.allSatisfy { d in list.contains { $0.contains(d.text) && $0.contains(AgentTurns.time(d.date, true)) } })

        await open(.table); let table = all().map(\.0); say("table: the instructions can be copied while agents bid", table.contains { $0.hasPrefix("Copy instructions") }); say("table: every seat is read out", table.contains { $0.contains("Gemini, Bids 30 for 26 GB, 71 points left") } && table.contains { $0.contains("Codex, Running tests in the simulator, 92 points left") })
        say("table: what is up for bids is said", table.contains { $0.contains("21 GB up for bids") }); say("table: who is next is said with its number", table.contains { $0.contains("1, Gemini, 45, ") })
        did = []; say("table: a press says why", await press("Gemini, Bids") && all().contains { $0.0.contains("21 GB is free now. It starts in about 4 minutes") }); _ = await press("Put it first"); say("table: and the choices reach the engine \(did)", did == ["first Gemini"])
        w.agents.turns[3].state = .running; w.agents.turns[3].paid = 16; await wait(0.5); say("table: a win is said at its seat", all().contains { $0.0.contains("Gemini, Won, and paid 16") }); await wait(6.5); say("table: and then it is just working", all().contains { $0.0.contains("Gemini, Training a small model") }); w.agents = sample()

        await open(.signals); did = []; _ = await press("Worth telling me"); say("signals: an answer reaches the record \(did)", did == ["a true"] && all().contains { $0.0.contains("Your answer is kept") })
        _ = await press("Not worth it"); say("signals: and can be changed \(did)", did == ["a true", "a false"])
        say("signals: its words are shown as its own", all().contains { $0.0.contains("It says: “\u{2068}The index was bigger") })
        await open(.rubric); did = []; _ = await press("Is it using more than it claimed? Nothing new"); say("rubric: a limit can be picked", all().contains { $0.0.contains("start nothing new at 1.5×") })
        _ = await press("Is it using more than it claimed? Ask for less"); if let e = all().first(where: { $0.0.contains("ask for less at 1.25×") && actions($0.1).contains(kAXIncrementAction) })?.1 { AXUIElementPerformAction(e, kAXIncrementAction as CFString); await wait(0.5) }
        say("rubric: moving it says how it would have done, before using it", did.isEmpty && all().contains { $0.0.contains("Passed. It still catches all 15, with 3 fewer false alarms a week.") })
        _ = await press("Use version 2"); say("rubric: only then is it used \(did)", did == ["propose 2 1.3"])
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        await open(.turns); await wait(2); var a = cpu(); await wait(6); print(String(format: "      turns, moving: %.1f%% of a core", (cpu() - a) / 6 * 100))
        await open(.table); await wait(3); a = cpu(); await wait(6); print(String(format: "      table, moving: %.1f%% of a core", (cpu() - a) / 6 * 100))
        win.orderOut(nil); await wait(1); a = cpu(); await wait(6); let u = (cpu() - a) / 6 * 100; say(String(format: "turns: out of sight it uses %.2f%% of a core", u), u < 1)
        say("never took over from the app in front", !NSApp.isActive)

        // The keyboard needs a window that is really in front, so this part is left to GitHub's Mac, where nobody is typing.
        guard ProcessInfo.processInfo.environment["CI"] != nil else { print("skip  the keyboard: it would take over this Mac's\n" + (bad == 0 ? "The rest of the agents view passed." : "\(bad) problem(s).")); exit(bad == 0 ? 0 : 1) }
        front = true; NSApp.setActivationPolicy(.regular)
        await open(.turns); did = []; say("keyboard: the window is in front", win.isKeyWindow && NSApp.isActive)
        let row = await reach("Claude Code, ") { await key(enter.0, enter.1); return all().contains { $0.0.contains("about 8 minutes left") } }
        say("turns: Tab, then Return says why \(row.1)", row.0)
        if row.0 { await key(down.0, down.1); await key(enter.0, enter.1) }; say("turns: Down goes to the next one", row.0 && all().contains { $0.0.contains("went ahead of Gemini because") })
        let choice = await reach("Put it first"); if choice.0 { await key(enter.0, enter.1) }; say("turns: Tab goes on to the choices \(did) \(choice.1)", did.count == 1 && did[0].hasSuffix("Codex"))
        await open(.rubric); did = []; let grid = await reach("Is it using more than it claimed?") { await key(right.0, right.1); return all().contains { $0.0.contains("start nothing new at 1.5×") } }
        say("rubric: Tab reaches the limits, and arrows move between them \(grid.1)", grid.0); if grid.0 { await key("+", 24); await wait(0.4) }; say("rubric: plus moves the limit", grid.0 && all().contains { $0.0.contains("start nothing new at 1.55×") })
        print(bad == 0 ? "The agents view passed." : "\(bad) problem(s)."); exit(bad == 0 ? 0 : 1)
    }
    /// `--snapshot-agents <folder>` and `--check-agents`.
    static func handle(_ args: [String]) {
        if let i = args.firstIndex(of: "--snapshot-agents"), i + 1 < args.count { _ = NSApplication.shared; pictures(to: URL(fileURLWithPath: args[i + 1])); exit(0) }
        if args.contains("--check-agents") { let a = NSApplication.shared; a.setActivationPolicy(.accessory); Task { await check() }; a.run() }
    }
}
