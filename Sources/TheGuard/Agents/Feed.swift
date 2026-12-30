import AppKit
import Combine
import SwiftUI
import TheGuardCore

/// What the agent sessions last reported, read once for every view that shows it. Quick while someone is looking, and a glance every ten seconds otherwise, for the mark in the menu bar.
@MainActor final class Feed: ObservableObject {
    @Published private(set) var rows: [HealthRow] = []
    @Published private(set) var live: [MCPConnection] = []
    /// What the providers last said about the subscriptions, whichever client asked.
    @Published private(set) var budgets: [Allowance] = []
    @Published private(set) var now = Int(Date().timeIntervalSince1970)
    private var timer: Timer?, last = Date.distantPast, reading = false
    var watched: () -> Bool = { false }

    /// For demos and pictures. Nothing is read.
    func pretend(_ r: [HealthRow], live l: [MCPConnection] = []) { rows = r; live = l; now = Int(Date().timeIntervalSince1970) }
    func follow(_ r: Resources) { r.$rows.removeDuplicates().assign(to: &$budgets) }
    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }; t.tolerance = 1
        RunLoop.main.add(t, forMode: .common); timer = t; read()
    }
    func stop() { timer?.invalidate(); timer = nil }
    private func tick() { if watched() || Date().timeIntervalSince(last) >= 9 { read() } }
    func read() {
        guard timer != nil, !reading else { return }; reading = true; last = Date(); let look = watched()
        Task {
            let (r, l) = await Task.detached(priority: .utility) { (HealthRow.read(), look ? MCPConnection.live() : nil) }.value
            reading = false; if r != rows { rows = r }; if let l, l != live { live = l }
            let t = Int(Date().timeIntervalSince1970); if look || !rows.isEmpty || !budgets.isEmpty { now = t }
        }
    }

    // MARK: what it adds up to

    /// Everything heard from in the last day, whoever needs something first.
    var sessions: [HealthRow] { PressureMenu.sorted(rows.filter { $0.seen > now - 86_400 && $0.state != "online" }, now: now) }
    /// The ones still going, for the lists.
    var active: [HealthRow] { sessions.filter { let s = $0.status(now); return s != "Finished" && !s.hasPrefix("Stale") } }
    var needs: [AgentNeed] { AgentNeed.queue(sessions.compactMap { $0.need(now) }.filter(\.calls)) }
    var limits: [PlanLimit] { PlanLimit.latest(budgets.compactMap(PlanLimit.init), now: now) }
    var fullest: (row: HealthRow, value: Double)? { sessions.compactMap { r in r.context(now).map { (r, $0) } }.max { $0.1 < $1.1 } }
    var providers: [ProviderState] { ProviderState.of(rows.map { .init(source: $0.source, state: $0.state, seen: $0.seen) }, now: now) }
    /// The sessions whose program is known, for tracing what they started.
    var roots: [(pid: Int32, name: String, by: Int)] { sessions.compactMap { r in r.program.map { ($0, r.name, r.told) } } }
}

extension HealthRow {
    static let agents: Set<String> = ["Claude", "Codex", "Amplifier", "Generic"]
    /// "theguard · Claude", or the model or a short code when no folder was reported.
    var name: String { Insight.folder(folder).map { "\($0) · \(source)" } ?? "\(source) · \(model ?? String(id.prefix(6)))" }
    var program: Int32? { pid.flatMap { Int32(exactly: $0) }.flatMap { $0 > 1 ? $0 : nil } }
    /// When it said which program that is. Telemetry keeps `seen` fresh without saying it again.
    var told: Int { min(seen, pid_seen ?? seen) }
    func need(_ now: Int) -> AgentNeed? {
        guard Self.agents.contains(source) else { return nil }
        let s = status(now), kind: AgentNeed.Kind
        switch s { case "Needs approval": kind = .approval; case "Rate limited": kind = .limited; case "Repeated failures or retries": kind = .failures; case let x where x.hasPrefix("Possible stall"): kind = .stall; default: return nil }
        return AgentNeed(id: id, name: name, kind: kind, since: kind == .stall ? progress : since ?? progress, pid: program)
    }
}

