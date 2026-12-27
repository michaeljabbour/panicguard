import AppKit
import TheGuardCore

struct Event: Codable, Identifiable { var id = UUID(); var date = Date(); var text: String }

struct AgentAsk: Equatable, Sendable { var who, verb, app, reason: String }

struct AlertItem: Identifiable {
    enum Kind { case warning, critical, paused(PausedApp), good, crash(PanicReport), capture, ask(AgentAsk), privacy(Access) }
    let id = UUID()
    var kind: Kind
    var message: Message
    var iconPath: String?
    var confirming = false
    /// Warnings tidy themselves away. Anything that needs a decision stays until it gets one.
    var fades: Bool { switch kind { case .warning, .good, .privacy: return true; default: return false } }
    var tone: Tone { switch kind { case .critical, .paused: return .critical; case .good: return .resolved; default: return .notice } }
}

@MainActor final class Watch: ObservableObject {
    /// Only published while someone is looking. Redrawing a closed menu was most of what this app used to cost.
    @Published var reading = Reading(freePercent: 100)
    private var latest = Reading(freePercent: 100)
    @Published var level = Level.calm
    @Published var apps: [AppLoad] = []
    @Published var access: [Access] = []            // who is watching or listening now
    @Published var privacyWorks = false
    @Published var recent: [Reading] = []           // the last minute, while the live view is open
    var totalMB: Int { demo ? 16_384 : Int(ProcessInfo.processInfo.physicalMemory >> 20) }
    private var privacy: PrivacyWatch?
    private var using: [Access] = [], fading: [String: (Access, Date)] = [:], visits = Visits()
    private var met: Set<String> = [], told: [String: Date] = [:]
    var liveOpen = false { didSet { if !demo { recent = []; if liveOpen { reading = latest; refreshUsage() }; pace() } } }
    var busyNow: Bool { reading.cpu >= 90 || reading.gpu >= 95 }
    private var watched: Bool { popoverOpen || liveOpen }
    @Published var open: String?                    // the app whose details are showing
    @Published var trend: [Int] = []
    @Published var appReports: [ReportNote] = []
    private var socket: Int32?
    @Published var paused: [PausedApp] = []
    @Published var events: [Event] = []
    @Published var alerts: [AlertItem] = []
    @Published var snoozedUntil: Date?
    @Published var stubborn: Set<UUID> = []        // asked to quit, still here
    @Published var quitting: Set<UUID> = []
    var popoverOpen = false { didSet { if popoverOpen, !demo { reading = latest; refreshUsage(); pace() } } }

