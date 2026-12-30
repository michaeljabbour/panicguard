import Foundation

/// Between the rules and the computer: works out who is asking, measures, freezes, lets go, and writes down. The app and the drill use the same one.
/// Not safe to use from two threads at once. `prepare` is the exception, because it only asks the system.
public final class Desk {
    public let families = Families(), agents: Agents, seal: Seal
    private let pauser: () -> Pauser?, shield: () -> Set<String>, inUse: () -> Set<Int32>
    private var holds: [UUID: UInt64] = [:], apps: [UUID: (key: UInt64, who: String)] = [:], resumed: [(who: String, app: String, at: Int)] = []
    /// Something was paused or let go, so whoever shows it should look again.
    public var capacity: Capacity?
    public var adjustBids = false
    public var startupWarnings: Set<String> = []
    public var moved: () -> Void = {}
    /// The person should hear this. With what was paused, if anything was.
    public var tell: (String, String, PausedApp?) -> Void = { _, _, _ in }
    public var wrote: (AgentDecision) -> Void = { _ in }

    public init(agents: Agents, seal: Seal, pauser: @escaping () -> Pauser?, shield: @escaping () -> Set<String> = { [] }, inUse: @escaping () -> Set<Int32> = { [] }) {
        self.agents = agents; self.seal = seal; self.pauser = pauser; self.shield = shield; self.inUse = inUse; agents.rubric = seal.rubric
    }
    /// Seconds that stop while the Mac sleeps, so nobody is late for having slept.
    public static func uptime() -> Int { Int(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000_000) }

    // MARK: an agent asks

    public struct Caller: Sendable { public var agent: AgentID, families: [UInt64: Family], usedMB: Int?, session: Int32 = 0 }
    /// Who is asking, and how things stand. Call it off the main thread.
    public static let verbs: Set<String> = ["hello", "claim", "renew", "release", "turns"]
    public static func prepare(_ q: Line.Request, pid: Int32, _ f: Families) -> Caller? {
        guard let a = f.agent(of: pid, connects: q.verb == "hello", q.verb == "turns" ? .looks : .takesPart) else { return nil }
        return Caller(agent: a, families: q.verb == "claim" ? f.sample() : [:], usedMB: q.verb == "claim" ? Families.usedMB() : nil, session: q.session == true ? pid : 0)
    }
    public func answer(_ q: Line.Request, _ c: Caller, now: Int) -> Reply {
        var r: TurnReply?
        switch q.verb {
        case "hello": agents.meet(c.agent)
        case "claim":
            if !c.families.isEmpty { agents.look(c.families, .init(usedMB: c.usedMB, short: agents.world?.short ?? false, freeMB: agents.world?.freeMB ?? 0)) }
            if q.mb ?? 0 <= 0, q.uses?.isEmpty != false, let f = q.files, !f.isEmpty {        // files alone spend nothing
                if q.preview == true { r = TurnReply("preview", "No reservation. Claim without preview to say you are on these files."); break }
                r = agents.mark(c.agent, f, session: c.session, now: now); break
            }
            guard let mb = q.mb, mb > 0 else { return Reply(false, "invalid", "Say how much memory you need, in MB. Only a claim on files alone can leave it out.") }
            let advice = q.provider.flatMap { capacity?.advice(provider: $0, slot: q.slot ?? "default", bucket: q.bucket,
                bid: q.bid ?? 0, now: Int(Date().timeIntervalSince1970)) }
            let warning = q.uses?.contains { startupWarnings.contains($0.lowercased()) } == true ?
                "Repeated startup failures for a requested tool. Check compatibility before retrying." : nil
            let bid = adjustBids ? advice?.suggested_bid ?? q.bid ?? 0 : q.bid ?? 0
            if q.preview == true || (adjustBids && advice?.status == "defer") {
                let preview = q.preview == true
                var result = TurnReply(preview ? "preview" : "defer", preview ? "No reservation. Claim without preview to request a turn." : "No reservation. Wait for fresh quota before retrying.")
                result.most_mb = agents.spareMB
                result.advice = advice
                result.compatibility = warning
                var reply = Reply(true, result.answer, result.message)
                reply.turn = result
                return reply
            }
            r = agents.claim(c.agent, ClaimAsk(mb: mb, leastMB: q.least_mb, minutes: q.minutes ?? 10, uses: q.uses ?? [], bid: bid, why: q.reason, files: q.files ?? [], session: c.session), now: now)
            r?.advice = advice
            r?.compatibility = warning
        case "renew", "release":
            guard let id = q.claim else { return Reply(false, "invalid", "Say which claim.") }
            r = q.verb == "renew" ? agents.renew(c.agent, id, why: q.reason, now: now) : agents.release(c.agent, id, now: now, outcome: q.outcome)
        case "turns": break
        default: return Reply(false, "invalid", "That isn't possible.")
        }
        perform(now)
        var out = Reply(true, r?.answer ?? "ok", r?.message ?? ""); out.turn = r
        if q.verb == "turns" { out.turns = agents.notes(for: c.agent.id); out.room_mb = agents.spareMB; out.kept_free_mb = agents.floorMB }
        return out
    }

