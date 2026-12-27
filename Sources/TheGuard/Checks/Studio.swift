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
        case "recovered": return AlertItem(kind: .safe, message: Words.recovered([p]), iconPath: path)
        case "cpu": return AlertItem(kind: .warning, message: Words.cpu(u), iconPath: path)
        case "crash": let r = PanicReport(file: "/", date: Date(), process: "Safari", summary: ""); return AlertItem(kind: .crash(r), message: Words.crashed(r, before: Sample(Reading(freePercent: 70))))
        case "agent": let r = AgentAsk(who: "Claude", verb: "pause", app: app, reason: "Your build needs the memory for about ten minutes."); return AlertItem(kind: .ask(r), message: Words.asks(r.who, r.verb, r.app, reason: r.reason), iconPath: path)
        case "privacy": let x = Access(app: "Claude", uses: .screen, ai: true, since: 0); return AlertItem(kind: .privacy(x), message: Words.access(x, first: true), iconPath: "/Applications/Claude.app")
        case "back": return AlertItem(kind: .good, message: Words.back([app]), iconPath: path)
        case "report": let r = report("Pausing Music drops AirPlay, and it doesn\u{2019}t come back.", agent: "Claude"); return AlertItem(kind: .report(r.id), message: Words.wantsToReport(r), iconPath: "/Applications/Claude.app")
        case "reply": return AlertItem(kind: .reply("tg-22222222"), message: Message("Fixed, thanks to you", "You wrote \u{201C}The menu opens slowly on a second display\u{201D}. It\u{2019}s in version 0.6."))
        case "update": return AlertItem(kind: .update, message: Words.newer("0.5", mine: "0.4"))
        case "agent-paused", "quit": return StudioMenu.alert(name)
        case "capture": return AlertItem(kind: .capture, message: Words.captureStuck)
        default: return AlertItem(kind: .filling(app), message: Words.runningOut(u, seconds: 42), iconPath: path)
        }
    }
    static let names = ["warning", "critical", "stuck", "recovered", "cpu", "crash", "capture", "agent", "privacy", "agent-paused", "quit", "back", "report", "reply", "update"]
    static func report(_ t: String, _ s: FeedbackStatus = .asked, agent: String? = nil, code: UInt64 = 7) -> FeedbackReport { FeedbackReport(FeedbackNote(kind: .problem, text: t, agent: agent, code: Feedback.code(code)), status: s) }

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
        w.access = ["ChatGPT", "TandemClick", "Wispr Flow"].map { Access(app: $0, uses: .keyboard, ai: true, since: 0) }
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
    /// `only` is one of menu, coming, agents and console, so they can be made side by side.
    static func snapshots(to dir: URL, only: String? = nil) {
        func want(_ n: String) -> Bool { only == nil || only == n }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if want("menu") { StudioMenu.pictures(to: dir) }; if want("coming") { coming(dir) }; if want("agents") { StudioAgents.pictures(to: dir) }
        if want("console") { NSApp.appearance = NSAppearance(named: .aqua); ConsoleStudio.snapshots(to: dir) }
        if only == nil { for i in PluckedString.notes.indices { try? PluckedString.wav(PluckedString.samples(hz: PluckedString.notes[i])).write(to: dir.appendingPathComponent("string-\(i).wav")) } }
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
