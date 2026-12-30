import AppKit
import SwiftUI
import TheGuardCore

/// The menu and the alerts, in every state and every finish, with made-up apps.
@MainActor enum StudioMenu {
    enum Scene: String, CaseIterable { case calm, strain, paused, agent, asks, alarm }

    static func watch(_ s: Scene) -> Watch {
        let w = Watch(demo: true), calm = s == .calm, total = calm ? 64.0 : 16.0
        func a(_ n: String, _ gb: Double, _ c: Int, _ g: Int, _ p: String?, can: Bool = true) -> AppLoad {
            let m = Int((gb / total * 100).rounded()), held = n == "Music" && (s == .paused || s == .agent)
            return AppLoad(name: n, rag: Loads.rag(memory: m, cpu: c, gpu: g), memoryMB: Int(gb * 1024), memory: m, cpu: c, gpu: g, paused: held, whyNot: can ? nil : "Pausing it could lock you out or break your Mac.", path: p)
        }
        let sys = "/System/Applications/"
        func small(_ gb: Double, _ c: Int) -> [AppLoad] { [a("Music", gb, c, 0, sys + "Music.app"), a("Preview", 1.4, 52, 36, sys + "Preview.app"), a("Mail", 0.68, 2, 0, sys + "Mail.app"), a("Notes", 0.37, 1, 0, sys + "Notes.app"), a("Terminal", 0.29, 4, 0, sys + "Utilities/Terminal.app", can: false)] }
        switch s {
        case .calm:
            w.reading = Reading(freePercent: 72, cpu: 50, gpu: 50)
            w.apps = [a("Xcode", 4.2, 18, 2, "/Applications/Xcode.app"), a("Preview", 2.9, 4, 3, sys + "Preview.app"), a("Music", 2.2, 2, 0, sys + "Music.app"), a("Claude", 1.8, 3, 11, "/Applications/Claude.app"), a("ChatGPT", 1.4, 2, 0, "/Applications/ChatGPT.app"), a("Microsoft Edge", 1.3, 1, 2, "/Applications/Microsoft Edge.app"),
                      a("Spotlight", 1.2, 9, 0, nil, can: false), a("Terminal", 1.1, 1, 4, sys + "Utilities/Terminal.app", can: false), a("Mail", 0.68, 0, 0, sys + "Mail.app"), a("WindowServer", 0.47, 3, 27, nil, can: false), a("Notes", 0.37, 0, 0, sys + "Notes.app"), a("Finder", 0.22, 0, 0, "/System/Library/CoreServices/Finder.app", can: false)]
            w.access = [Access(app: "ChatGPT", uses: .microphone, ai: true, since: 0)]
        case .strain: w.level = .warning; w.reading = Reading(freePercent: 11, pressure: 2, cpu: 64, gpu: 38, heat: 1); w.apps = small(9.6, 14); w.access = [Access(app: "Claude", uses: .screen, ai: true, since: 0), Access(app: "Music", uses: .microphone, ai: false, since: 0)]
        case .paused, .agent: w.level = .warning; w.reading = Reading(freePercent: 16, pressure: 2, cpu: 47, gpu: 36, heat: 1); w.apps = small(9.6, 0)
            var p = PausedApp(name: "Music", bundlePath: sys + "Music.app", startedBy: nil, mainPid: 0, members: [:], memory: UInt64(9.6 * 1024) << 20); if s == .agent { p.askedBy = "Claude" }; w.paused = [p]
        case .asks: w.reading = Reading(freePercent: 22, cpu: 64, gpu: 38, heat: 1); w.apps = small(7.9, 14); w.access = [Access(app: "Claude", uses: .screen, ai: true, since: 0)]; w.alerts = [alert("agent")]
        case .alarm: w.level = .critical; w.reading = Reading(freePercent: 3, pressure: 4, cpu: 71, gpu: 38, heat: 2); w.apps = small(12.6, 60); w.access = [Access(app: "Music", uses: .microphone, ai: false, since: 0)]
        }
        w.privacyWorks = true; w.today.began(Access(app: "Claude", uses: .screen, ai: true, since: 0), Date().addingTimeInterval(-120)); w.popoverOpen = true
        return w
    }
    static func rising(_ gb: Double) -> [Int] { (0..<40).map { i in let x = Double(i) / 39; return Int(gb * 1024 * (0.12 + 0.86 * pow(x, 2.1) + 0.05 * sin(Double(i) * 1.9))) } }
    /// An alert about an app everyone has, so the picture is the same on any Mac.
    static func alert(_ n: String) -> AlertItem {
        let path = "/System/Applications/Music.app"; var p = PausedApp(name: "Music", bundlePath: path, startedBy: nil, mainPid: 0, members: [:], memory: UInt64(12.6 * 1024) << 20), u = Usage(name: "Music", bundlePath: path, memory: 14 << 30, cpu: 1100); u.memory = p.memory
        switch n {
        case "critical": return AlertItem(kind: .paused(p), message: Words.paused(p), iconPath: path)
        case "agent-paused": p.askedBy = "Claude"; return AlertItem(kind: .agentPaused(p), message: Words.agentPaused("Claude", "Music", reason: "Your build needs the memory for about ten minutes."), iconPath: path)
        case "quit": return AlertItem(kind: .quit(p), message: Words.quit("Music"), iconPath: path)
        case "stuck": return AlertItem(kind: .critical, message: Words.criticalNotPaused(u, automatic: true), iconPath: path)
        case "recovered": return AlertItem(kind: .safe, message: Words.recovered([p]), iconPath: path)
        case "agent": let r = AgentAsk(who: "Claude", verb: "pause", app: "Music", reason: "Your build needs the memory for about ten minutes."); return AlertItem(kind: .ask(r), message: Words.asks(r.who, r.verb, r.app, reason: r.reason), iconPath: path)
        case "cpu": return AlertItem(kind: .warning, message: Words.cpu(u), iconPath: path)
        case "warning": return AlertItem(kind: .filling("Music"), message: Words.runningOut(u, seconds: 42), iconPath: path)
        default: return Studio.sample(n)
        }
    }
    /// For this run only. Nobody's settings are changed.
    static func with(_ s: [String: Any], _ go: @MainActor () -> Void) {
        let d = Prefs.d, was = d.volatileDomain(forName: UserDefaults.argumentDomain); d.setVolatileDomain(was.merging(s) { $1 }, forName: UserDefaults.argumentDomain); go(); d.setVolatileDomain(was, forName: UserDefaults.argumentDomain)
    }
    static func menu(_ s: Scene, grouped: Bool = false, _ change: (Watch, MenuState) -> Void = { _, _ in }) -> some View {
        let w = watch(s); var v: AnyView = AnyView(EmptyView())
        with(["grouped": grouped, "openGroups": "ai"]) { let m = MenuState(w); change(w, m); v = AnyView(MenuPanel(watch: w, state: m).clipShape(RoundedRectangle(cornerRadius: 14)).shadow(color: .black.opacity(0.2), radius: 16, y: 8)) }
        return v
    }
    /// The top of a right-click.
    @ViewBuilder static func note(_ s: Scene, _ at: MenuState.Spot) -> some View { if let n = MenuState(watch(s)).facts(at) { FactsCard(facts: n).fixedSize().finished().clipShape(RoundedRectangle(cornerRadius: 10)) } }
    /// The panel at the side, with these waiting, the last one newest.
    static func notices(_ names: [String], _ change: (Watch) -> Void = { _ in }) -> some View {
        let w = Watch(demo: true); for (i, n) in names.reversed().enumerated() { var a = alert(n); a.at = Date().addingTimeInterval(-[0, 70, 250, 550, 1200, 3700][i]); w.put(a) }; change(w)
        return AlertStack(watch: w, opaque: true)
    }
    /// Reports in every state, from people who don't exist.
    static func feedback(reading: Bool = false, _ change: (FeedbackDesk) -> Void) -> some View {
        let d = FeedbackDesk(Watch(demo: true)), agent = Studio.report("Pausing Music drops AirPlay, and it doesn\u{2019}t come back.", agent: "Claude", code: 9)
        var b = FeedbackBook(), slow = GitHubIssue(number: 41, title: "Menu opens slowly on my second display"), air = GitHubIssue(number: 40, title: "Pausing Music drops AirPlay"), fan = GitHubIssue(number: 12, title: "Show fan speed"); slow.labels = ["in progress"]; air.labels = ["seen"]; fan.open = false; fan.milestone = "0.5.0"
        for (i, (x, r)) in [(fan, GitHubReplies()), (air, GitHubReplies()), (slow, GitHubReplies(count: 1, latest: "Found it. The menu was measuring the wrong screen.", latestID: 1))].enumerated() { let n = Studio.report(x.title, .waiting, agent: x.number == 40 ? "Claude" : nil, code: UInt64(i + 20)); b.add(n); _ = b.learned(n.id, x, r) }
        if reading { b.add(agent) }
        d.pretend(b, issues: [GitHubIssue(number: 5, title: "Menu opens slowly on a second display")], reading: reading ? agent.id : nil); if reading { d.text = agent.note.text }; change(d)
        return FeedbackPanel(desk: d).finished().clipShape(RoundedRectangle(cornerRadius: 14))
    }
    static func pictures(to dir: URL) {
        for f in Finish.choices {
            NSApp.appearance = NSAppearance(named: f.isDark ? .darkAqua : .aqua); let back = Color(hex: 0xC6C8C9)
            with(["finish": f.rawValue, "movement": true, "protected": [String]()]) {
                @MainActor func save<V: View>(_ v: V, _ n: String) { Studio.write(v.padding(40).background(back), dir.appendingPathComponent("\(n)-\(f.rawValue).png")) }
                save(menu(.calm) { w, m in
                    m.wide = true; m.day = true; w.feed.pretend(HealthRow.sample(), live: MCPConnection.sample); w.resources.rows = StudioAgents.exampleAllowances()
                    w.agents.turns = Array(StudioAgents.sample().turns.prefix(2))
                    w.agents.roomMB = 12 << 10
                    w.agents.keptFreeMB = 6 << 10
                    w.access += [Access(app: "Claude", uses: .screen, ai: true, since: 0), Access(app: "Dictation", uses: .keyboard, ai: false, since: 0)]
                }, "access")
                save(HStack(alignment: .top, spacing: 32) { menu(.calm) { _, m in m.canExpand = true }; menu(.calm) { w, m in m.canExpand = true; w.feed.pretend(HealthRow.sample()) }; menu(.calm) { w, m in m.canExpand = true; m.extra = true; w.feed.pretend(Array(HealthRow.sample().suffix(1))) } }, "small")
                save(menu(.calm) { w, m in m.wide = true; w.agents = StudioAgents.sample(); w.feed.pretend(HealthRow.sample(), live: MCPConnection.sample); w.resources.rows = StudioAgents.exampleAllowances() }, "wide")
                save(HStack(alignment: .top, spacing: 32) {
                    menu(.calm, grouped: true); menu(.calm) { w, m in w.feed.pretend(Array(HealthRow.sample().dropFirst())); w.resources.rows = StudioAgents.exampleAllowances(); w.agents = StudioAgents.sample() }; menu(.strain) { w, _ in w.open = "Music"; w.trend = rising(10) }; menu(.paused)
                }, "menu")
                // Nobody is listening, but one app may follow the keyboard and had the microphone earlier. Its name must not look like news about the keyboard.
                let before: (Watch) -> Void = { w in w.access = [Access(app: "Wispr Flow", uses: .keyboard, ai: true, since: 0)]; w.today.began(Access(app: "Zoom", uses: .microphone, ai: false, since: 0), Date().addingTimeInterval(-7200)); w.today.ended(Access(app: "Zoom", uses: .microphone, ai: false, since: 0), Date().addingTimeInterval(-7000)); w.today.began(Access(app: "Wispr Flow", uses: .microphone, ai: true, since: 0), Date().addingTimeInterval(-600)); w.today.ended(Access(app: "Wispr Flow", uses: .microphone, ai: true, since: 0), Date().addingTimeInterval(-590)) }
                save(HStack(alignment: .top, spacing: 32) { menu(.calm); menu(.calm) { _, m in m.day = true }; menu(.calm) { w, _ in before(w) }; menu(.calm) { w, m in before(w); m.day = true }; menu(.calm) { w, m in before(w); m.sense = .keyboard; m.day = true } }, "listening")
                save(HStack(alignment: .top, spacing: 32) { menu(.agent) { w, _ in w.open = "Music"; w.trend = rising(9.6) }; menu(.asks); menu(.alarm); menu(.strain) { _, m in m.sense = .screen; m.day = true } }, "states")
                save(HStack(alignment: .top, spacing: 32) {
                    menu(.calm, grouped: true) { _, m in m.opened = ["ai", "work", "developer", "creative"] }; menu(.calm) { _, m in m.hover = .app("Preview") }; note(.calm, .app("Preview")); menu(.calm) { _, m in m.hover = .app("Mail"); m.cursor = .app("Mail") }; menu(.calm) { _, m in m.key = true }; menu(.calm, grouped: true) { _, m in m.hover = .group(.developer); m.cursor = .group(.ai) }; menu(.calm) { _, m in m.hover = .reading(.gpu); m.cursor = .sense(.camera) }
                }, "actions")
                let w = Watch(demo: true), held = watch(.paused)
                save(HStack(alignment: .top, spacing: 32) {
                    VStack(spacing: 28) { AlertCard(watch: w, item: alert("critical"), opaque: true); AlertCard(watch: w, item: alert("privacy"), opaque: true); AlertCard(watch: w, item: alert("warning"), opaque: true); AlertCard(watch: w, item: alert("critical"), opaque: true, confirming: true) }
                    VStack(spacing: 28) { AlertCard(watch: held, item: alert("recovered"), opaque: true); AlertCard(watch: w, item: alert("agent-paused"), opaque: true); AlertCard(watch: w, item: alert("agent"), opaque: true); AlertCard(watch: w, item: alert("quit"), opaque: true) }
                    VStack(spacing: 28) { AlertCard(watch: w, item: alert("stuck"), opaque: true); AlertCard(watch: w, item: alert("crash"), opaque: true); AlertCard(watch: w, item: alert("capture"), opaque: true); AlertCard(watch: w, item: alert("cpu"), opaque: true) }
                }, "alerts")
                save(HStack(alignment: .top, spacing: 23) {
                    notices(["agent-paused", "privacy", "reply"]); notices(["cpu", "critical", "privacy", "agent", "crash", "reply"]); notices(["report"])
                    notices([]) { w in w.earlier = true; for (n, t) in ["Claude paused Music", "Claude wants to pause Music", "Music is filling up memory fast", "Your Mac crashed and restarted", "Claude is looking at your screen"].enumerated() { w.events.append(Event(date: Date().addingTimeInterval(-Double(n * n) * 200), text: t)) } }
                }, "notices")
                save(HStack(alignment: .top, spacing: 32) { feedback { $0.text = "The menu opens slowly when I use my second display" }; feedback { $0.text = "The menu opens slowly when I use my second display"; $0.preview = true }; feedback { $0.tab = .yours }; feedback(reading: true) { _ in } }, "feedback")
            }
        }
        // Nothing moves here, and nothing is missing. It is what Reduce Motion shows.
        with(["finish": "black", "movement": false]) { NSApp.appearance = NSAppearance(named: .darkAqua); Studio.write(HStack(alignment: .top, spacing: 32) { menu(.calm); menu(.strain) { w, _ in w.open = "Music"; w.trend = rising(10) }; menu(.paused); menu(.alarm) }.padding(40).background(Color(hex: 0xC6C8C9)), dir.appendingPathComponent("still.png")) }
    }
}
