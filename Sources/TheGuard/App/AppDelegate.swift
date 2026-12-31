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
    private var accessBadge: AnyCancellable?
    private var icon: AnyCancellable?, saying: AnyCancellable?, outside: Any?

    // MARK: the menu

    private func makeItem() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item = i
        i.button?.imagePosition = .imageOnly; i.button?.target = self; i.button?.action = #selector(clicked); i.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        menu.behavior = .transient; menu.delegate = self; menu.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let w = Self.watch
        let waiting = w.feed.objectWillChange.map { _ in }.prepend(()).receive(on: DispatchQueue.main).map { [weak w] _ in MainActor.assumeIsolated { w?.feed.needs.count ?? 0 } }.removeDuplicates()
        saying = Publishers.CombineLatest4(w.$level, w.$paused, w.$access, waiting).map { Words.mark($0, paused: $1, $2, needs: $3) }.removeDuplicates().sink { [weak self] t in DispatchQueue.main.async { self?.item?.button?.toolTip = t } }
        let p = MarkPainter(i.button)
        // Who waits for you and who is watching you are told apart by their own signs. See `BarSigns`.
        let changes: [AnyPublisher<Void, Never>] = [w.$level.map { _ in }.eraseToAnyPublisher(), w.$access.map { _ in }.eraseToAnyPublisher(), w.$privacyWorks.map { _ in }.eraseToAnyPublisher(), w.feed.objectWillChange.map { _ in }.eraseToAnyPublisher()]
        accessBadge = Publishers.MergeMany(changes).receive(on: DispatchQueue.main).map { [weak w] _ in MainActor.assumeIsolated { w.map(Self.signs) ?? BarSigns(signs: []) } }.removeDuplicates().sink { s in MainActor.assumeIsolated { p.show(s) } }
        icon = Publishers.CombineLatest3(w.$level, w.$paused, w.$access).map { l, h, a in Mark.of(l, paused: !h.isEmpty, watched: a.contains { [.camera, .microphone, .screen].contains($0.uses) }) }.removeDuplicates().sink { p.show($0) }
    }
    static func signs(_ w: Watch) -> BarSigns {
        BarSigns.of(w.level, needs: w.feed.needs.count, watching: w.privacyWorks ? MenuState.activeNames(w.access).count : 0, limit: w.feed.limits.map(\.used).max(), context: w.feed.fullest?.value)
    }
    /// A click opens the menu. A right-click has the few things worth reaching without it.
    @objc private func clicked() {
        guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.modifierFlags.contains(.control) else { return toggleMenu() }
        menu.performClose(nil); guard let b = item?.button else { return }
        b.highlight(true); markMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 6), in: b); b.highlight(false)
    }
    func markOffers() -> [PartAction] { Offers.mark(Self.watch, open: { [weak self] in self?.toggleMenu() }, settings: { [weak self] in self?.openSettings() }) }
    func markMenu() -> NSMenu {
        let m = ActionMenu.make(markOffers(), dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        let v = NSMenuItem(title: "TheGuard \(Watch.version)", action: nil, keyEquivalent: ""); v.isEnabled = false; m.addItem(.separator()); m.addItem(v); return m
    }
    /// Control-Option-Command-G. An alert comes first, because it is waiting. Otherwise it opens the menu.
    func hotKeyed() { if panel?.showing == true { panel?.focus() } else { toggleMenu() } }
    @objc func toggleMenu() {
        guard let b = item?.button else { return }
        if menu.isShown { menu.performClose(nil); return }
        if report != nil { Self.watch.feedback.close(); return }
        if welcomeWaits, Self.watch.level == .calm, Self.watch.paused.isEmpty { return welcome() }
        LineSound.prepare(); let state = MenuState(Self.watch)          // made here, so there is only ever one for each menu
        state.canExpand = (b.window?.screen?.visibleFrame.width ?? 0) >= 700
        state.wide = state.canExpand && !Self.watch.demo && Prefs.d.bool(forKey: "widePressure")
        let h = NSHostingController(rootView: Farewell(leaving: leaving, critical: Self.watch.level == .critical, menu: MenuPanel(watch: Self.watch, openSettings: { [weak self] in self?.menu.performClose(nil); self?.openSettings() }, close: { [weak self] in self?.menu.performClose(nil) }, state: state))); h.sizingOptions = .preferredContentSize
        menu.contentViewController = h; Self.watch.popoverOpen = true
        menu.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); h.view.window?.makeKey(); b.highlight(true)
        // A background app isn't told about clicks elsewhere, so it listens for them, and only while the menu is open.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.menu.performClose(nil) } }
    }
    private var report: CardWindow?
    var reportFrame: NSRect? { report?.frame }

    static func reportRect(beside anchor: NSRect, on screen: NSRect) -> NSRect {
        let size = FeedbackPanel.size
        let left = anchor.minX - 12 - size.width, right = anchor.maxX + 12
        let x = right + size.width <= screen.maxX ? right : left
        return NSRect(origin: NSPoint(x: max(screen.minX, min(screen.maxX - size.width, x)),
                                     y: max(screen.minY, min(screen.maxY, anchor.maxY) - size.height)), size: size)
    }

    func presentReport() {
        if let report { report.makeKeyAndOrderFront(nil); return }
        guard let button = item?.button, let bar = button.window else { return }
        let parent = menu.isShown ? menu.contentViewController?.view.window : nil
        guard let screen = parent?.screen ?? bar.screen ?? NSScreen.main else { return }
        let anchor = parent?.frame ?? bar.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = Self.reportRect(beside: anchor, on: screen.visibleFrame)
        if menu.isShown { menu.behavior = .applicationDefined }
        let panel = CardWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        panel.contentView = NSHostingView(rootView: FeedbackPanel(desk: Self.watch.feedback).finished())
        panel.setFrame(frame, display: true)
        report = panel
        if let parent { parent.addChildWindow(panel, ordered: .above) }
        panel.makeKeyAndOrderFront(nil)
    }
    private func dismissReport() {
        guard let panel = report else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        report = nil
        if menu.isShown && !closing {
            menu.behavior = .transient
            menu.contentViewController?.view.window?.makeKey()
        }
    }
    /// Closed means gone. Nothing is kept that could go on drawing or updating.
    func popoverDidClose(_ n: Notification) {
        if Self.watch.feedback.atMenu { Self.watch.feedback.close() }
        if let o = outside { NSEvent.removeMonitor(o); outside = nil }
        menu.contentViewController = nil; item?.button?.highlight(false); Self.watch.popoverOpen = false; forgetIcons(); closing = false; menu.behavior = .transient; shrink()
        if asking { asking = false; Task { @MainActor in self.askToLeave() } }
    }
    /// A moment after the last window closes, everything only a window needs is given back to the Mac.
    private func shrink() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in guard let self, !self.menu.isShown, self.console == nil, self.welcoming == nil else { return }; LineSound.rest(); malloc_zone_pressure_relief(nil, 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { malloc_zone_pressure_relief(nil, 0) }      // the players let go of their sound a little later
        }
    }
    func popoverWillClose(_ n: Notification) { closing = true }
    var menuIsOpen: Bool { menu.isShown }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        _ = Sound.shared
        makeItem()
        panel = AlertPanel(Self.watch, invisible: Self.rehearse != nil)
        // Control-Option-Command-G moves the keyboard to an alert, or opens the menu. It never happens unasked.
        if Self.rehearse == nil {
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, me in MainActor.assumeIsolated { Unmanaged<AppDelegate>.fromOpaque(me!).takeUnretainedValue().hotKeyed() }; return noErr }, 1, &t, Unmanaged.passUnretained(self).toOpaque(), nil)
            RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x54475244, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        }
        Self.watch.openTools = { [weak self] in
            self?.menu.performClose(nil)
            self?.makeConsole()
            self?.model?.showTools()
            self?.openConsole()
        }
        Self.watch.openAgentSettings = { [weak self] in
            self?.openConsole(.settings)
            self?.model?.section = .agents
        }
        Self.watch.openAgents = { [weak self] page in
            self?.menu.performClose(nil)
            self?.openConsole(.agents)
            self?.model?.agentPage = page
            self?.model?.agentRequest += 1
        }
        Self.watch.openComputer = { [weak self] in self?.menu.performClose(nil); self?.openConsole(.computer) }
        Self.watch.openConsole = { [weak self] in self?.menu.performClose(nil); self?.openConsole() }
        Self.watch.openReports = { [weak self] in self?.menu.performClose(nil); self?.openConsole(.history); self?.model?.historyPage = .crashes }
        Self.watch.restart = { [weak self] in self?.leaving.yes() }
        Self.watch.feedback.presentAtMenu = { [weak self] in self?.presentReport() }
        Self.watch.feedback.dismissMenu = { [weak self] in self?.dismissReport() }
        Self.watch.openFeedback = { [weak self] in self?.menu.performClose(nil); if self?.console?.isKeyWindow != true { self?.openConsole() } }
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
        // After an update the skills in the tools' folders are brought up to date without anyone opening a window. Looking changes nothing else.
        if !Self.watch.demo, Self.rehearse == nil, known, MCPSetup.available { DispatchQueue.main.asyncAfter(deadline: .now() + 10) { MCPSetup.shared.run(.inventory) } }
        if CommandLine.arguments.contains("--check-memory") { Task { await MemoryCheck.run(self) } }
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
        let n = Newer(Self.watch, Prefs.d); newer = n; if !Self.watch.demo { n.arrived(known: u) }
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
    /// For a check that ends by itself.
    func quietly() { Self.watch.stop() }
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
                MainActor.assumeIsolated { self?.model?.stop(); self?.console?.contentView = nil; self?.console = nil; self?.model = nil; forgetIcons(); self?.shrink() } }
        }
    }
    func openConsole(_ tab: ConsoleModel.Tab? = nil) {
        makeConsole(); LineSound.prepare(); if let tab { model?.tab = tab }
        model?.load()
        // Exercising deep links in the console check must leave the user's keyboard alone.
        if Self.watch.demo && CommandLine.arguments.contains("--check-console") { return }
        NSApp.activate(ignoringOtherApps: true); console?.makeKeyAndOrderFront(nil)
    }
    func openSettings() { openConsole(.settings) }
}
