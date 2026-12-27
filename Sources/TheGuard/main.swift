import AppKit
import Carbon.HIToolbox
import Combine
import TheGuardCore
import ServiceManagement
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static var watch = Watch()
    static var demo: [String] = []
    static var rehearse: URL?
    private var panel: AlertPanel?
    private var signals: [DispatchSourceSignal] = []
    private var hotKey: EventHotKeyRef?
    private var item: NSStatusItem?
    private let menu = NSPopover()
    private var icon: AnyCancellable?, saying: AnyCancellable?, outside: Any?

    // MARK: the menu

    private func makeItem() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item = i
        i.button?.target = self; i.button?.action = #selector(clicked); i.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        menu.behavior = .transient; menu.delegate = self; menu.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let w = Self.watch
        saying = Publishers.CombineLatest3(w.$level, w.$paused, w.$access).map { Words.mark($0, paused: $1, $2) }.removeDuplicates().sink { [weak self] t in DispatchQueue.main.async { self?.item?.button?.toolTip = t } }
        let p = MarkPainter(i.button)
        icon = Publishers.CombineLatest3(w.$level, w.$paused, w.$access).map { l, h, a in Mark.of(l, paused: !h.isEmpty, watched: a.contains { [.camera, .microphone, .screen].contains($0.uses) }) }.removeDuplicates().sink { p.show($0) }
    }
    /// A click opens the menu. A right-click has the few things worth reaching without it.
    @objc private func clicked() {
        guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.modifierFlags.contains(.control) else { return toggleMenu() }
        menu.performClose(nil); guard let b = item?.button else { return }
        b.highlight(true); markMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 6), in: b); b.highlight(false)
    }
    func markOffers() -> [PartAction] { Offers.mark(Self.watch, open: { [weak self] in self?.toggleMenu() }, settings: { [weak self] in self?.openSettings() }) }
    func markMenu() -> NSMenu { ActionMenu.make(markOffers(), dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) }
    /// Control-Option-Command-G. An alert comes first, because it is waiting. Otherwise it opens the menu.
    func hotKeyed() { if panel?.showing == true { panel?.focus() } else { toggleMenu() } }
    @objc func toggleMenu() {
        guard let b = item?.button else { return }
        if menu.isShown { menu.performClose(nil); return }
        if welcomeWaits, Self.watch.level == .calm, Self.watch.paused.isEmpty { return welcome() }
        let state = MenuState(Self.watch)          // made here, so there is only ever one for each menu
        let h = NSHostingController(rootView: Farewell(leaving: leaving, critical: Self.watch.level == .critical, menu: MenuPanel(watch: Self.watch, openSettings: { [weak self] in self?.menu.performClose(nil); self?.openSettings() }, close: { [weak self] in self?.menu.performClose(nil) }, state: state))); h.sizingOptions = .preferredContentSize
        menu.contentViewController = h; Self.watch.popoverOpen = true
        menu.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); h.view.window?.makeKey(); b.highlight(true)
        // A background app isn't told about clicks elsewhere, so it listens for them, and only while the menu is open.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.menu.performClose(nil) } }
    }
    /// Closed means gone. Nothing is kept that could go on drawing or updating.
    func popoverDidClose(_ n: Notification) {
        if let o = outside { NSEvent.removeMonitor(o); outside = nil }
        menu.contentViewController = nil; item?.button?.highlight(false); Self.watch.popoverOpen = false; forgetIcons(); closing = false; menu.behavior = .transient
        if asking { asking = false; Task { @MainActor in self.askToLeave() } }
    }
    func popoverWillClose(_ n: Notification) { closing = true }
    var menuIsOpen: Bool { menu.isShown }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        _ = Sound.shared; LineSound.prepare()
        makeItem()
        panel = AlertPanel(Self.watch, invisible: Self.rehearse != nil)
        // Control-Option-Command-G moves the keyboard to an alert, or opens the menu. It never happens unasked.
        if Self.rehearse == nil {
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, me in MainActor.assumeIsolated { Unmanaged<AppDelegate>.fromOpaque(me!).takeUnretainedValue().hotKeyed() }; return noErr }, 1, &t, Unmanaged.passUnretained(self).toOpaque(), nil)
            RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x54475244, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        }
        Self.watch.openConsole = { [weak self] in self?.menu.performClose(nil); self?.openConsole() }
        Self.watch.openReports = { [weak self] in self?.menu.performClose(nil); self?.openConsole(.reports) }
        for s in [SIGTERM, SIGINT, SIGHUP] {            // however it is stopped, nothing stays frozen
            signal(s, SIG_IGN)
            let d = DispatchSource.makeSignalSource(signal: s, queue: .global(qos: .userInitiated)), f = Self.watch.folder.appendingPathComponent("paused.json"), real = !Self.watch.demo
            d.setEventHandler { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self { self.leaving.now() } else { NSApp.terminate(nil) } } }
                // If the app itself is stuck, this lets go of everything without it.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 5) { if real { _ = Pauser(file: f) }; _exit(1) }
            }; d.resume(); signals.append(d)
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("theguard.console"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if !Self.watch.demo { self?.openConsole() } } }
        let known = ((try? FileManager.default.contentsOfDirectory(atPath: Self.watch.folder.path)) ?? []).contains { $0 != "guard.lock" }      // before start, which makes the files
        Self.watch.start()
        if !Self.watch.demo { arrive(upgrading: known) }
        if CommandLine.arguments.contains("--check-menu") { Task { await MenuCheck.run(self) } }
        if let i = CommandLine.arguments.firstIndex(of: "--check-coming") { let how = CommandLine.arguments.dropFirst(i + 1).first ?? "welcome"; Task { await ComingCheck.run(self, how) } }
        if CommandLine.arguments.contains("--check-console") { Task { await ConsoleCheck.run(self) } }
        if let i = CommandLine.arguments.firstIndex(of: "--measure-menu") { let e = i + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[i + 1]) ?? 1 : 1; Task { await MenuCost.measure(15, every: e) } }
        if let d = Self.rehearse { let r = Rehearsal(Self.watch, d); Task { await r.run() } }
        if CommandLine.arguments.contains("--console") { openConsole() }
        for (i, name) in Self.demo.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(i) * 6) {
                let a = Studio.sample(name); Self.watch.show(a.kind, a.message, icon: a.iconPath)
            }
        }
    }
    // MARK: coming and going

    private let leaving = Leaving()
    private var closing = false, asking = false
    private var newer: Newer?, telling: AnyCancellable?
    private var welcoming: NSWindow?, welcomeWaits = false, upgrading = false

    private func arrive(upgrading u: Bool) {
        let e = NSAppleEventManager.shared().currentAppleEvent, atLogin = e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) || CommandLine.arguments.contains("--as-login")
        upgrading = u
        switch FirstRun.when(welcomed: Prefs.welcomed, seen: Prefs.d.bool(forKey: "welcomeSeen"), atLogin: atLogin) { case .now: welcome(); case .whenAsked: welcomeWaits = true; case .never: break }
        let n = Newer(Self.watch, Prefs.d); newer = n
        telling = Self.watch.$newer.receive(on: DispatchQueue.main).sink { v in if v != nil { n.look() } }
    }
    func welcome() {
        welcomeWaits = false
        if welcoming == nil {
            let m = Welcome(Prefs.d, upgrading: upgrading, login: SMAppService.mainApp.status == .enabled, setLogin: Welcome.macLogin), w = Welcome.window(m); welcoming = w
            m.close = { [weak w] in w?.close() }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { Prefs.d.set(true, forKey: "welcomeSeen"); self?.welcoming = nil } }
        }
        NSApp.activate(ignoringOtherApps: true); welcoming?.makeKeyAndOrderFront(nil)
    }
    /// Opening it again from Finder brings first run back for anyone who closed it early.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { if !Self.watch.demo, !Prefs.welcomed { welcome() }; return false }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { leaving.reply(held: Self.watch.paused.count, menuOpen: menu.isShown) { [weak self] in self?.askToLeave() } }
    private func askToLeave() {
        guard let b = item?.button else { return leaving.yes() }
        if closing { asking = true; return }          // a menu on its way out would take the question with it
        let h = NSHostingController(rootView: LeaveView(held: Self.watch.paused.map(\.name), stay: { [weak self] in self?.menu.performClose(nil) }, quit: { [weak self] in self?.leaving.yes() }).finished()); h.sizingOptions = .preferredContentSize
        menu.contentViewController = h; Self.watch.popoverOpen = false
        menu.behavior = .applicationDefined          // another app coming forward mustn't take the question away
        if !menu.isShown { NSApp.activate(ignoringOtherApps: true); menu.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
        h.view.window?.makeKey(); b.highlight(true)
    }
    func applicationWillTerminate(_ n: Notification) { Self.watch.stop() }

    private(set) var console: ConsoleWindow?
    private(set) var model: ConsoleModel?
    func makeConsole() {
        if console == nil {
            let m = Self.watch.demo ? ConsoleStudio.model() : ConsoleModel(folder: Self.watch.folder); model = m
            let w = ConsoleWindow(contentRect: NSRect(origin: .zero, size: ConsoleView.usual), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "TheGuard Console"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.contentView = NSHostingView(rootView: ConsoleView(model: m, watch: Self.watch)); w.contentMinSize = ConsoleView.least; w.setContentSize(ConsoleView.usual)
            w.isReleasedWhenClosed = false; w.center(); console = w
            // Closed means gone, so the console costs nothing when nobody is reading it.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model?.stop(); self?.console?.contentView = nil; self?.console = nil; self?.model = nil } }
        }
    }
    func openConsole(_ tab: ConsoleModel.Tab? = nil) {
        makeConsole(); if let tab { model?.tab = tab }
        model?.load(); NSApp.activate(ignoringOtherApps: true); console?.makeKeyAndOrderFront(nil)
    }
    func openSettings() { openConsole(.settings) }
}

/// The command line and agents read the Mac directly, so looking works even when the app isn't running.
struct DirectBackend: AgentBackend {
    static let folder = Place.folder
    let sensors = Sensors()
    func snapshot(_ limit: Int) -> Snapshot {
        _ = sensors.read(); Thread.sleep(forTimeInterval: 1); let r = sensors.read()
        let held = (try? Data(contentsOf: Self.folder.appendingPathComponent("paused.json"))).flatMap { try? JSONDecoder().decode([PausedApp].self, from: $0) } ?? []
        let all = Loads.list(Processes.snapshot(cpu: true), gpu: sensors.gpuShare, protected: Set(Prefs.protected), paused: held)
        var s = Snapshot(r, level: Policy(Prefs.limits).level(r), apps: all.filter(\.paused) + all.filter { !$0.paused }.prefix(limit))
        // Only the running app hears about this, so without it the answer is "unknown", never "nobody".
        if change("ping", "", "").status == "privacy", let d = try? Data(contentsOf: Self.folder.appendingPathComponent("access.json")) { s.privacy = try? JSONDecoder().decode([Access].self, from: d); s.privacy_today = (try? Data(contentsOf: Self.folder.appendingPathComponent("today.json"))).flatMap { try? JSONDecoder().decode(DayLog.self, from: $0) }?.items }
        if Prefs.agentsShare { let t = turn(.init(verb: "turns")); s.agents = t.turns; s.room_mb = t.room_mb; s.kept_free_mb = t.kept_free_mb }
        return s
    }
    func reports(_ days: Int) -> [ReportNote] { ReportNote.week(days) }
    func history(_ hours: Double) -> [Sample] { Recorder(folder: Self.folder).samples(since: Date().addingTimeInterval(-hours * 3600)) }
    func change(_ verb: String, _ app: String, _ reason: String) -> Reply { Line.send(Self.folder.appendingPathComponent("control.sock").path, verb, app, reason) }
    func turn(_ q: Line.Request) -> Reply { Line.send(Self.folder.appendingPathComponent("control.sock").path, q) }

    /// `--claim <mb> -- <command>`: waits for its turn, runs the command, keeps the claim alive and gives it back. For work that would keep an agent too busy to renew.
    func run(_ command: [String], _ q: Line.Request) -> Int32 {
        func say(_ s: String) { FileHandle.standardError.write(Data(("TheGuard: " + s + "\n").utf8)) }
        var r = turn(q), wait = 0
        while let t = r.turn, ["wait", "stop"].contains(t.answer) {
            guard let id = t.claim else { say(t.message); return 75 }
            if wait % 60 == 0 { say(t.message + (t.about_seconds.map { " About \($0) seconds." } ?? "")) }
            sleep(5); wait += 5; var n = Line.Request(verb: "renew"); n.claim = id; r = turn(n)
            if r.turn?.answer == "stop", r.turn?.message.contains("has ended") == true { r = turn(q) }
        }
        if r.turn?.answer == "too_big" { say(r.message); return 75 }
        if r.turn?.answer != "go" { say(r.message + " Starting anyway.") }        // nobody is taking turns, so there is nothing to wait for
        var pid: pid_t = 0; var args = command.map { strdup($0) } + [nil]; defer { args.forEach { free($0) } }
        guard posix_spawnp(&pid, command[0], nil, nil, &args, environ) == 0 else { say("couldn't start \(command[0])."); release(r.turn?.claim); return 127 }
        let child = pid; var passed: [DispatchSourceSignal] = []
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s, SIG_IGN); let d = DispatchSource.makeSignalSource(signal: s, queue: .global()); d.setEventHandler { if s != SIGINT { kill(child, s) } }; d.resume(); passed.append(d) }      // Control-C reaches the command by itself
        var status: Int32 = 0, next = Date().addingTimeInterval(30), last = "go"
        while waitpid(pid, &status, WNOHANG) == 0 {
            usleep(200_000); guard Date() >= next, let id = r.turn?.claim else { continue }; next = Date().addingTimeInterval(30)
            var n = Line.Request(verb: "renew"); n.claim = id; if let t = turn(n).turn { if t.answer != last, t.answer != "go" { say(t.message) }; last = t.answer }
        }
        withExtendedLifetime(passed) {}; release(r.turn?.claim); return status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
    }
    private func release(_ id: UInt32?) { guard let id else { return }; var q = Line.Request(verb: "release"); q.claim = id; _ = turn(q) }
}