    let demo: Bool
    let folder: URL
    var openConsole: () -> Void = {}
    private var pauser: Pauser?
    private var policy = Policy()
    private let sensors = Sensors()
    private let work = DispatchQueue(label: "theguard.sensors", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var pressure: DispatchSourceMemoryPressure?
    private var interval = 0
    private var recorder: Recorder?
    private var namedApps = Date.distantPast
    private var captureTimer: Timer?
    private var activity: NSObjectProtocol?
    private var past: [(Date, [String: UInt64])] = []
    private var lastUsage = Date.distantPast
    private var busy = false

    init(demo: Bool = false) {
        self.demo = demo
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TheGuard")
    }

    func start() {
        guard !demo else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pauser = Pauser(file: folder.appendingPathComponent("paused.json"))
        if let d = try? Data(contentsOf: folder.appendingPathComponent("events.json")) { events = (try? JSONDecoder().decode([Event].self, from: d)) ?? [] }
        // Without this, macOS may slow a quiet background app exactly when it is needed.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for memory emergencies")
        recorder = Recorder(folder: folder)
        let s = sensors, look: @Sendable () -> Void = { [weak self] in
            let r = s.read(), g = s.busiestGPUProcess
            Task { @MainActor in self?.take(r, gpuPid: g) }
        }
        let t = DispatchSource.makeTimerSource(queue: work)
        t.setEventHandler(handler: look); timer = t; pace(); t.resume()
        // macOS wakes us the moment memory gets tight, so looking rarely costs nothing in speed.
        let m = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: work)
        m.setEventHandler(handler: look); m.resume(); pressure = m
        socket = Line.listen(folder.appendingPathComponent("control.sock").path) { [weak self] q, pid in
            let all = Processes.snapshot(cpu: false), who = all[pid].map { Self.caller($0, all) } ?? "Another program"
            return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.asked(q, by: who, all) ?? Reply(false, "not_running", "TheGuard is closing.") } }
        }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("met.json")) { met = (try? JSONDecoder().decode(Set<String>.self, from: d)) ?? [] }
        saveAccess()
        privacy = PrivacyWatch(changed: { [weak self] a, pid in
            let all = pid.map { _ in Processes.snapshot(cpu: false) } ?? [:]
            let who = pid.flatMap { all[$0] }.map { Processes.name(Processes.owner($0, all).path) }
            Task { @MainActor in self?.sensed(a, unknown: who) }
        }, working: { [weak self] ok in Task { @MainActor in self?.privacyWorks = ok; if !ok { self?.using = []; self?.display() } } })
        privacy?.start()
        captureTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkCapture() } }
        reportLastCrash()
    }
    /// For the fire drill: the real emergency path, but only ever allowed to touch one throwaway program.
    private var only: Int32?
    func drill(on pid: Int32) { only = pid; policy = Policy(); pauser = Pauser(file: FileManager.default.temporaryDirectory.appendingPathComponent("theguard-drill.json")) }

    func stop() { privacy?.stop(); access = []; if !demo { saveAccess() }; pauser?.resumeAll(); timer?.cancel(); if socket != nil { unlink(folder.appendingPathComponent("control.sock").path) } }

    // MARK: reacting

    /// Every five seconds when all is well, every second when it isn't.
    private func pace() {
        let close = watched || level > .calm || latest.freePercent < policy.limits.forecastBelow, n = close ? 1 : 5
        guard n != interval else { return }
        interval = n; timer?.schedule(deadline: .now() + (close ? 0.2 : Double(n)), repeating: Double(n), leeway: .milliseconds(close ? 100 : 1000))
    }

    private func record(_ r: Reading) {
        guard let rec = recorder else { return }
        let tense = level > .calm
        guard Date().timeIntervalSince(namedApps) > (tense ? 5 : 60) else { work.async { rec.add(Sample(r), urgent: tense) }; return }
        namedApps = Date()
        work.async { rec.add(Sample(r, apps: Processes.usage(Processes.snapshot(cpu: false))), urgent: tense) }
    }

    func take(_ r: Reading, gpuPid: Int32? = nil) {
        latest = r
        if watched { reading = r }
        if liveOpen { recent.append(r); recent.removeAll { r.time.timeIntervalSince($0.time) > 66 } }
        let l = policy.level(r); if l != level { level = l }
        record(r); pace()
        for v in visits.finished(r.time, active: Set(using.map(\.id))) where v.access.uses != .location { note(Words.used(v)) }
        pauser?.prune(); if let p = pauser?.paused, p != paused { paused = p }
        if watched || level > .calm || r.freePercent < policy.limits.forecastBelow { refreshUsage() }
        for s in policy.step(r) { handle(s, gpuPid) }
    }

    private func handle(_ s: Signal, _ gpuPid: Int32?) {
        switch s {
        case .memoryCritical: critical()
        case .memoryRecovered:
            alerts.removeAll { if case .critical = $0.kind { return true }; return false }
            show(.good, Words.recovered(paused), icon: paused.first?.bundlePath)
        case .memoryLow: withUsage(cpu: false) { u in let t = u.max { $0.memory < $1.memory }; self.warn(Words.low(t), t) }
        case .memoryRunningOut(let sec): withUsage(cpu: false) { u in let g = self.grower(u); self.warn(Words.runningOut(g, seconds: sec), g) }
        case .cpuBusy: withUsage(cpu: true) { u in let t = u.max { $0.cpu < $1.cpu }; self.warn(Words.cpu(t), t) }
        case .hot(let c): withUsage(cpu: true) { u in
            let t = u.max { $0.cpu < $1.cpu }, m = Words.hot(critical: c, t)
            if c { self.show(.critical, m, icon: t?.bundlePath) } else { self.warn(m, t) } }
        case .gpuBusy:
            work.async {
                let all = Processes.snapshot(cpu: false)
                let o = gpuPid.flatMap { all[$0] }.map { Processes.owner($0, all) }
                Task { @MainActor in self.warn(Words.gpu(o.map { Processes.name($0.path) }), nil, icon: o.flatMap { Processes.bundle($0.path) }) }
            }
        }
    }

    private func critical() {
        let shield = Set(Prefs.protected), skip = pauser?.pids ?? [], only = only
        work.async {
            let all = Processes.snapshot(cpu: false)
            let c = Processes.candidates(all, protected: shield, excluding: skip).first { only == nil || $0.pids == [only!] }
            let top = Processes.usage(all).max { $0.memory < $1.memory }
            Task { @MainActor in
                // Things may have eased while we looked.
                guard Policy.isCritical(self.latest) else { return }
                if Prefs.autoPause, self.paused.count < 3, let c, let a = self.pauser?.pause(c) {
                    self.paused = self.pauser!.paused
                    self.show(.paused(a), Words.paused(a), icon: a.bundlePath)
                } else if !self.alerts.contains(where: { if case .critical = $0.kind { return true }; return false }) {
                    self.show(.critical, Words.criticalNotPaused(top, automatic: Prefs.autoPause), icon: top?.bundlePath)
                }
            }
        }
    }

    private func warn(_ m: Message, _ u: Usage?, icon: String? = nil) {
        if let s = snoozedUntil, s > Date() { note(m.title + " (snoozed)"); return }
        show(.warning, m, icon: icon ?? u?.bundlePath)
    }

    func show(_ k: AlertItem.Kind, _ m: Message, icon: String? = nil) {
        let a = AlertItem(kind: k, message: m, iconPath: icon)
        if a.fades { alerts.removeAll { $0.fades } }
        alerts.append(a); if alerts.count > 3 { alerts.removeFirst() }
        note(m.title)
        Sound.shared.play(a.tone)
        if a.tone == .critical { Sound.shared.say(m.spoken) }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: m.title + ". " + m.body,
            .priority: (a.tone == .critical ? NSAccessibilityPriorityLevel.high : .medium).rawValue])
    }
    func dismiss(_ id: UUID) { alerts.removeAll { $0.id == id } }

    private func note(_ s: String) {
        events.insert(Event(text: s), at: 0); events = Array(events.prefix(50))
        guard !demo, let d = try? JSONEncoder().encode(events) else { return }
        if let rec = recorder { let e = Sample(latest, event: s); work.async { rec.add(e, urgent: true) } }
        try? d.write(to: folder.appendingPathComponent("events.json"), options: .atomic)
    }

    // MARK: what a person can do

    func resume(_ a: PausedApp) { close(a); pauser?.resume(a); paused = pauser?.paused ?? []; note("You resumed \(a.name)") }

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
        close(a); alerts.append(AlertItem(kind: .paused(a), message: Words.paused(a), iconPath: a.bundlePath, confirming: true))
    }
    func forceQuit(_ a: PausedApp) { pauser?.terminate(a, force: true); note("You force quit \(a.name)"); close(a) }
    private func close(_ a: PausedApp) {
        quitting.remove(a.id); stubborn.remove(a.id)
        alerts.removeAll { if case .paused(let p) = $0.kind { return p.id == a.id }; return false }
    }
    func resetCapture(_ id: UUID) { dismiss(id); guard !demo else { return }; work.async { CaptureLeak.reset() }; note("Screen recording was reset") }

    // MARK: who is watching

    static func appName(_ id: String) -> (String, String?) {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return (Processes.name(u.path + "/"), u.path) }
        return (id.contains(".") ? Processes.name("/" + id) : id, nil)
    }
    func sensed(_ a: [(Sense, String)], unknown: String?) {
        let now = Int(Date().timeIntervalSince1970)
        var next: [Access] = []
        for (s, id) in a {
            var (n, _) = Self.appName(id); if id == "Unknown" { n = unknown ?? "A background program" }
            // A name learned at the start is kept: macOS says "Unknown" again on every change.
            if id == "Unknown", unknown == nil, let was = using.first(where: { $0.uses == s }) { n = was.app }
            if Privacy.isOwnScreenshot(s, id) { n = Privacy.ownScreenshot }
            let x = Access(app: n, uses: s, ai: Privacy.isAI(n, id), since: using.first { $0.app == n && $0.uses == s }?.since ?? now)
            if !next.contains(where: { $0.id == x.id }) { next.append(x) }
        }
        let old = using, t = Date(); guard next != old else { return }
        using = next
        for x in old where !next.contains(where: { $0.id == x.id }) { visits.ended(x, t); fading[x.id] = (x, t.addingTimeInterval(5)) }
        for x in next where !old.contains(where: { $0.id == x.id }) && x.uses != .location { visits.began(x, t); if x.app != Privacy.ownScreenshot { tell(x) } }
        display()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { self.display() }
    }
    /// A screenshot takes a fiftieth of a second. Keep it in view long enough to be read.
    private func display() {
        fading = fading.filter { k, v in v.1 > Date() && !using.contains { $0.id == k } }
        let a = (using + fading.values.map(\.0).sorted { $0.id < $1.id }).filter { $0.app != Privacy.ownScreenshot }
        if a != access { access = a; saveAccess() }
    }
    private func tell(_ x: Access) {
        let first = !met.contains(x.id), mode = Prefs.privacy
        met.insert(x.id); if let d = try? JSONEncoder().encode(met) { try? d.write(to: folder.appendingPathComponent("met.json"), options: .atomic) }
        guard mode != "never", first || (mode == "ai" && x.ai && Date().timeIntervalSince(told[x.id] ?? .distantPast) > 600) else { return }
        if let s = snoozedUntil, s > Date(), !first { return }
        told[x.id] = Date()
        show(.privacy(x), Words.access(x, first: first), icon: NSWorkspace.shared.runningApplications.first { $0.bundleURL.map { Processes.name($0.path + "/") } == x.app }?.bundleURL?.path)
    }
    private func saveAccess() { if let d = try? JSONEncoder().encode(access) { try? d.write(to: folder.appendingPathComponent("access.json"), options: .atomic) } }

    // MARK: asking an agent

    func ask(_ agent: Agent, _ topic: String, about: String? = nil, report: String? = nil) {
        guard !demo else { return }
        Prefs.d.set(agent.name, forKey: "agent")
        let r = latest, l = level, seen = access, where_ = folder, h = recorder
        Task.detached(priority: .userInitiated) {
            struct Facts: Encodable { var snapshot: Snapshot, reports: [ReportNote], lastHour: [Sample], reportFile: String? }
            let s = Sensors(); _ = s.read(); try? await Task.sleep(for: .milliseconds(600)); _ = s.read()
            let all = Loads.list(Processes.snapshot(cpu: true), gpu: s.gpuShare, protected: Set(Prefs.protected))
            var snap = Snapshot(r, level: l, apps: Array(all.prefix(15)) + all.dropFirst(15).filter { $0.name == about }); snap.privacy = seen
            let past = h?.samples(since: Date().addingTimeInterval(-3600)) ?? [], n = max(1, past.count / 120)
            let f = Facts(snapshot: snap, reports: ReportNote.week(7), lastHour: stride(from: 0, to: past.count, by: n).map { past[$0] }, reportFile: report)
            let text = AgentServer.json(f, pretty: true)
            await MainActor.run { do { try agent.open(topic, facts: text, in: where_) } catch { self.note("Couldn't open \(agent.name)") } }
        }
    }

    // MARK: pausing by hand, and by agents

    private func freeze(_ name: String, by who: String?) -> Reply {
        let all = Processes.snapshot(cpu: false)
        guard let c = Processes.candidates(all, protected: Set(Prefs.protected), excluding: pauser?.pids ?? [], atLeast: 0).first(where: { $0.name == name }) else {
            let why = Loads.list(all, protected: Set(Prefs.protected), paused: paused).first { $0.name == name }
            return Reply(false, "refused", why?.paused == true ? "\(name) is already paused." : why?.why_not ?? "There's no app called \(name). Use the exact name from mac_status.")
        }
        guard let a = pauser?.pause(c, askedBy: who ?? "You") else { return Reply(false, "failed", "macOS didn't allow it.") }
        paused = pauser?.paused ?? []; mark(); note("\(who ?? "You") paused \(a.name)")
        return Reply(true, "paused", "\(name) is paused.")
    }
    func toggle(_ a: AppLoad) {
        guard !demo else { return }
        if let p = paused.first(where: { $0.name == a.name }) { resume(p) } else { let r = freeze(a.name, by: nil); if !r.ok { note(r.message) } }
        mark(); lastUsage = .distantPast; refreshUsage()
    }
    func protect(_ n: String, _ on: Bool) { Prefs.protected = on ? Prefs.protected + [n] : Prefs.protected.filter { $0 != n }; lastUsage = .distantPast; refreshUsage() }
    /// Show the change at once, without waiting for the next look.
    private func mark() { for i in apps.indices { let on = paused.contains { $0.name == apps[i].name }; if apps[i].paused != on { apps[i].paused = on; apps[i].can_pause = !on && apps[i].why_not == nil } } }

    nonisolated static func caller(_ p: Proc, _ all: ProcessTable) -> String {
        // The caller is usually this program, run by an agent, so name whoever started it.
        var c = p; while Processes.name(c.path) == "TheGuard", let up = all[c.ppid], up.pid > 1 { c = up }
        return Processes.name(Processes.owner(c, all).path)
    }
    func asked(_ q: Line.Request, by who: String, _ all: ProcessTable) -> Reply {
        guard ["pause", "resume"].contains(q.verb) else { return Reply(false, "invalid", "Only pause and resume are possible.") }
        let there = q.verb == "resume" ? paused.contains { $0.name == q.app } : Processes.candidates(all, protected: Set(Prefs.protected), excluding: pauser?.pids ?? [], atLeast: 0).contains { $0.name == q.app }
        guard there else { return q.verb == "pause" ? refusal(q.app, all) : Reply(false, "refused", "\(q.app) isn't paused.") }
        let r = AgentAsk(who: who, verb: q.verb, app: q.app, reason: q.reason.components(separatedBy: .newlines).joined(separator: " "))
        if Prefs.agentsAct { return act(r) }
        guard !alerts.contains(where: { if case .ask = $0.kind { return true }; return false }) else { return Reply(false, "busy", "The person is already being asked something. Try again shortly.") }
        show(.ask(r), Words.asks(who, r.verb, r.app, reason: r.reason), icon: all.values.first { Processes.name($0.path) == q.app }.flatMap { Processes.bundle($0.path) })
        return Reply(true, "asked", "The person has been asked. Check mac_status to see what they decided.")
    }
    private func refusal(_ n: String, _ all: ProcessTable) -> Reply {
        let a = Loads.list(all, protected: Set(Prefs.protected), paused: paused).first { $0.name == n }
        return Reply(false, "refused", a?.paused == true ? "\(n) is already paused." : a?.why_not ?? "There's no app called \(n). Use the exact name from mac_status.")
    }
    private func act(_ r: AgentAsk) -> Reply {
        if r.verb == "pause" { return freeze(r.app, by: r.who) }
        guard let p = paused.first(where: { $0.name == r.app }) else { return Reply(false, "refused", "\(r.app) isn't paused.") }
        close(p); pauser?.resume(p); paused = pauser?.paused ?? []; mark(); note("\(r.who) resumed \(r.app)"); return Reply(true, "resumed", "\(r.app) is running again.")
    }
    func answer(_ id: UUID, _ r: AgentAsk, _ yes: Bool) {
        dismiss(id); guard !demo || pauser != nil else { return }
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

    private func checkCapture() {
        guard Prefs.captureCheck, !alerts.contains(where: { if case .capture = $0.kind { return true }; return false }) else { return }
        DispatchQueue.global(qos: .utility).async {
            let n = CaptureLeak.errorsInLastTenSeconds()
            Task { @MainActor in if n > 50 { self.show(.capture, Words.captureStuck) } }
        }
    }
    private func reportLastCrash() {
        // Kept with the data, not the settings, and written before the card appears: each crash is mentioned once, ever.
        let note = folder.appendingPathComponent("last-crash.txt")
        guard let r = PanicReport.latest(), (try? String(contentsOf: note, encoding: .utf8)) != r.file,
              (try? r.file.write(to: note, atomically: true, encoding: .utf8)) != nil else { return }
        if Date().timeIntervalSince(r.date) < 86_400 { show(.crash(r), Words.crashed(r, before: recorder?.before(Recorder.bootTime()))) }
    }
    private func withUsage(cpu: Bool, _ then: @escaping @MainActor ([Usage]) -> Void) {
        work.async { let u = Processes.usage(Processes.snapshot(cpu: cpu)); Task { @MainActor in then(u) } }
    }
    private func refreshUsage() {
        guard !busy, !demo, Date().timeIntervalSince(lastUsage) > 3.5 else { return }
        busy = true; lastUsage = Date()
        let s = sensors, keep = Set(Prefs.protected), held = paused
        work.async {
            let all = Processes.snapshot(cpu: true), l = Loads.list(all, gpu: s.gpuShare, protected: keep, paused: held), u = Processes.usage(all)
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
