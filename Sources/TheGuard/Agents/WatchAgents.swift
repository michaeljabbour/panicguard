import AppKit
import TheGuardCore

/// What the app keeps for agents taking turns. Built when it starts, and left out of demos.
@MainActor final class TurnTaking {
    let desk: Desk, ledger: Ledger
    var week = Trial(), pass = 0, lastUsed: [String: Date] = [:], watching: [NSObjectProtocol] = [], lookedAtRules = 0, was = true, front: String?, started = Started(); let since = Date()
    init(_ d: Desk, _ l: Ledger) { desk = d; ledger = l }
}

extension Prefs {
    /// The settings that loosen or tighten protection. A change to one of these from outside is worth saying. The colour of a window isn't.
    static let sealed = ["autoPause", "agentsShare", "agentsPause", "agentsAct", "welcomed", "keepFree", "turnOrder", "protected", "neverBid", "privacy", "captureCheck", "sounds"]
    static let totalMB = Int(ProcessInfo.processInfo.physicalMemory >> 20)
    static var floorMB: Int { Turns.floor(totalMB, percent: keepFree) }
    /// Without agents taking turns, warnings come when they always did.
    static var limits: Thresholds { agentsShare ? .keeping(floorMB, of: totalMB) : Thresholds() }
}

extension Watch {
    // MARK: starting and stopping

