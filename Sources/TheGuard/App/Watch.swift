import AppKit
import TheGuardCore

@MainActor final class Watch: ObservableObject {
    /// Only published while someone is looking. Redrawing a closed menu was most of what this app used to cost.
    @Published var reading = Reading(freePercent: 100)
    private(set) var latest = Reading(freePercent: 100)
    @Published var level = Level.calm
    @Published var apps: [AppLoad] = []
    @Published var access: [Access] = []            // who is watching or listening now
    @Published var privacyWorks = false
    var totalMB: Int { demo ? 16_384 : Int(ProcessInfo.processInfo.physicalMemory >> 20) }
    private var privacy: PrivacyWatch?
    private var learned: [String] = []
    private(set) var using: [Access] = []
    private var fading: [String: (Access, Date)] = [:], visits = Visits()
    private var met: Set<String> = [], told: [String: Date] = [:]
    var liveOpen = false { didSet { if !demo, liveOpen != oldValue { if liveOpen { reading = latest; look(); refreshUsage(); feed.read(); lookForVersion() }; pace() } } }
    @Published var today = DayLog()
    @Published var remaining: [Families.Survivor] = []
    @Published var families: [Family] = []
    var expectedHelpers = Set<UInt64>()
    @Published var agents = AgentsState()
    let feed = Feed()
    let resources = Resources()
    var turns: TurnTaking?                          // set in start(), so demos have none
    @Published var installing = false
    @Published var downloadPercent = 0
    @Published private(set) var checkingVersion = false
    @Published private(set) var checkedVersion: Updates.Answer?
    var updateTitle: String {
        if installing {
            if downloadPercent >= 100 { return "Verifying…" }
            return downloadPercent == 0 ? "Downloading…" : "Downloading \(downloadPercent)%"
        }
        if let newer { return "Install " + newer + " and restart" }
        if checkingVersion { return "Checking…" }
        if checkedVersion == .unknown { return "Retry update check" }
        if checkedVersion == .current { return "Up to date (\(Self.version))" }
        return "Check for updates"
    }
    func updateFromMenu() {
        guard !demo, !checkingVersion, !installing else { return }
        if newer != nil { installUpdate() }
        else { Task { _ = await checkForUpdates() } }
    }
    var restart: () -> Void = {}
    func installUpdate() {
        guard !demo, !installing, let version = newer else { return }
        downloadPercent = 0
        installing = true
        Task {
            do {
                let app = Bundle.main.bundleURL
                let candidate = try await MacRelease.prepare(version: version, mine: Self.version, app: app) { [self] percent in
                    Task { @MainActor in
                        guard self.installing, self.downloadPercent < percent else { return }
                        self.downloadPercent = percent
                    }
                }
                try MacRelease.replace(app, with: candidate)
                restart()
            } catch {
                installing = false
                let alert = NSAlert()
                alert.messageText = "Couldn’t install TheGuard " + version
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Close")
                alert.addButton(withTitle: "View release")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(Updates.page) }
            }
        }
    }
    @Published var newer: String?                   // a version that can be downloaded
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    private var updates: NSBackgroundActivityScheduler?
    var busyNow: Bool { reading.cpu >= 90 || reading.gpu >= 95 }
    private var watched: Bool { popoverOpen || liveOpen }
    @Published var open: String?                    // the app whose details are showing
    @Published var trend: [Int] = []
    @Published var appReports: [ReportNote] = []
    private var socket: Int32?
    @Published var paused: [PausedApp] = [] { didSet { if paused.isEmpty, !oldValue.isEmpty { alerts.removeAll { if case .safe = $0.kind { return true }; return false } } } }
    @Published var events: [Event] = []
    // The notices. See NoticeBoard.swift.
    @Published var alerts: [AlertItem] = [] { didSet { settleBoard() } }
    @Published var chosen: UUID? { didSet { if chosen != oldValue { settleBoard() } } }        // the one a person brought up
    @Published var earlier = false                 // Earlier today is showing
    var pointing = false, pinned = false, front: (UUID, Date)?         // pinned: chosen only because the pointer was on it
    let clock = NoticeClock()
    var lit: () -> Bool = { Lit.shared.on }         // whether anyone could be looking
    lazy var feedback = FeedbackDesk(self)
    lazy var computer = ComputerLook(demo: demo)
    @Published var snoozedUntil: Date?
    @Published var stubborn: Set<UUID> = []        // asked to quit, still here
    @Published var quitting: Set<UUID> = []
    @Published var popoverOpen = false { didSet { if !demo, popoverOpen != oldValue { if popoverOpen { reading = latest; look(); refreshUsage(); feed.read(); lookForVersion() }; pace() } } }

    let demo: Bool
    let folder: URL
    var openTools: () -> Void = {}
    var openAgentSettings: () -> Void = {}
    var openAgents: (AgentsView.Page) -> Void = { _ in }
    var openComputer: () -> Void = {}, openConsole: () -> Void = {}, openReports: () -> Void = {}, openFeedback: () -> Void = {}
    private(set) var pauser: Pauser?
    var policy = Policy()
    /// Whether anyone can see the numbers. Read from the sensors' queue.
    private final class Eyes: @unchecked Sendable { private let l = NSLock(); private var o = false; var open: Bool { get { l.lock(); defer { l.unlock() }; return o } set { l.lock(); o = newValue; l.unlock() } } }
    private let eyes = Eyes()
    private let sensors = Sensors()
    private(set) var gpuShare: [Int32: Double] = [:]
    /// The rescue has a lane of its own. Nothing here writes to disk or starts another program, so nothing can be ahead of it in the queue.
    private let lane = DispatchQueue(label: "theguard.rescue", qos: .userInteractive)
    let work = DispatchQueue(label: "theguard.details", qos: .utility)
    private let holdings = Holdings()                            // only touched on `lane`
    private var timer: DispatchSourceTimer?
    private var pressure: DispatchSourceMemoryPressure?
    private var interval = 0
    private(set) var recorder: Recorder?
    private var sessions: SessionRecord?
    private var namedApps = Date.distantPast
    private var activity: NSObjectProtocol?
    private var past: [(Date, [String: UInt64])] = []
    private var lastUsage = Date.distantPast
    private var busy = false
    private var behind: (app: String, says: String, at: Date)?        // the last container named, for an emergency that has no time to ask

    /// A test copy that may skip the first ten minutes of asking. See `Place.knowsUse`.
    var knowsUse = Place.knowsUse()
    init(demo: Bool = false, folder: URL = Place.folder) { self.demo = demo; self.folder = folder; feed.follow(resources) }

    func start() {
        guard !demo else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0o700); try? FileManager.default.removeItem(at: folder.appendingPathComponent("ask"))
        Sound.shared.hushed = { [weak self] in self.map { w in !w.lit() || w.using.contains { $0.uses == .microphone || $0.uses == .camera } } ?? false }
        pauser = Pauser(file: folder.appendingPathComponent("paused.json"))
        if pauser?.unreadable == true { show(.critical, Words.recordLost, saying: .unsure) }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("events.json")) { events = (try? JSONDecoder().decode([Event].self, from: d)) ?? [] }
        if let f = pauser?.freed, !f.isEmpty { show(.good, Words.back(f.map(\.name)), icon: f[0].bundlePath, clip: .released) }      // after the past is loaded, or saying this would replace it
        // Without this, macOS may slow a quiet background app exactly when it is needed.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for memory emergencies")
        recorder = Recorder(folder: folder); sessions = SessionRecord(folder: folder)
        startTurns()
        feed.watched = { [weak self] in self?.watched == true }; feed.start()
        let s = sensors, eyes = eyes, kin = turns!.desk.families, look: @Sendable () -> Void = { [weak self] in
            let r = s.read(who: eyes.open), g = s.busiestGPUProcess, share = s.gpuShare      // copied here, because the sensors belong to this queue
            let f = kin.sample(), used = Families.usedMB()      // free when no agent is known
            let remaining = kin.remaining
            Task { @MainActor in
                if let self {
                    let visible = Prefs.agentsShare ? remaining : []
                    if self.remaining != visible { self.remaining = visible }
                    self.expectedHelpers.formIntersection(remaining.map(\.id))
                    let live = Prefs.agentsShare ? f.values.sorted { $0.agent.id < $1.agent.id } : []
                    if self.families != live { self.families = live }
                }
                self?.gpuShare = share; self?.take(r, gpuPid: g); self?.measured(r, f, used) }
        }
        let t = DispatchSource.makeTimerSource(queue: lane)
        t.setEventHandler(handler: look); timer = t; pace(); t.resume()
        // macOS wakes us the moment memory gets tight, so looking rarely costs nothing in speed.
        let m = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: lane)
        m.setEventHandler(handler: look); m.resume(); pressure = m
        socket = Line.listen(folder.appendingPathComponent("control.sock").path) { [weak self] q, pid in
            if q.verb == "ping" { return DispatchQueue.main.sync { MainActor.assumeIsolated { Reply(true, self?.privacyWorks == true ? "privacy" : "no_privacy", "") } } }
            if Desk.verbs.contains(q.verb) {
                guard Prefs.agentsShare else { var r = Reply(false, "off", Agents.off.message); r.turn = Agents.off; return r }
                guard let c = Desk.prepare(q, pid: pid, kin) else { return Reply(false, "failed", "TheGuard can't see who is calling right now. Try again in a moment.") }
                return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.turn(q, c) ?? Reply(false, "not_running", "TheGuard is closing.") } }
            }
            if q.verb.hasPrefix("feedback") {
                guard let who = kin.agent(of: pid, .looks) else { return Reply(false, "failed", "TheGuard can't see who is calling right now. Try again in a moment.") }
                return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.reported(q, by: who.name) ?? Reply(false, "not_running", "TheGuard is closing.") } }
            }
            // Before the snapshot, so a caller in a hurry is still there. With sharing off it is still worked out, because who may let go of what doesn't depend on it.
            guard let agent = kin.agent(of: pid, Prefs.agentsShare ? .acts : .looks) else { return Reply(false, "failed", "TheGuard can't see who is calling right now. Try again in a moment.") }
            let all = Processes.snapshot(cpu: false)
            return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.asked(q, by: agent.name, all, agent: agent) ?? Reply(false, "not_running", "TheGuard is closing.") } }
        }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("met.json")) { met = (try? JSONDecoder().decode(Set<String>.self, from: d)) ?? [] }
        let had = (try? Data(contentsOf: folder.appendingPathComponent("today.json"))).flatMap { try? JSONDecoder().decode(DayLog.self, from: $0) }
        if let had { today = had }; today.roll(Date()); saveAccess()
        if had?.day != today.day {       // first start today: ask macOS what happened before we arrived
            DispatchQueue.global(qos: .background).async { [weak self] in
                let h = Calendar.current.component(.hour, from: Date()) + 1, d = DayLog.replay(Processes.run("/usr/bin/log", ["show", "--last", "\(h)h", "--style", "compact", "--predicate", Privacy.activity])) { Self.appName($0).0 }
                Task { @MainActor in if let self, self.today.items.isEmpty { self.today.take(d); self.saveToday() } }
            }
        }
        privacy = PrivacyWatch(changed: { [weak self] a, pid in
            let all = pid.map { _ in Processes.snapshot(cpu: false) } ?? [:]
            let who = pid.flatMap { all[$0] }.map { Processes.name(Processes.owner($0, all).path) }
            Task { @MainActor in self?.sensed(a, unknown: who) }
        }, stuck: { [weak self] in Task { @MainActor in if Prefs.captureCheck { self?.show(.capture, Words.captureStuck) } } }, working: { [weak self] ok in Task { @MainActor in self?.privacyWorks = ok; if !ok { self?.using = []; self?.display() }; self?.saveAccess(); self?.saveToday() } })
        privacy?.start()
        reportLastCrash()
        if Prefs.updates {
            if let version = Prefs.d.string(forKey: "availableVersion"), Updates.isNewer(version, than: Self.version) { newer = version }
            Task { await self.checkIfDue() }
        }
        var nextFeedback = Date().addingTimeInterval(86400)
        let u = NSBackgroundActivityScheduler(identifier: "io.github.michaeljabbour.theguard.updates"); u.repeats = true; u.interval = 4 * 3600; u.tolerance = 300; u.qualityOfService = .background
        u.schedule { done in Task { @MainActor in await self.checkIfDue(); if Date() >= nextFeedback { nextFeedback = Date().addingTimeInterval(86400); await self.feedback.daily() }; done(.finished) } }; updates = u
    }
    /// Someone opened the menu or the console, so a new version should be there to see.
    private func lookForVersion() { Task { await checkIfDue() } }
    private func checkIfDue() async {
        guard Prefs.updates, Updates.due(last: Prefs.d.double(forKey: "lastVersionCheck"), now: Date().timeIntervalSince1970) else { return }
        _ = await checkForUpdates(showResult: false)
    }
    private var checks = 0
    func checkForUpdates(showResult: Bool = true) async -> Updates.Answer {
        guard !demo, !checkingVersion else { return checkedVersion ?? .unknown }
        checkingVersion = true
        defer { checkingVersion = false }
        Prefs.d.set(Date().timeIntervalSince1970, forKey: "lastVersionCheck")
        let answer = await Updates.check(Self.version)
        checkedVersion = showResult ? answer : nil; checks += 1; let mine = checks
        // An answer is about the moment it was given, so it doesn't stay on the menu.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in if let self, self.checks == mine { self.checkedVersion = nil } }
        if case .newer(let v) = answer { newer = v } else if answer == .current { newer = nil }
        Prefs.d.set(newer, forKey: "availableVersion")
        return answer
    }
    /// For the fire drill: the real emergency path, but only ever allowed to touch one throwaway program.
    private var only: Int32?
    func forgetRefusals() { said = [:] }
    /// Its own record each time. Another drill starting up would take a shared one for what a crash left behind, and let everything go.
    func drill(on pid: Int32) { only = pid; policy = Policy(); let f = FileManager.default.temporaryDirectory.appendingPathComponent("theguard-drill-\(getpid())-\(pid).json"); drilled = f; pauser = Pauser(file: f) }
    private var drilled: URL?

    /// Letting go comes first. Everything else can wait, and might have to.
    func stop() { feed.stop(); pauser?.resumeAll(); if let f = drilled { try? FileManager.default.removeItem(at: f) }; updates?.invalidate(); stopTurns(); if let r = recorder { work.sync { r.flush() } }; privacy?.stop(); if !demo { for f in ["access.json", "ask"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) } }; timer?.cancel(); if socket != nil { unlink(folder.appendingPathComponent("control.sock").path) } }

    // MARK: reacting

    /// Every five seconds when all is well, every second when it isn't.
    private func pace() {
        eyes.open = watched
        let close = watched || level > .calm || latest.freePercent < policy.limits.forecastBelow, n = !close ? 5 : popoverOpen && !liveOpen && level == .calm ? 2 : 1
        guard n != interval else { return }
        interval = n; timer?.schedule(deadline: .now() + (close ? 0.2 : Double(n)), repeating: Double(n), leeway: .milliseconds(close ? 100 : 1000))
    }

    private var lastTense = Date.distantPast
    private func record(_ r: Reading) {
        guard let rec = recorder else { return }
        let tense = level > .calm
        if tense, r.time.timeIntervalSince(lastTense) < 4 { return }      // writing every second would add to the traffic jam
        if tense { lastTense = r.time }
        guard Date().timeIntervalSince(namedApps) > (tense ? 20 : 60) else { work.async { rec.add(Sample(r), urgent: tense) }; return }
        namedApps = Date()
        let seen = sessions
        work.async {
            let all = Processes.snapshot(cpu: false), s = Sample(r, apps: Processes.usage(all)); rec.add(s, urgent: tense)
            seen?.add(SessionMoment(t: s.t, x: SessionNote.from(SessionRow.read(), all, now: s.t), l: LimitNote.from(PlanLimit.latest(Allowance.read().compactMap(PlanLimit.init), now: s.t))))       // the same moment, so they line up
        }
    }

    func take(_ r: Reading, gpuPid: Int32? = nil) {
        latest = r
        if watched { reading = r }
        if r.time.timeIntervalSince(looked) > (watched ? 5 : 30) { look(); let d = today.day; today.roll(r.time); if today.day != d { saveToday() } }
        let l = policy.level(r); if l != level { level = l }
        record(r); pace()
        for v in visits.finished(r.time, active: Set(using.map(\.id))) where v.access.uses != .location { note(Words.used(v)) }
        pauser?.prune(); if let p = pauser?.paused, p != paused { paused = p }
        let critical = Policy.isCritical(r)
        if !critical, r.freePercent < policy.limits.forecastBelow { remember() }
        if !critical, watched || level > .calm || r.freePercent < policy.limits.forecastBelow { refreshUsage() }
        for s in policy.step(r) { handle(s, gpuPid) }
        tidyBoard(r)
    }

    private func handle(_ s: Signal, _ gpuPid: Int32?) {
        switch s {
        case .memoryCritical: alerts.removeAll { $0.key == AlertItem.memory }; critical()
        case .memoryRecovered:
            turns?.pass = 0
            alerts.removeAll { switch $0.kind { case .critical, .paused: return true; default: return false } }        // no longer true, and it would stand in front of the good news
            show(paused.isEmpty ? .good : .safe, Words.recovered(paused), icon: paused.first?.bundlePath, saying: paused.isEmpty ? .clear : .resume)
        case .memoryLow: withUsage(cpu: false) { u in let t = u.max { $0.memory < $1.memory }; self.inside(t?.name) { self.warn(Words.low(t, inside: $0), t, about: AlertItem.memory) } }
        case .memoryRunningOut(let sec): withUsage(cpu: false) { u in
            let g = self.grower(u), can = g.map { self.choice($0.name, Processes.snapshot(cpu: false)) != nil } ?? false
            self.inside(g?.name) { self.warn(Words.runningOut(g, seconds: sec, inside: $0), g, kind: .filling(can ? g?.name : nil)) } }
        case .cpuBusy: withUsage(cpu: true) { u in let t = u.max { $0.cpu < $1.cpu }; self.warn(Words.cpu(t), t, about: "processor") }
        case .hot(let c): withUsage(cpu: true) { u in
            let t = u.max { $0.cpu < $1.cpu }, m = Words.hot(critical: c, t)
            if c { self.show(.critical, m, icon: t?.bundlePath, about: "heat", saying: .hot) } else { self.warn(m, t, about: "heat") } }
        case .gpuBusy:
            work.async {
                let all = Processes.snapshot(cpu: false)
                let o = gpuPid.flatMap { all[$0] }.map { Processes.owner($0, all) }
                Task { @MainActor in self.warn(Words.gpu(o.map { Processes.name($0.path) }), nil, icon: o.flatMap { Processes.bundle($0.path) }, about: "graphics") }
            }
        }
    }

    private func remember() {
        let h = holdings; lane.async { h.note() }
    }
    private func critical() {
        if only == nil, Prefs.autoPause, Policy.isCritical(latest), agentsGiveWay() { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if Policy.isCritical(self.latest) { self.critical() } }; return }
        let shield = Set(Prefs.protected), skip = pauser?.pids ?? [], only = only, held = holdings
        lane.async {
            let all = Processes.snapshot(cpu: false)
            var plan = Processes.rescue(all, before: held.earlier, protected: shield, excluding: skip)
            if let only { plan = .pause(Processes.candidates(all, excluding: skip).filter { $0.pids == [only] }) }
            let top = Processes.usage(all).max { $0.memory < $1.memory }
            Task { @MainActor in
                // Things may have eased while we looked.
                guard Policy.isCritical(self.latest) else { return }
                var a: PausedApp?
                if Prefs.autoPause, self.paused.filter({ self.turns?.desk.isWork($0) != true }).count < 3, case .pause(let list) = plan { for c in list.prefix(3) where a == nil { a = self.pauser?.pause(c) } }
                if let a {
                    self.paused = self.pauser!.paused
                    self.show(.paused(a), Words.paused(a), icon: a.bundlePath, saying: .appPaused)
                } else if !self.alerts.contains(where: { if case .critical = $0.kind { return true }; return false }) {
                    let why: Speaker.Cause = self.paused.contains { self.turns?.desk.isWork($0) != true } ? .stillShort : .short
                    if case .blame(let n) = plan { self.show(.critical, Words.blame(n, inside: self.behind.flatMap { $0.app == n && Date().timeIntervalSince($0.at) < 120 ? $0.says : nil }), icon: top?.name == n ? top?.bundlePath : nil, saying: why) }
                    else { self.show(.critical, Words.criticalNotPaused(top, automatic: Prefs.autoPause), icon: top?.bundlePath, saying: why) }
                }
            }
        }
    }

    private func warn(_ m: Message, _ u: Usage?, icon: String? = nil, kind: AlertItem.Kind = .warning, about: String? = nil) {
        if let s = snoozedUntil, s > Date() { note(m.title + " (snoozed)"); return }
        show(kind, m, icon: icon ?? u?.bundlePath, about: about)
    }

    func note(_ s: String) {
        events.insert(Event(text: s), at: 0); events = Array(events.prefix(300))
        guard !demo, let d = try? JSONEncoder().encode(events) else { return }
        if let rec = recorder { let e = Sample(latest, event: s); work.async { rec.add(e, urgent: true) } }
        keep(d, "events.json")
    }
    /// Off the main thread, readable only by you.
    private func keep(_ d: Data?, _ name: String) {
        let f = folder.appendingPathComponent(name)
        work.async { if let d { try? d.write(to: f, options: .atomic); chmod(f.path, 0o600) } else { try? FileManager.default.removeItem(at: f) } }
    }

    // MARK: what a person can do

    func resume(_ a: PausedApp) { close(a); turns?.desk.personResumed(a, now: Desk.uptime()); pauser?.resume(a); paused = pauser?.paused ?? []; Sound.shared.answered(.released); note("You resumed \(a.name)") }

    /// Asks politely first, so apps can offer to save. Force is only offered if that fails.
    func quit(_ a: PausedApp) {
        guard pauser != nil else { close(a); return }
        quitting.insert(a.id)
        let app = a.bundlePath != nil ? NSRunningApplication(processIdentifier: a.mainPid) : nil
        if app == nil { pauser?.terminate(a, force: false) }
        pauser?.resume(a); paused = pauser?.paused ?? []
        app?.terminate()
        note("You asked \(a.name) to quit")
        func look(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard self.quitting.contains(a.id) else { return }
                if !(self.pauser?.isRunning(a) ?? false) { self.close(a) } else if n >= 8 { self.stubborn.insert(a.id); look(n + 1) } else { look(n + 1) }
            }
        }
        look(0)
    }
    /// Quitting always goes through the card, where it is confirmed.
    func ask(_ a: PausedApp) {
        close(a); put(AlertItem(kind: .paused(a), message: Words.paused(a), iconPath: a.bundlePath, confirming: true), front: true)
    }
    func forceQuit(_ a: PausedApp) { pauser?.terminate(a, force: true); note("You force quit \(a.name)"); close(a) }
    func close(_ a: PausedApp) {
        quitting.remove(a.id); stubborn.remove(a.id)
        alerts.removeAll { switch $0.kind { case .paused(let p), .agentPaused(let p): return p.id == a.id; default: return false } }
    }
    func resetCapture(_ id: UUID) { dismiss(id); guard !demo else { return }; work.async { CaptureLeak.reset() }; note("Screen recording was reset") }

    // MARK: who is watching

    nonisolated static func appName(_ id: String) -> (String, String?) {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return (Processes.name(u.path + "/"), u.path) }
        return (id.contains(".") ? Processes.name("/" + id) : id, nil)
    }
    static func bundle(named n: String) -> String? { NSWorkspace.shared.runningApplications.first { $0.bundleURL.map { Processes.name($0.path + "/") } == n }?.bundleURL?.path }
    func sensed(_ a: [(Sense, String)], unknown: String?) {
        let now = Int(Date().timeIntervalSince1970)
        var next: [Access] = []
        for (s, n, id) in Privacy.resolve(a, capturer: unknown, learned: &learned, name: { Self.appName($0).0 }) {
            let x = Access(app: n, uses: s, ai: id != "Unknown" || n != "A background program" ? Privacy.isAI(n, id) : false, since: using.first { $0.app == n && $0.uses == s }?.since ?? now)
            if !next.contains(where: { $0.id == x.id }) { next.append(x) }
        }
        let old = using, t = Date(); guard next != old else { return }
        using = next
        for x in old where !next.contains(where: { $0.id == x.id }) { visits.ended(x, t); if x.uses != .location { today.ended(x, t) }; fading[x.id] = (x, t.addingTimeInterval(5)) }
        for x in next where !old.contains(where: { $0.id == x.id }) && x.uses != .location { visits.began(x, t); today.began(x, t); if x.app != Privacy.ownScreenshot { tell(x) } }
        display(); saveToday()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { self.display() }
    }
    /// Not being able to see for a moment, as at every start, is no reason to throw away what was seen.
    private func saveToday() { guard privacyWorks, let d = try? JSONEncoder().encode(today) else { return }; keep(d, "today.json") }
    /// Who follows the keyboard and mouse. Asked every half minute, or at once when someone is looking.
    private var looked = Date.distantPast, following: [Access] = [], lookedOnce = false
    private func look() {
        guard !demo else { return }; looked = Date()
        work.async { let a = Keyboard.apps(Keyboard.followers(), path: Processes.path); Task { @MainActor in
            guard a != self.following else { return }
            for x in a where !self.met.contains(x.id) { self.met.insert(x.id); self.note("\(x.app) can follow your keyboard and mouse") }        // written down, not announced
            if self.lookedOnce { for x in a where self.always(.keyboard) && !self.following.contains(x) { self.show(.privacy(x), Words.access(x, first: false)) } }; self.lookedOnce = true
            self.following = a; self.keep(try? JSONEncoder().encode(self.met), "met.json"); self.display()
        } }
    }
    /// A screenshot takes a fiftieth of a second. Keep it in view long enough to be read.
    private func display() {
        fading = fading.filter { k, v in v.1 > Date() && !using.contains { $0.id == k } }
        let a = (using + following + fading.values.map(\.0).sorted { $0.id < $1.id })
        if a != access { access = a; saveAccess() }
    }
    private func tell(_ x: Access) {
        let first = !met.contains(x.id), mode = Prefs.privacy
        met.insert(x.id); keep(try? JSONEncoder().encode(met), "met.json")
        let every = always(x.uses) || mode == "always" || mode == "ai" && x.ai
        guard every || mode != "never", first || every && Date().timeIntervalSince(told[x.id] ?? .distantPast) > 600 else { return }
        if let s = snoozedUntil, s > Date(), !first { return }
        told[x.id] = Date()
        show(.privacy(x), Words.access(x, first: first), icon: Self.bundle(named: x.app))
    }
    /// Only written while we can really see. No file means "unknown", which is not "nobody".
    private func saveAccess() { keep(privacyWorks ? try? JSONEncoder().encode(access) : nil, "access.json") }

    // MARK: asking an agent

    func ask(_ agent: Agent, _ topic: String, about: String? = nil, report: String? = nil) {
        guard !demo else { return }
        Prefs.d.set(agent.name, forKey: "agent")
        let r = latest, l = level, seen = access, where_ = folder, h = recorder
        Task.detached(priority: .userInitiated) {
            let written = report.flatMap { FileHandle(forReadingAtPath: $0) }.flatMap { try? $0.read(upToCount: 4 << 20) }.map { Processes.home(String(decoding: $0, as: UTF8.self)) }
            struct Facts: Encodable { var question: String, about: String?, snapshot: Snapshot, reports: [ReportNote], lastHour: [Sample], reportFile: String? }
            let s = Sensors(); _ = s.read(); try? await Task.sleep(for: .milliseconds(600)); _ = s.read()
            let all = Loads.list(Processes.snapshot(cpu: true), gpu: s.gpuShare, protected: Set(Prefs.protected))
            var snap = Snapshot(r, level: l, apps: Array(all.prefix(15)) + all.dropFirst(15).filter { $0.name == about }); snap.privacy = seen
            let past = h?.samples(since: Date().addingTimeInterval(-3600)) ?? [], n = max(1, past.count / 120)
            let f = Facts(question: topic, about: about, snapshot: snap, reports: ReportNote.week(7), lastHour: stride(from: 0, to: past.count, by: n).map { past[$0] }.filter { $0.e == nil }, reportFile: written == nil ? report : Agent.reportName + ", in this folder")
            let text = Processes.home(AgentServer.json(f, pretty: true))
            await MainActor.run { do {
                try agent.open(facts: text, report: written, in: where_)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { try? FileManager.default.removeItem(at: where_.appendingPathComponent("ask")) }     // long enough to be read
            } catch { self.note("Couldn't open \(agent.name)") } }
        }
    }

    // MARK: pausing by hand, and by agents

    private func choice(_ name: String, _ all: ProcessTable) -> Candidate? { Processes.candidates(all, protected: Set(Prefs.protected), excluding: pauser?.pids ?? [], atLeast: 0).first { $0.name == name } }
    private func freeze(_ c: Candidate, by who: String?, only: [Int32: UInt64]? = nil, ask: AgentAsk? = nil) -> Reply {
        guard let a = pauser?.pause(c, askedBy: who ?? "You", only: only) else { return Reply(false, "refused", only == nil ? "macOS didn't allow it." : "\(c.name) has closed or changed since you were asked.") }
        paused = pauser?.paused ?? []; mark(); note("\(who ?? "You") paused \(a.name)")
        if let g = ask?.agent { agentPaused(a, by: g, ask!.reason) }
        return Reply(true, "paused", "\(a.name) is paused.")
    }
    func toggle(_ a: AppLoad) {
        guard !demo else { return pretend(a) }
        if let p = paused.first(where: { $0.name == a.name }) { resume(p) } else { let all = Processes.snapshot(cpu: false), r = choice(a.name, all).map { freeze($0, by: nil) } ?? refusal(a.name, all); if r.ok { Sound.shared.answered(.held) } else { note(r.message) } }
        mark(); lastUsage = .distantPast; refreshUsage()
    }
    /// From the notice that it is filling up memory.
    func pause(filling name: String, _ card: UUID) {
        guard !demo else { return dismiss(card) }
        let all = Processes.snapshot(cpu: false), r = choice(name, all).map { freeze($0, by: nil) } ?? refusal(name, all)
        if r.ok { dismiss(card); Sound.shared.answered(.held) } else if let i = alerts.firstIndex(where: { $0.id == card }) { alerts[i].kind = .filling(nil); alerts[i].message.body = r.message }
    }
    func protect(_ n: String, _ on: Bool) { Prefs.protected = on ? Prefs.protected + [n] : Prefs.protected.filter { $0 != n }; lastUsage = .distantPast; refreshUsage() }
    /// Show the change at once, without waiting for the next look.
    func mark() { for i in apps.indices { let on = paused.contains { $0.name == apps[i].name }; if apps[i].paused != on { apps[i].paused = on; apps[i].can_pause = !on && apps[i].why_not == nil } } }

    private var said: [String: Date] = [:]                // apps the person said no about
    func asked(_ q: Line.Request, by who: String, _ all: ProcessTable, agent: AgentID? = nil) -> Reply {
        guard ["pause", "resume"].contains(q.verb) else { return Reply(false, "invalid", "Only pause and resume are possible.") }
        var r = AgentAsk(who: who, verb: q.verb, app: q.app, reason: Words.clean(q.reason), agent: agent), icon: String?, act = Prefs.agentsAct
        if q.verb == "pause" {
            guard let c = choice(q.app, all) else { return refusal(q.app, all) }
            r.exactly = Pauser.exactly(c); icon = c.bundlePath
            if let agent, let turns, !turns.desk.mine(agent, c) {
                if Prefs.agentsPause == "never" { return Reply(false, "refused", "The person doesn't let agents pause apps. Claim the memory you need instead.") }
                if let no = turns.desk.objection(agent, c, secondsSinceUsed: sinceUsed(c, all), now: Desk.uptime()) { return no }
                if cantTellIfUsed(c, all) { act = false }
            } else if agent != nil { r.agent = nil; let x = freeze(c, by: who, only: r.exactly); if let p = paused.last, x.ok { turns?.desk.own(p, by: agent!) }; return x }          // its own work, which it may always hold
            if !act, let t = said[q.app], Date().timeIntervalSince(t) < 600 { return Reply(false, "refused", "The person said no to this a few minutes ago.") }
        } else {
            guard let p = paused.first(where: { $0.name == q.app }) else { return Reply(false, "refused", "\(Words.clean(q.app, 60)) isn't paused.") }
            r.exactly = p.members; icon = p.bundlePath
            if let agent, let turns { return turns.desk.mayResume(p, agent) ? self.act(r) : Reply(false, "refused", "You can only resume what you paused yourself.") }
        }
        if Prefs.agentsPause == "never" { return Reply(false, "refused", "The person doesn't let agents pause apps.") }
        if act { return self.act(r) }
        guard !alerts.contains(where: \.expires) else { return Reply(false, "busy", "The person is already being asked something. Try again shortly.") }
        show(.ask(r), Words.asks(who, r.verb, Words.clean(r.app, 60), reason: r.reason), icon: icon)
        return Reply(true, "asked", "The person has been asked. Check mac_status to see what they decided.")
    }
    private func refusal(_ n: String, _ all: ProcessTable) -> Reply {
        let a = Loads.list(all, protected: Set(Prefs.protected), paused: paused).first { $0.name == n }
        return Reply(false, "refused", a?.paused == true ? "\(n) is already paused." : a?.why_not ?? "There's no app called \(n). Use the exact name from mac_status.")
    }
    private func act(_ r: AgentAsk) -> Reply {
        if r.verb == "pause" {
            // Only the processes they were shown, and only if it may still be paused: they may have protected it while the question was open.
            let all = Processes.snapshot(cpu: false)
            guard let c = Processes.candidates(all, protected: Set(Prefs.protected), excluding: pauser?.pids ?? [], atLeast: 0).first(where: { !Set($0.pids).isDisjoint(with: r.exactly.keys) }) else {
                return Reply(false, "refused", "\(r.app) has closed or changed since you were asked, or is protected now.")
            }
            return freeze(c, by: r.who, only: r.exactly, ask: r)
        }
        guard let p = paused.first(where: { $0.name == r.app && $0.members == r.exactly }) else { return Reply(false, "refused", "\(r.app) isn't paused.") }
        close(p); if let g = r.agent { turns?.desk.resumed(p, by: g, now: Desk.uptime()) }; pauser?.resume(p); paused = pauser?.paused ?? []; mark(); note("\(r.who) resumed \(r.app)"); return Reply(true, "resumed", "\(r.app) is running again.")
    }
    func answer(_ id: UUID, _ r: AgentAsk, _ yes: Bool) {
        dismiss(id); said[r.app] = yes || r.verb != "pause" ? nil : Date(); guard !demo || pauser != nil else { return }
        if yes { let x = act(r); if !x.ok { note(x.message) } } else { note("You told \(r.who) not to \(r.verb) \(r.app)") }
    }

    func look(at a: AppLoad) {
        open = open == a.name ? nil : a.name
        guard open != nil, !demo else { return }
        trend = []; appReports = []
        let rec = recorder
        Task.detached(priority: .userInitiated) {
            let t = rec?.samples(since: Date().addingTimeInterval(-3600)).compactMap { $0.a?[a.name] } ?? []
            let r = ReportNote.week(7).filter { $0.app == a.name }
            await MainActor.run { if self.open == a.name { self.trend = t; self.appReports = r } }
        }
    }

    // MARK: details

    private func reportLastCrash() {
        work.async { Diagnostic.keep() }      // before anything can tidy it away
        // Kept with the data, not the settings, and written before the card appears: each crash is mentioned once, ever.
        let note = folder.appendingPathComponent("last-crash.txt")
        guard let r = PanicReport.latest(), (try? String(contentsOf: note, encoding: .utf8)) != r.file,
              (try? r.file.write(to: note, atomically: true, encoding: .utf8)) != nil else { return }
        if Date().timeIntervalSince(r.date) < 86_400 { show(.crash(r), Words.crashed(r, before: recorder?.before(Recorder.bootTime()))) }
    }
    private func withUsage(cpu: Bool, _ then: @escaping @MainActor ([Usage]) -> Void) {
        work.async { let u = Processes.usage(Processes.snapshot(cpu: cpu)); Task { @MainActor in then(u) } }
    }
    /// Which container is behind it, when the app is an engine that runs them. It is asked to the side and only then, and gives up after a second and a half.
    private func inside(_ app: String?, _ then: @escaping @MainActor (String?) -> Void) {
        guard let app, ContainerEngine.isEngine(app) else { then(nil); return }
        DispatchQueue.global(qos: .userInitiated).async { let s = ContainerEngine.blame(app); Task { @MainActor in self.behind = s.map { (app, $0, Date()) }; then(s) } }
    }
    private func refreshUsage() {
        guard !busy, !demo, Date().timeIntervalSince(lastUsage) > 3.5 else { return }
        busy = true; lastUsage = Date()
        let share = gpuShare, keep = Set(Prefs.protected), held = paused
        work.async {
            let all = Processes.snapshot(cpu: true), l = Loads.list(all, gpu: share, protected: keep, paused: held), u = Processes.usage(all)
            Task { @MainActor in self.took(l, u) }
        }
    }
    private func took(_ l: [AppLoad], _ u: [Usage]) {
            self.busy = false
            if watched { apps = Array(l.prefix(40)); mark() }
            self.past.append((Date(), Dictionary(u.map { ($0.name, $0.memory) }, uniquingKeysWith: +)))
            self.past.removeAll { Date().timeIntervalSince($0.0) > 40 }
    }
    private func grower(_ u: [Usage]) -> Usage? {
        guard let old = past.first?.1 else { return u.max { $0.memory < $1.memory } }
        func gain(_ x: Usage) -> Int64 { Int64(x.memory) - Int64(old[x.name] ?? 0) }
        return u.max { gain($0) < gain($1) }
    }
}