    // MARK: every few seconds

    public func tick(_ now: Int, _ f: [UInt64: Family], usedMB: Int?, short: Bool, freeMB: Int) {
        agents.tick(now, f, .init(usedMB: usedMB, short: short, freeMB: freeMB)); last = f
        // Someone on hold can start more, even if there was nothing to freeze before. That is held too.
        for k in agents.known where agents.hold(of: k) != nil { freeze(k, again: true) }
        for (id, k) in holds where pauser()?.paused.contains(where: { $0.id == id }) != true { holds[id] = nil; if !holds.values.contains(k) { agents.ended(k) } }
        for (id, _) in apps where pauser()?.paused.contains(where: { $0.id == id }) != true { apps[id] = nil }
        perform(now); let m = agents.drainMinutes(); if !m.isEmpty { save { $0.add(m) } }
    }
    private var last: [UInt64: Family] = [:]
    /// Runs away from the main thread in the app. The drill waits for it.
    public var save: (@escaping (Seal) -> Void) -> Void = { _ in }

    public func perform(_ now: Int) {
        for d in agents.drain() {
            switch d {
            case .hold(let k, _): freeze(k)
            case .letGo(let k): letGo(k)
            case .returnApps(let k): giveBack(k)
            case .decided(let s): wrote(agents.decisions.first { $0.text == s } ?? AgentDecision(text: s))
            case .told(let t, let b): told(t, b)
            }
        }
        for d in agents.drain() { if case .told(let t, let b) = d { told(t, b) } else if case .decided(let s) = d { wrote(agents.decisions.first { $0.text == s } ?? AgentDecision(text: s)) } }      // what came of doing it
    }
    private func told(_ t: String, _ b: String) { let held = pauser()?.paused.filter { holds[$0.id] != nil } ?? []; tell(t, b, held.last { t.hasPrefix(agents.name(holds[$0.id]!) ?? "\u{0}") } ?? (t.hasPrefix("TheGuard") ? held.last : nil)) }
    /// An agent's own work, rather than an app.
    public func isWork(_ p: PausedApp) -> Bool { holds[p.id] != nil }

    /// Freezes what an agent started, as far as that is safe. Written down before anything stops, like every other pause.
    @discardableResult private func freeze(_ k: UInt64, again: Bool = false) -> PausedApp? {
        guard let p = pauser(), let by = agents.hold(of: k), let f = families.sample()[k] ?? last[k] else { return nil }
        // Only work that is worth stopping, unless a person asked. In an emergency even the app in front may be part of it.
        let asked = by == .person, spare = by == .emergency ? [] : f.around(inUse())
        let c = f.holdable(protected: shield(), excluding: p.pids.union(spare), all: asked)
        guard let c, asked || again || by == .emergency || c.0.memory >= UInt64(Agents.heavy) << 20 else { if !again { agents.held(k, nil, mb: 0) }; return nil }
        if again, let id = holds.first(where: { $0.value == k })?.key { guard p.extend(id, with: c.only) else { return nil }; moved(); return p.paused.first { $0.id == id } }
        guard let a = p.pause(c.0, askedBy: by == .emergency ? nil : by == .person ? "You" : "TheGuard", only: c.only) else { agents.held(k, nil, mb: 0); return nil }
        holds[a.id] = k; if let more = families.sample()[k]?.holdable(protected: shield(), excluding: p.pids.union(spare), all: asked) { p.extend(a.id, with: more.only) }       // whatever it started in the meantime
        agents.held(k, a.name, mb: Int(a.memory >> 20)); moved(); return p.paused.first { $0.id == a.id }
    }
    private func letGo(_ k: UInt64) { for (id, o) in holds where o == k { holds[id] = nil; if let a = pauser()?.paused.first(where: { $0.id == id }) { pauser()?.resume(a) } }; moved() }
    private func giveBack(_ k: UInt64) {
        for (id, o) in apps where o.key == k { apps[id] = nil; if agents.hold(of: k) != nil, let a = pauser()?.paused.first(where: { $0.id == id }), isOwn(a, k) { holds[id] = k; continue }        // its own work, and that is on hold
            if let a = pauser()?.paused.first(where: { $0.id == id }) { pauser()?.resume(a); moved(); agents.note("\(o.who) released its claim and let \(a.name) go.") } }
    }

    // MARK: an emergency