/// Brings the app a session runs in to the front. macOS gives no way to choose the exact tab without asking for more rights, so it stops at the app.
@MainActor enum SessionDoor {
    static func open(_ n: AgentNeed, _ w: Watch) {
        guard !w.demo, let pid = n.pid, let by = w.feed.rows.first(where: { $0.id == n.id })?.told else { return w.openAgents(.health) }
        Task {
            let owner = await Task.detached(priority: .userInitiated) { () -> Int32? in
                let all = Processes.snapshot(cpu: false); guard let p = all[pid], p.began(by: by) else { return nil }
                let o = Processes.owner(p, all); return Processes.bundle(o.path) == nil ? nil : o.pid
            }.value
            if let owner, let app = NSRunningApplication(processIdentifier: owner), app.activationPolicy != .prohibited { NSApp.yieldActivation(to: app); app.activate() } else { w.openAgents(.health) }
        }
    }
    static let hint = "Brings its app to the front. You choose the tab."
}

// MARK: the parts every surface shares

/// One measure of how full something is. Neutral until it matters, and a mark for how much of its time has gone.
struct Meter: View {
    let title: String, value: Double, caption: String
    var note = "", tick: Double?, ahead = false
    @Environment(\.palette) private var p
    var body: some View {
        let level: Rag = ContextBar.level(value) == .green && ahead ? .amber : ContextBar.level(value), color = p.color(level)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).lineLimit(1).truncationMode(.middle); Spacer(minLength: 4)
                if level != .green { Image(systemName: level.symbol).font(.system(size: 7)).foregroundStyle(color) }
                Text(caption).monospacedDigit().foregroundStyle(level == .green ? p.ink : color).lineLimit(1).fixedSize()
            }
            GeometryReader { g in
                Capsule().fill(p.wash).overlay(alignment: .leading) { Capsule().fill(color).frame(width: max(5, g.size.width * min(100, max(0, value)) / 100)) }
                if let tick { Rectangle().fill(p.ink).frame(width: 1.5, height: 11).offset(x: min(g.size.width - 1.5, g.size.width * tick), y: -3) }
            }.frame(height: 5)
            if !note.isEmpty { Text(note).font(.system(size: 11.5)).foregroundStyle(p.quiet).lineLimit(1).minimumScaleFactor(0.85) }
        }.font(.system(size: 12.5)).accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(caption + (note.isEmpty ? "" : ". " + note))
    }
}
struct LimitMeter: View {
    let limit: PlanLimit, now: Int
    var short = false
    var body: some View {
        Meter(title: short ? limit.title : "\(limit.source) · \(limit.title)", value: limit.used, caption: "\(Int(limit.used))% used", note: limit.words(now), tick: limit.elapsed(now), ahead: limit.ahead(now))
            .help("The mark shows how much of this limit\u{2019}s time has gone.")
    }
}
/// Every limit that was reported, or why there is none.
struct Subscription: View {
    @ObservedObject var feed: Feed
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let l = feed.limits, spent = feed.budgets.filter { $0.remaining == nil && ($0.spent ?? $0.amount) != nil && $0.current(feed.now) }
            if l.isEmpty && spent.isEmpty { Text("No limit reported. Connect a source in Agents, under Setup.").font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
            ForEach(l) { LimitMeter(limit: $0, now: feed.now) }
            ForEach(spent) { a in
                HStack { Text(a.owner).lineLimit(1); Spacer(minLength: 4); Text(a.spent.map { String(format: "%.1f credits used", $0) } ?? String(format: "%.1f left", a.amount ?? 0)).foregroundStyle(p.quiet).monospacedDigit() }
                    .font(.system(size: 12.5)).accessibilityElement(children: .combine)
            }
        }
    }
}
/// An agent that waits, what for, and the way to it.
struct NeedRow: View {
    let need: AgentNeed, now: Int, show: () -> Void
    var focused = false
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: need.kind == .approval ? "bubble.left.fill" : "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(p.heavy).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(need.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(need.words(now)).font(.system(size: 12)).foregroundStyle(p.quiet).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            Button("Show", action: show).buttonStyle(SoftButton(edge: true, height: 26, inset: 10)).fontWeight(.medium).help(SessionDoor.hint)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.ink, lineWidth: focused ? 2 : 0)).accessibilityLabel("Show \(need.name)").accessibilityHint(SessionDoor.hint)
        }.font(.system(size: 13)).frame(height: 38)
    }
}
extension Text { func partHeading() -> some View { font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) } }