    func startTurns() {
        let work = work, folder = folder, seal = Seal(folder: folder, settings: { Seal.settings(Prefs.sealed) }), a = Agents(totalMB: Prefs.totalMB, floorMB: Prefs.floorMB)
        let d = Desk(agents: a, seal: seal, pauser: { [weak self] in MainActor.assumeIsolated { self?.pauser } }, shield: { Set(Prefs.protected) }, inUse: { MainActor.assumeIsolated { NSWorkspace.shared.frontmostApplication.map { [$0.processIdentifier] } ?? [] } })
        let l = Ledger(file: folder.appendingPathComponent("decisions.jsonl"), limitMB: 10), t = TurnTaking(d, l); turns = t
        a.recall(Array(l.read(AgentDecision.self, since: Date().addingTimeInterval(-3 * 86_400)).suffix(200))); t.week = seal.rubric.replay(seal.minutes)
        d.wrote = { x in work.async { l.add(x) } }; d.save = { f in work.async { f(seal) } }
        d.moved = { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }; self.paused = self.pauser?.paused ?? []; self.mark()
            self.alerts.removeAll { if case .agentPaused(let p) = $0.kind { return !self.paused.contains { $0.id == p.id } }; return false }
        } }
        d.tell = { [weak self] title, body, app in MainActor.assumeIsolated {
            guard let self else { return }; let m = Message(title, body)
            if let app { self.show(.agentPaused(app), m, icon: app.bundlePath) } else { self.show(a.known.isEmpty ? .warning : .critical, m) }
        } }
        // macOS posts this for our own changes only, before `set` returns. Anyone else's are found by looking.
        t.watching.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in seal.settingsAreOurs(); DispatchQueue.main.async { MainActor.assumeIsolated { self?.settingsChanged() } } })
        t.front = Self.outer(NSWorkspace.shared.frontmostApplication)
        t.watching.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak t] n in
            let p = Watch.outer(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            MainActor.assumeIsolated { guard let t else { return }; if let f = t.front { t.lastUsed[f] = Date() }; t.front = p; t.lastUsed = t.lastUsed.filter { Date().timeIntervalSince($0.value) < 700 } }
        })
        a.look([:], .init(usedMB: Families.usedMB()))       // so there is a true answer from the first moment
        settingsChanged()
        if Prefs.agentsShare, !seal.changed.isEmpty { d.rulesChanged(now: Desk.uptime()) }
        publish()
    }
    /// Simulator lives inside Xcode, and a browser's helpers inside the browser. All of them count as the outer app, here as everywhere else.
    nonisolated static func outer(_ a: NSRunningApplication?) -> String? { (a?.bundleURL?.path).map { Processes.bundle($0 + "/") ?? $0 } }
    func stopTurns() { guard let t = turns else { return }; for o in t.watching { NotificationCenter.default.removeObserver(o); NSWorkspace.shared.notificationCenter.removeObserver(o) }; t.watching = []; let s = t.desk.seal; work.sync { s.close() } }

    /// The person's choices, taken up at once.
    func settingsChanged() {
        guard let t = turns else { return }; let a = t.desk.agents, on = Prefs.agentsShare
        a.floorMB = Prefs.floorMB; a.byBid = Prefs.turnOrder == "bid"; a.neverBid = Set(Prefs.neverBid); policy.limits = Prefs.limits
        if on != a.sharing { if !on { t.desk.stop(now: Desk.uptime()) }; a.sharing = on }
        t.was = on; publish()
    }

    // MARK: looking

    func measured(_ r: Reading, _ f: [UInt64: Family], _ used: Int?) {
        guard let t = turns else { return }; let now = Desk.uptime(), a = t.desk.agents
        if !demo && folder == Place.folder {
            let isolated = ProcessInfo.processInfo.environment["THEGUARD_FOLDER"]?.hasPrefix("/") == true
            resources.tick(recorder: recorder, isolated: isolated ? folder.appendingPathComponent("health") : nil)
        }
        if now - t.lookedAtRules >= 5, t.was { t.lookedAtRules = now; checkRules() }
        guard a.sharing else { return }
        let short = r.pressure >= 2 || r.freePercent <= policy.limits.lowFree, free = Prefs.totalMB * r.freePercent / 100
        if f.isEmpty, a.known.isEmpty { a.look([:], .init(usedMB: used, short: short, freeMB: free)) }
        else { let g = gpuShare; t.desk.tick(now, f.mapValues { var x = $0; x.add(graphics: g); return x }, usedMB: used, short: short, freeMB: free) }
        boxes(t, f); publish()
    }
    /// What agents hold in containers they started. The engine is asked away from the main thread, and only while an agent has a claim or uses it.
    private func boxes(_ t: TurnTaking, _ f: [UInt64: Family]) {
        let now = Int(Date().timeIntervalSince1970), by = t.desk.agents.claiming
        t.started.saw(now, f.values.flatMap { x in x.work.filter { Started.isCommand($0.path) }.map { Started.Command(by: x.agent.id, id: $0.id) } })
        guard t.started.due(now, claims: !by.isEmpty) else { return }
        let kin = by.map { c in f[c.by].map { [$0.agent.pid] + $0.kin.map(\.pid) } ?? [] }, start = t.started
        DispatchQueue.global(qos: .utility).async {
            let home = NSHomeDirectory(); var c = by; for i in c.indices { c[i].folders = Set(kin[i].compactMap(Machine.folder)).filter { Started.tells($0, home: home) } }
            var s = start; let claims = c, v = ContainerEngine.made { s.whose($0, made: $1, places: $2, claims: claims, now: now) != nil }, done = s
            Task { @MainActor [weak self] in if let t = self?.turns { t.desk.agents.boxed = t.started.took(v, done) } }
        }
    }
    private func checkRules() {
        guard let t = turns else { return }; let seal = t.desk.seal
        work.async { let c = seal.check(); guard !c.found.isEmpty || c.again else { return }; Task { @MainActor in
            if !c.found.isEmpty { t.desk.rulesChanged(now: Desk.uptime()); self.settingsChanged() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.checkRules() } }      // one of our own may be half way through
        } }
    }
    func publish() { guard let t = turns else { return }; let s = t.desk.agents.state(week: t.week); if s != agents { agents = s } }

    // MARK: agents

    func turn(_ q: Line.Request, _ c: Desk.Caller) -> Reply { guard let t = turns else { return Reply(false, "not_running", "TheGuard is closing.") }; resources.configure(t.desk); let r = t.desk.answer(q, c, now: Desk.uptime()); if q.verb != "turns" { publish() }; return r }

    /// Agents give way before apps do. True if one just did, so the apps can wait a moment.
    func agentsGiveWay() -> Bool {
        guard let t = turns, t.desk.agents.sharing else { return false }
        let now = Desk.uptime(), a = t.desk.emergency(now, everyone: t.pass > 0); t.pass += 1; paused = pauser?.paused ?? []
        for p in a { show(.paused(p), Words.paused(p), saying: .agentsPaused) }
        t.desk.perform(now); publish(); return !a.isEmpty
    }
    /// How long ago the person had this in front, or something that is using the camera, microphone or screen for them. A program run in a terminal counts as the terminal.
    func sinceUsed(_ c: Candidate, _ all: ProcessTable) -> Int? {
        guard let t = turns else { return nil }; let b = c.bundlePath ?? all[c.mainPid].flatMap { Processes.bundle(Processes.owner($0, all).path) }
        if using.contains(where: { $0.app == c.name }) { return 0 }
        guard let b else { return nil }; if b == t.front { return 0 }
        return t.lastUsed[b].map { Int(Date().timeIntervalSince($0)) }
    }
    /// Before TheGuard started, nobody was looking. Until ten minutes have passed it can't say that an app wasn't used, so the person is asked.
    func cantTellIfUsed(_ c: Candidate, _ all: ProcessTable) -> Bool { !knowsUse && turns.map { Date().timeIntervalSince($0.since) < 600 } == true && sinceUsed(c, all) == nil }
    /// An agent paused something. The person hears about it at once, unless they were just asked.
    func agentPaused(_ p: PausedApp, by a: AgentID, _ reason: String) {
        guard let t = turns else { return }; t.desk.paused(p, by: a, why: reason, now: Desk.uptime()); publish(); guard Prefs.agentsPause == "tell" else { return }
        show(.agentPaused(p), Words.agentPaused(a.name, p.name, reason: reason), icon: p.bundlePath)
    }

    // MARK: the person's last word

    func act(_ a: AgentAct, on turn: AgentTurn) {
        guard let t = turns else { return }; let now = Desk.uptime(); t.desk.agents.act(a, on: turn.id, now: now)
        if a == .neverBid { Prefs.neverBid = t.desk.agents.neverBid.sorted() }; t.desk.perform(now); publish()
    }
    func resume(turn: AgentTurn) { guard let t = turns, let k = t.desk.agents.owner(of: turn.id) else { return }; t.desk.personResumed(k, now: Desk.uptime()); paused = pauser?.paused ?? []; publish() }
    /// "Worth telling me" and "Not worth it".
    func judged(_ s: SignalNote, worth: Bool) {
        guard let t = turns, let m = t.desk.agents.judged(s.id, worth: worth) else { return }; let seal = t.desk.seal
        if s.signal == "rules" { t.desk.looked(); t.desk.perform(Desk.uptime()); paused = pauser?.paused ?? [] }
        publish(); work.async { seal.add([m]); let w = seal.rubric.replay(seal.minutes); Task { @MainActor in t.week = w; self.publish() } }
    }
    /// Empty means it is in use now. Otherwise, why not.
    func propose(_ r: Rubric) -> [String] {
        guard let t = turns else { return ["TheGuard isn’t running."] }; let seal = t.desk.seal, no = seal.adopt(r); guard no.isEmpty else { return no }
        t.desk.agents.rubric = seal.rubric; t.week = seal.rubric.replay(seal.minutes); t.desk.agents.note("You changed the rubric. This is version \(seal.rubric.version)."); t.desk.perform(Desk.uptime()); publish(); return []
    }
    /// How a change would have done this week, without using it.
    func trial(_ r: Rubric) -> Trial { turns.map { r.replay($0.desk.seal.minutes) } ?? Trial() }
}