func status() {
    let s = Sensors(); _ = s.read(); Thread.sleep(forTimeInterval: 1.5)
    let r = s.read(), all = Processes.snapshot(cpu: true), u = Processes.usage(all)
    print("\(Words.headline(Policy().level(r), paused: 0).title).")
    print("Memory \(r.usedPercent)% used   Processor \(Int(r.cpu))%   Graphics \(Int(r.gpu))%   Heat \(["normal", "warm", "hot", "too hot"][min(3, r.heat)])")
    print("Most memory:    " + u.sorted { $0.memory > $1.memory }.prefix(3).map { "\($0.name) \(Words.size($0.memory))" }.joined(separator: ", "))
    print("Most processor: " + u.sorted { $0.cpu > $1.cpu }.prefix(3).map { "\($0.name) \(String(format: "%.1f", $0.cpu / 100)) cores" }.joined(separator: ", "))
    let c = Processes.candidates(all, protected: Set(Prefs.protected)).first
    print("In an emergency it would pause: " + (c.map { "\($0.name) (\(Words.size($0.memory)))" } ?? "nothing (no eligible app is over 2 GB)"))
}

MainActor.assumeIsolated {
    Prefs.register()
    // What follows -- is someone else's command, and none of its words are ours.
    let every = CommandLine.arguments, cut = every.firstIndex(of: "--") ?? every.count, args = Array(every[..<cut]), command = Array(every.dropFirst(cut + 1))
    func value(_ f: String) -> String? { args.firstIndex(of: f).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    if args.contains("--help") {
        print("TheGuard\n  --status            one reading, then exit\n  --json              the same for programs, with every app (add --reports for reports)\n  --pause <app>       ask to pause an app; --resume <app> to undo; --reason <why>\n  --mcp               speak Model Context Protocol, for AI agents\n  --claim <mb> [--least mb] [--minutes n] [--uses a,b] [--bid 0-100] [--reason why] [-- command]\n                      claim memory for heavy work; with a command, wait, run it and give it back\n  --renew <claim>, --release <claim>\n  --turns             who has claimed what\n  --drill             try every known trick on the alarms, with real programs\n  --console           open the console window\n  --reports           explain this week's crash reports\n  --report [hours]    what this Mac has been doing\n  --export [hours]    the same as raw data, app names removed (--with-names keeps them)\n  --open-at-login on|off\n  --demo [name|all]   show made-up alerts: \(Studio.names.joined(separator: ", "))\n  --rehearse <folder> test the live alert window by itself\n  --snapshot <folder> save pictures of every screen, and the sounds\n  --icon <file.png>   save the app icon"); exit(0)
    }
    StudioAgents.handle(args)
    let direct = DirectBackend()
    if args.contains("--mcp") {
        setvbuf(stdout, nil, _IOLBF, 0); let s = AgentServer(direct, sharing: { Prefs.agentsShare })
        while let l = readLine() { if !l.isEmpty, let o = s.handle(l) { print(o) } }
        exit(0)
    }
    for v in ["pause", "resume"] { if let a = value("--" + v) {
        let r = direct.change(v, a, value("--reason") ?? ""); print(args.contains("--json") ? AgentServer.json(r) : r.message); exit(r.ok ? 0 : 1)
    } }
    if args.contains("--drill-part") { Drill.part(Array(args.drop { $0 != "--drill-part" }.dropFirst())) }
    if args.contains("--drill") { exit(Drill.run(quick: args.contains("--quick"))) }
    if let mb = value("--claim").flatMap(Int.init), mb > 0 {
        var q = Line.Request(verb: "claim", reason: value("--reason") ?? ""); q.mb = mb; q.least_mb = value("--least").flatMap(Int.init); q.minutes = value("--minutes").flatMap(Double.init); q.bid = value("--bid").flatMap(Int.init)
        q.uses = value("--uses").map { $0.split(separator: ",").map(String.init) }
        if !command.isEmpty { exit(direct.run(command, q)) }
        let r = direct.turn(q); print(r.turn.map { AgentServer.json($0) } ?? r.message); exit(r.turn?.answer == "go" ? 0 : 1)
    }
    for v in ["renew", "release"] { if let id = value("--" + v).flatMap(UInt32.init) {
        var q = Line.Request(verb: v, reason: value("--reason") ?? ""); q.claim = id; let r = direct.turn(q); print(r.turn.map { AgentServer.json($0) } ?? r.message); exit(["go", "wait", "released"].contains(r.turn?.answer) ? 0 : 1)
    } }
    if args.contains("--turns") { let r = direct.turn(.init(verb: "turns")); print(AgentServer.json(r, pretty: true)); exit(r.ok ? 0 : 1) }
    if args.contains("--json") {
        print(args.contains("--reports") ? AgentServer.json(direct.reports(7), pretty: true) : AgentServer.json(direct.snapshot(12), pretty: true)); exit(0)
    }
    if args.contains("--resume-all") { let p = Pauser(file: DirectBackend.folder.appendingPathComponent("paused.json")); if p.unreadable { print(Words.recordLost.body) }; exit(p.unreadable ? 1 : 0) }      // for the uninstaller
    if args.contains("--status") { status(); exit(0) }
    if args.contains("--report") || args.contains("--export") {
        let folder = Place.folder
        let hours = (value("--report") ?? value("--export")).flatMap(Double.init) ?? 24
        let all = Recorder(folder: folder).samples(since: Date().addingTimeInterval(-hours * 3600))
        if args.contains("--report") { print(Recorder.report(all)); exit(0) }
        let c = JSONEncoder(); c.outputFormatting = [.sortedKeys]
        for s in args.contains("--with-names") ? all : Recorder.anonymous(all) { if let d = try? c.encode(s) { print(String(decoding: d, as: UTF8.self)) } }
        exit(0)
    }
    if args.contains("--reports") {
        let d = Diagnostic.all(since: Date().addingTimeInterval(-7 * 86_400)), s = Words.summary(d)
        print("\(s.title) in the past week. \(s.body)\n")
        for g in DiagnosticGroup.from(d.filter { $0.kind.matters }) + DiagnosticGroup.from(d.filter { !$0.kind.matters }) {
            let m = Words.explain(g); print("\(g.latest.kind.matters ? "!" : " ") \(g.latest.date.formatted(date: .abbreviated, time: .shortened))  \(m.title). \(m.body)")
        }
        exit(0)
    }
    if args.contains("--hold-memory") {          // the fire drill's stand-in for a runaway app
        let n = 2200 << 20, m = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 16384)
        for i in stride(from: 0, to: n, by: 16384) { m.storeBytes(of: UInt64(i) | 1, toByteOffset: i, as: UInt64.self) }
        alarm(60); while true { pause() }
    }
    if let v = value("--open-at-login") {
        do { if v == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { print("macOS said no: \(error.localizedDescription)"); exit(1) }
        print("Open at login is \(SMAppService.mainApp.status == .enabled ? "on" : "off")."); exit(0)
    }
    if let d = value("--snapshot") { _ = NSApplication.shared; Studio.snapshots(to: URL(fileURLWithPath: d)); exit(0) }
    if let f = value("--icon") { _ = NSApplication.shared; Studio.icon(to: URL(fileURLWithPath: f)); exit(0) }
    if let d = value("--rehearse") {
        AppDelegate.watch = Watch(demo: true); AppDelegate.rehearse = URL(fileURLWithPath: d); Prefs.d.setVolatileDomain(["sounds": false, "agentsAct": false, "autoPause": true, "privacy": "first", "protected": [String](), "grouped": false], forName: UserDefaults.argumentDomain)      // the person's own settings mustn't change what is tested
    } else if args.contains("--check-coming") && !args.contains("stuck") { AppDelegate.watch = Watch(demo: true)
    } else if args.contains("--check-console") { AppDelegate.watch = ConsoleStudio.watch(); Prefs.d.setVolatileDomain(["finish": "black", "movement": true, "protected": [String](), "agentsPause": "ask"], forName: UserDefaults.argumentDomain)
    } else if args.contains("--measure-menu") || args.contains("--check-menu") { AppDelegate.watch = Watch(demo: true); Prefs.d.setVolatileDomain(["grouped": false, "openGroups": "", "protected": [String](), "finish": "system"], forName: UserDefaults.argumentDomain)
    } else if args.contains("--demo") {
        AppDelegate.watch = args.contains("--console") ? ConsoleStudio.watch() : Watch(demo: true)
        let n = value("--demo") ?? "all"; AppDelegate.demo = Studio.names.contains(n) ? [n] : Studio.names
    } else {
        // Two guards would argue over the same apps.
        try? FileManager.default.createDirectory(at: DirectBackend.folder, withIntermediateDirectories: true)
        let lock = open(DirectBackend.folder.appendingPathComponent("guard.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)      // beside what it protects
        if lock < 0 { print("TheGuard can't write to its folder."); exit(1) }
        if flock(lock, LOCK_EX | LOCK_NB) != 0 {
            if args.contains("--console") { DistributedNotificationCenter.default().postNotificationName(.init("theguard.console"), object: nil, deliverImmediately: true); exit(0) }
            print("TheGuard is already running."); exit(0) }
    }
    NSApplication.shared.setActivationPolicy(.accessory)      // before anything else, so there's no moment when it counts as a normal app
    let delegate = AppDelegate(); NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
