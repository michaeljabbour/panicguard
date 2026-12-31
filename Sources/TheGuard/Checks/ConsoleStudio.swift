import AppKit
import SwiftUI
import TheGuardCore

/// An invented 64 GB Mac, for pictures of the console and for driving it. Nothing here touches a real app.
@MainActor enum ConsoleStudio {
    static let apps: [(String, String?, Double, Int, Int, String?)] = [("Xcode", nil, 4.2, 22, 0, nil), ("Preview", "/System/Applications/Preview.app", 2.9, 4, 1, nil), ("Music", "/System/Applications/Music.app", 2.2, 3, 0, nil), ("Claude", nil, 1.8, 3, 11, nil), ("ChatGPT", nil, 1.4, 6, 2, nil), ("Microsoft Edge", nil, 1.3, 2, 1, nil),
        ("Spotlight", nil, 1.2, 9, 0, "It's part of macOS, or belongs to your administrator."), ("Terminal", "/System/Applications/Utilities/Terminal.app", 1.1, 0, 0, "Pausing it could lock you out or break your Mac."), ("Mail", "/System/Applications/Mail.app", 0.68, 1, 0, nil), ("WindowServer", nil, 0.47, 5, 12, "It's part of macOS, or belongs to your administrator.")]
    /// `strain` is how full it is: 1 is an ordinary day.
    static func watch(paused: Bool = false, strain: Double = 1) -> Watch {
        let w = Watch(demo: true), now = Date(), total: UInt64 = 64 << 30
        w.reading = Reading(freePercent: 71, cpu: 50, gpu: 50, usedBytes: UInt64(17.9 * strain * 1_073_741_824), totalBytes: total)
        w.resources.rows = StudioAgents.exampleAllowances()
        w.apps = apps.map { n, path, gb, c, g, why in let m = Int(gb * strain * 1024), pc = m * 100 / 65_536; return AppLoad(name: n, rag: Loads.rag(memory: pc, cpu: c, gpu: g), memoryMB: m, memory: pc, cpu: c, gpu: g, paused: paused && n == "Music", whyNot: why, path: path) }
        if paused { w.paused = [PausedApp(name: "Music", bundlePath: "/System/Applications/Music.app", startedBy: nil, mainPid: 0, members: [:], memory: 2 << 30)] }
        w.feed.pretend(HealthRow.sample(), live: MCPConnection.sample); w.agents = StudioAgents.sample()
        w.privacyWorks = true; w.access = [Access(app: "ChatGPT", uses: .microphone, ai: true, since: 0)]
        // Oldest first, as it happened: a call yesterday, one this morning, and an agent that looks at the screen now and then.
        let hour = 3600.0, before = [("Zoom", Sense.microphone, 70 * hour, 1900.0), ("Zoom", .camera, 70 * hour, 1900), ("Claude", .screen, 52 * hour, 600), ("Zoom", .microphone, 21 * hour, 3100), ("Zoom", .camera, 20.9 * hour, 2700), ("Claude", .screen, 17 * hour, 40), ("Claude", .screen, 16.4 * hour, 900), ("Zoom", .microphone, 5 * hour, 1500), ("Zoom", .camera, 5 * hour, 1500), ("Claude", .screen, 3 * hour, 20), ("Claude", .screen, 2.3 * hour, 400), ("Zoom", .camera, 2400, 420)]
        for (n, u, ago, long) in before + [("ChatGPT", Sense.microphone, 480.0, 120.0), ("ChatGPT", .microphone, 300, 20), ("ChatGPT", .microphone, 30, 25), ("Claude", .screen, 60, 5)] { let a = Access(app: n, uses: u, ai: n != "Zoom", since: Int(now.timeIntervalSince1970 - ago)); w.today.began(a, now.addingTimeInterval(-ago)); w.today.ended(a, now.addingTimeInterval(-ago + long)) }
        return w
    }
    /// A week in which two apps crashed, or the Mac did, and a record with a night's sleep in it.
    static func model(_ period: ConsoleModel.Period = .hour, mac: Bool = false, strain: Double = 1) -> ConsoleModel {
        let m = ConsoleModel(folder: nil), now = Date(); m.period = period
        func d(_ k: Diagnostic.Kind, _ n: String, _ hours: Double, _ a: String? = nil) -> Diagnostic { Diagnostic(file: "/example/\(n)-\(hours)", date: now.addingTimeInterval(-hours * 3600), kind: k, name: n, program: n, amount: a, span: 3400) }
        m.reports = [d(.appCrash, "Preview", 17.4), d(.appCrash, "Preview", 17.6), d(.appCrash, "Notes", 17.5), d(.heavyDisk, "Spotlight search", 2, "2.1 GB"), d(.heavyProcessor, "Photos", 5, "90 seconds"), d(.hiccup, "Mail", 30)]
        if mac { m.reports += [d(.macCrash, "macOS", 17.8), d(.macCrash, "macOS", 90)] + (0..<26).map { d(.appCrash, "Preview", 41 + Double($0) / 60) }; m.same = PanicReport.compare(["a", "a"]) }
        m.reports.sort { $0.date > $1.date }
        let long = period.seconds, from = now.addingTimeInterval(-long), n = 720; var v: [Sample] = []
        for i in 0...n {
            let x = Double(i) / Double(n), t = from.addingTimeInterval(x * long), xi = Double(i); if period != .hour, (300..<360).contains(i) { continue }        // asleep
            func up(_ a: Double, _ w: Double) -> Double { min(1, max(0, (x - a) / w)) }
            func held(_ k: Int, _ usual: Double) -> Double {
                switch k { case 0: return usual * up(0.575, 0.05); case 1: return 0.3 + 2.6 * up(0.78, 0.04); case 2: return 0.6 + 1.6 * up(0.8, 0.03); case 5: return 1.3 + 1.9 * (1 - up(0.24, 0.06)); default: return usual }
            }
            func hump(_ at: Double, _ w: Double) -> Double { let d = (x - at) / w; return exp(-d * d) }
            var gb: [Double] = []; for (k, a) in apps.enumerated() { gb.append(held(k, a.2) * strain) }
            let work: Double = 38.0 + 12.0 * abs(sin(xi * 1.7)) + 40.0 * hump(0.21, 0.04), late: Double = (x > 0.58 ? 12.0 : 0.0) + 34.0 * hump(0.98, 0.006)
            let calm: Double = 6.0 + 6.0 * abs(sin(xi * 2.3)) + 60.0 * hump(0.33, 0.006), drawing: Double = 52.0 + 9.0 * abs(sin(xi * 1.3)), sum: Double = gb.reduce(0.65, +) * 1_073_741_824.0
            let r = Reading(time: t, freePercent: 71, cpu: min(100.0, work + late), gpu: x < 0.58 ? calm : drawing, usedBytes: UInt64(sum), totalBytes: 64 << 30)
            v.append(Sample(r, apps: zip(apps, gb).filter { $1 > 0.03 }.map { Usage(name: $0.0, bundlePath: nil, memory: UInt64($1 * 1_073_741_824)) }))
        }
        m.sessions = stride(from: 0.0, through: long, by: 60).map { s in
            let x = s / long, t = Int(from.timeIntervalSince1970 + s)
            let end = Int(now.timeIntervalSince1970) - 7200, left = t < end ? (end - t - 1) % 18_000 + 1 : end + 18_000 - t
            return SessionMoment(t: t, x: [SessionNote(i: "317ef19c02aa4d10", s: "Claude", e: "tool", q: 8, k: 400_000 + Int(x * 1_700_000), u: 60_000 + Int(x * 90_000), w: 200_000, c: 30 + Int(x * 45), mb: 700 + Int(x * 5000), f: "theguard"),
                SessionNote(i: "523c1c77b0e94f31", s: "Codex", e: x > 0.6 && x < 0.85 ? "approval" : "tool", q: 540, u: 48_000, mb: 1300, o: 1, f: "site"), SessionNote(i: "9be0215d6c3f8a44", s: "Codex", e: "working", q: 4, k: 90_000, mb: 1300, o: 1, f: "notes")],
                l: [LimitNote(s: "Claude", m: 300, u: t < end ? min(t > end - 18_000 ? 100 : 60, 20 + (18_000 - left) / 150) : 64, r: t + left), LimitNote(s: "Claude", m: 10_080, u: 20 + Int(x * 18), r: Int(now.timeIntervalSince1970) + 259_200)])
        }
        m.range = from...now; m.points = Moment.thin(v, from: from, to: now, n: 480); m.named = v; m.marks = m.crashes(m.reports); m.loaded = true
        m.stories = SessionStory.all(m.sessions); m.limits = LimitStory.all(m.sessions); m.slowdowns = Slowdown.find(v, m.sessions); return m
    }
    /// Every tab, the past, and every section, in all four finishes, and the harder cases in two. No settings are saved.
    static func snapshots(to dir: URL) {
        let was = Prefs.d.volatileDomain(forName: UserDefaults.argumentDomain); defer { Prefs.d.setVolatileDomain(was, forName: UserDefaults.argumentDomain) }
        func shot(_ m: ConsoleModel, _ w: Watch, _ f: Finish, _ name: String, _ size: CGSize = ConsoleView.usual) {
            Prefs.d.setVolatileDomain(was.merging(["finish": f.rawValue, "protected": ["Final Cut Pro", "Logic Pro"], "agentsPause": "tell", "toolsOffered": !name.hasPrefix("offer")]) { $1 }, forName: UserDefaults.argumentDomain); NSApp.appearance = NSAppearance(named: f.isDark ? .darkAqua : .aqua)
            Studio.write(ConsoleView(model: m, watch: w).frame(width: size.width, height: size.height), dir.appendingPathComponent("console-\(name)-\(f.rawValue).png"), scale: 1)
        }
        for f in Finish.choices {
            shot(model(), watch(), f, "now"); let p = model(); p.go(p.date(0.5)); p.follow = "Claude"; shot(p, watch(), f, "past")
            for (t, n) in [(ConsoleModel.Tab.computer, "computer"), (.agents, "agents"), (.bids, "bids"), (.history, "history")] { let m = model(.day); m.tab = t; shot(m, watch(), f, n) }
            for s in SettingsSection.allCases { let m = model(); m.tab = .settings; m.section = s; shot(m, watch(), f, "settings-" + s.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")) }
        }
        for f in [Finish.black, .stone] {
            shot(model(.day), watch(paused: true), f, "day-paused"); shot(model(.three, strain: 2.6), watch(strain: 2.6), f, "full"); shot(model(strain: 3.4), watch(strain: 3.4), f, "smallest", ConsoleView.least)
            let m = model(.day, mac: true); m.historyPage = .crashes; m.tab = .history; shot(m, watch(), f, "reports-mac"); let g = model(.day); g.go(g.date(0.45)); shot(g, watch(), f, "asleep"); let w = model(.week); w.go(w.date(0.2)); shot(w, watch(), f, "week", ConsoleView.least)
            Studio.write(SessionList(notes: SessionMoment.at(w.date(0.2), w.sessions), at: w.date(0.2)).finished(), dir.appendingPathComponent("console-sessions-\(f.rawValue).png"), scale: 1)
            shot(model(), watch(), f, "offer"); let c = model(); c.tab = .computer; shot(c, watch(), f, "offer-computer", ConsoleView.least)
            let hurt = watch(); hurt.resources.failures = [LaunchIssue(app: "Blender", detail: "The process stopped within ten seconds of launch. Startup failed (SIGTRAP). 4 similar launches failed within an hour.", repeated: true), LaunchIssue(app: "Notes", detail: "The process stopped within ten seconds of launch. Startup failed (SIGABRT).", repeated: false)]
            let ill = model(); ill.tab = .computer; shot(ill, hurt, f, "crash-computer"); shot(model(), hurt, f, "crash-now", ConsoleView.least)
            for part in ["disk", "ports"] { Studio.write(ComputerView(watch: watch(), showing: part).frame(width: 900, height: 640).finished(), dir.appendingPathComponent("console-computer-\(part)-\(f.rawValue).png"), scale: 1) }
            let tools = model(); tools.tab = .settings; tools.section = .tools
            shot(tools, watch(), f, "offer-tools", ConsoleView.least)
            let k = model(); k.tab = .settings; k.section = .agents; shot(k, watch(), f, "settings-smallest", ConsoleView.least)
        }
        for (f, size) in [(Finish.black, ConsoleView.least), (.stone, ConsoleView.usual)] { let w = watch(); w.feedback.begin(); w.feedback.text = "The menu opens slowly when I use my second display"; shot(model(), w, f, "feedback", size) }
        let c = watch(strain: 3.4); c.level = .critical; shot(model(strain: 3.4), c, .black, "critical")
    }
}
