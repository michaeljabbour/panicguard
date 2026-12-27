import AppKit
import PanicGuardCore

struct Event: Codable, Identifiable { var id = UUID(); var date = Date(); var text: String }

struct AlertItem: Identifiable {
    enum Kind { case warning, critical, paused(PausedApp), good, crash(PanicReport), capture }
    let id = UUID()
    var kind: Kind
    var message: Message
    var iconPath: String?
    var confirming = false
    /// Warnings tidy themselves away. Anything that needs a decision stays until it gets one.
    var fades: Bool { switch kind { case .warning, .good: return true; default: return false } }
    var tone: Tone { switch kind { case .critical, .paused: return .critical; case .good: return .resolved; default: return .notice } }
}

@MainActor final class Watch: ObservableObject {
    /// Only published while someone is looking. Redrawing a closed menu was most of what this app used to cost.
    @Published var reading = Reading(freePercent: 100)
    private var latest = Reading(freePercent: 100)
    @Published var level = Level.calm
    @Published var usage: [Usage] = []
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
    private let work = DispatchQueue(label: "panicguard.sensors", qos: .userInitiated)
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
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PanicGuard")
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
        captureTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkCapture() } }
        reportLastCrash()
    }
    /// For the fire drill: the real emergency path, but only ever allowed to touch one throwaway program.
    private var only: Int32?
    func drill(on pid: Int32) { only = pid; policy = Policy(); pauser = Pauser(file: FileManager.default.temporaryDirectory.appendingPathComponent("panicguard-drill.json")) }

    func stop() { pauser?.resumeAll(); timer?.cancel() }

    // MARK: reacting

    /// Every five seconds when all is well, every second when it isn't.
    private func pace() {
        let close = popoverOpen || level > .calm || latest.freePercent < policy.limits.forecastBelow, n = close ? 1 : 5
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
        if popoverOpen { reading = r }
        let l = policy.level(r); if l != level { level = l }
        record(r); pace()
        pauser?.prune(); if let p = pauser?.paused, p != paused { paused = p }
        if popoverOpen || level > .calm || r.freePercent < policy.limits.forecastBelow { refreshUsage() }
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
        withUsage(cpu: true) { u in
            self.busy = false; self.usage = u
            self.past.append((Date(), Dictionary(u.map { ($0.name, $0.memory) }, uniquingKeysWith: +)))
            self.past.removeAll { Date().timeIntervalSince($0.0) > 40 }
        }
    }
    private func grower(_ u: [Usage]) -> Usage? {
        guard let old = past.first?.1 else { return u.max { $0.memory < $1.memory } }
        func gain(_ x: Usage) -> Int64 { Int64(x.memory) - Int64(old[x.name] ?? 0) }
        return u.max { gain($0) < gain($1) }
    }
}