    /// Agents give way before apps do. Lowest bidder first, then everyone. Waits for no answer, starts no program, and writes only what every pause writes.
    /// Returns what it froze. Nothing means no agent has anything left to give, so the apps are next.
    public func emergency(_ now: Int, everyone: Bool = false) -> [PausedApp] {
        let more = agents.known.filter { agents.hold(of: $0) != nil }.compactMap { freeze($0, again: true) }; if !more.isEmpty { return more }      // on hold already, and still found something to run
        for _ in 0..<20 { let k = agents.emergency(now, everyone: everyone); if k.isEmpty { return [] }; let a = k.compactMap { freeze($0) }; if !a.isEmpty { return a } }      // someone with nothing to hold shouldn't cost any time
        return []
    }

    // MARK: agents and other people's apps

    /// Why this agent may not pause this app, or nothing if it may. `used` is when the person last had it in front.
    public func objection(_ a: AgentID, _ c: Candidate, secondsSinceUsed used: Int?, now: Int) -> Reply? {
        resumed.removeAll { now - $0.at >= 600 }
        if mine(a, c) { return nil }
        if resumed.contains(where: { $0.app == c.name && $0.who == a.name }) { agents.refusedPause(a, app: c.name, undoes: true, now: now); perform(now); return Reply(false, "refused", "The person resumed \(c.name) a few minutes ago. Leave it alone.") }
        if last.values.contains(where: { f in f.agent.id != a.id && f.kin.contains { c.pids.contains($0.pid) } }) { return Reply(false, "refused", "That is another agent’s work. Claim what you need instead.") }
        if let used, used < 600 { agents.refusedPause(a, app: c.name, undoes: false, now: now); perform(now); return Reply(false, "refused", used < 5 ? "The person is using \(c.name)." : "The person used \(c.name) in the last ten minutes.") }
        return nil
    }
    /// Its own work, which it may always hold.
    public func mine(_ a: AgentID, _ c: Candidate) -> Bool { let k = families.sample()[a.id]?.work.map(\.pid) ?? []; return !c.pids.isEmpty && Set(c.pids).isSubset(of: k) }
    public func paused(_ p: PausedApp, by a: AgentID, why: String, now: Int) { apps[p.id] = (a.id, a.name); agents.note("\(a.name) paused \(p.name)." + (why.isEmpty ? "" : " It said: “\(why)”")); perform(now) }
    public func resumed(_ p: PausedApp, by a: AgentID, now: Int) { apps[p.id] = nil; agents.note("\(a.name) let \(p.name) go."); perform(now) }
    /// It lets go by itself when its claim is over.
    public func hasClaim(_ a: AgentID) -> Bool { agents.notes(for: a.id).contains { $0.yours && $0.state == "running" } }
    public func own(_ p: PausedApp, by a: AgentID) { apps[p.id] = (a.id, a.name) }
    /// Only what it paused itself. While its work is on hold, its own work stays where it is.
    public func mayResume(_ p: PausedApp, _ a: AgentID) -> Bool { apps[p.id]?.key == a.id && (agents.hold(of: a.id) == nil || !isOwn(p, a.id)) }
    private func isOwn(_ p: PausedApp, _ k: UInt64) -> Bool { (families.sample()[k] ?? last[k])?.work.contains { p.members[$0.pid] == $0.start } ?? false }

    /// The person resumed something. If an agent paused it, that agent leaves it alone for ten minutes. If it was an agent's work, it carries on.
    public func personResumed(_ p: PausedApp, now: Int) {
        if let o = apps.removeValue(forKey: p.id) { resumed.append((o.who, p.name, now)) }
        if let k = holds.removeValue(forKey: p.id) { if agents.hold(of: k) == .rules { looked() }; agents.resumed(k, now: now); for (id, o) in holds where o == k { holds[id] = nil; if let a = pauser()?.paused.first(where: { $0.id == id }) { pauser()?.resume(a) } }; perform(now) }
    }
    /// The person let an agent's work go from the agents view, where there may be nothing frozen to click on.
    public func personResumed(_ k: UInt64, now: Int) {
        if let id = holds.first(where: { $0.value == k })?.key, let a = pauser()?.paused.first(where: { $0.id == id }) { personResumed(a, now: now); pauser()?.resume(a); moved(); return }
        if agents.hold(of: k) == .rules { looked() }; agents.resumed(k, now: now); perform(now)
    }
    /// The person has seen what was changed from outside, and it stands.
    public func looked() { seal.accept(); agents.rules(changed: []) }
    public func rulesChanged(now: Int) { agents.rules(changed: seal.changed); perform(now) }
    /// Everything it holds, let go. For quitting, and for when sharing is turned off.
    public func stop(now: Int) { agents.stop(); perform(now) }
}
