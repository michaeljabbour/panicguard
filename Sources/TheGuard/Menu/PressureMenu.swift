import SwiftUI
import TheGuardCore

/// The right side of the large menu: what is left of the subscription, every session's context, and what agents share.
struct PressureMenu: View {
    @ObservedObject var watch: Watch
    @ObservedObject var feed: Feed
    @ObservedObject private var setup = MCPSetup.shared
    @Environment(\.palette) private var p
    static let most = 4

    init(watch: Watch) { self.watch = watch; feed = watch.feed }

    private func heading(_ title: String, _ detail: String = "") -> some View {
        HStack {
            Text(title).partHeading()
            Spacer(minLength: 6)
            Text(detail).foregroundStyle(p.quiet).monospacedDigit()
        }
    }

    private var sessions: some View {
        let all = feed.active, shown = all.prefix(Self.most)
        return VStack(alignment: .leading, spacing: 12) {
            heading("Sessions", all.isEmpty ? "" : String(all.count))
            if all.isEmpty { Text("No session is reporting. Setup says how to connect one.").font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
            ForEach(shown) { SessionLine(row: $0, now: feed.now) }
            if all.count > shown.count { Text("\(all.count - shown.count) more in Agents").font(.system(size: 12)).foregroundStyle(p.quiet) }
        }
    }
    private var memory: some View {
        let ai = watch.apps.filter { Privacy.isAI($0.name) }, helpers = watch.remaining.filter { !watch.expectedHelpers.contains($0.id) }
        return VStack(alignment: .leading, spacing: 9) {
            heading("AI apps", ai.isEmpty ? "None" : "\(ai.count) · " + AgentWords.size(ai.reduce(0) { $0 + $1.memory_mb }))
            if let issue = watch.agents.signals.first { Text(issue.title).foregroundStyle(p.heavy).fixedSize(horizontal: false, vertical: true) }
            if !helpers.isEmpty { Text(helpers.count == 1 ? "1 helper is still running after its agent closed" : "\(helpers.count) helpers are still running after their agents closed").foregroundStyle(p.heavy).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var turns: some View {
        let state = watch.agents
        let room = !state.sharing ? "Sharing off" : state.keptFreeMB == 0 && state.roomMB == 0 ? "Measuring…" :
            state.roomMB < 256 ? "No new claims" : AgentWords.size(state.roomMB) + " available"
        return VStack(alignment: .leading, spacing: 9) {
            heading("Memory for agents", room)
            if !state.turns.isEmpty {
                ForEach(state.turns) { turn in
                    HStack {
                        Text(turn.agent).lineLimit(1)
                        Spacer()
                        Text(turn.state == .running ? "Running" : turn.state == .held ? "Held" : "Waiting").foregroundStyle(p.quiet)
                        Text(AgentWords.size(turn.mb)).monospacedDigit().frame(width: 64, alignment: .trailing)
                    }.accessibilityElement(children: .combine)
                }
            } else if state.sharing {
                Text("No active claims").foregroundStyle(p.quiet)
            }
        }.help(AgentWords.kept(state))
    }

    private func connections(_ bridges: [MCPConnection]) -> some View {
        let groups = Dictionary(grouping: bridges, by: \.name)
        return VStack(alignment: .leading, spacing: 9) {
            heading("MCP connections", bridges.isEmpty ? "None observed" : "\(bridges.count) live")
            if !watch.demo, groups["Antigravity"] == nil, let profile = setup.profiles.first(where: { $0.name == "Antigravity" && $0.status != "Registered" }) {
                Button("Antigravity · " + (profile.status == "Ready" ? "Review registration" : profile.status)) { watch.openAgents(.connections) }
                    .buttonStyle(PlainWords())
            }
            ForEach(groups.keys.sorted(), id: \.self) { name in
                HStack {
                    Circle().fill(p.strong).frame(width: 6, height: 6)
                    Text(name)
                    Spacer()
                    Text(ConnectionsView.summary(groups[name] ?? [])).foregroundStyle(p.quiet)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    /// A large backlog of finished sessions must not bury live connections.
    static func highlights(_ rows: [HealthRow], now: Int) -> [HealthRow] { Array(sorted(rows, now: now).prefix(3)) }
    static func sorted(_ rows: [HealthRow], now: Int) -> [HealthRow] {
        func priority(_ row: HealthRow) -> Int {
            let state = row.status(now)
            if state == "Needs approval" { return 0 }
            if state.hasPrefix("Possible") || state == "Repeated failures or retries" || state == "Rate limited" { return 1 }
            if state == "Finished" || state.hasPrefix("Stale") { return 3 }
            return 2
        }
        let ranked = rows.map { (row: $0, rank: priority($0)) }
        return ranked.sorted { a, b in a.rank != b.rank ? a.rank < b.rank : a.row.seen != b.row.seen ? a.row.seen > b.row.seen : a.row.id < b.row.id }.map(\.row)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                LaunchWarnings(resources: watch.resources, compact: true)
                VStack(alignment: .leading, spacing: 10) { heading("Subscription"); Subscription(feed: feed) }
                Divider()
                sessions
                Divider()
                turns
                Divider()
                memory
                Divider()
                connections(feed.live)
            }.padding(.vertical, 12)
        }.font(.system(size: 13)).scrollBounceBehavior(.basedOnSize)
            .task { if !watch.demo, setup.profiles.isEmpty { setup.run(.inventory) } }
    }
}

/// One session: where it works, how it is doing, and how full its context is.
struct SessionLine: View {
    let row: HealthRow, now: Int
    @Environment(\.palette) private var p
    var body: some View {
        let status = row.status(now), need = row.need(now)
        VStack(alignment: .leading, spacing: 3) {
            if let v = row.context(now) { Meter(title: row.name, value: v, caption: "\(Int(v))% used") } else { HStack { Text(row.name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 4); Text("Context not reported").foregroundStyle(p.quiet).fixedSize() }.font(.system(size: 12.5)) }
            if status != "Context reported" { Text(need.map { $0.words(now) } ?? status).font(.system(size: 12)).foregroundStyle(need?.calls == true ? p.heavy : p.quiet).lineLimit(1) }
        }.help(row.detail(now)).accessibilityElement(children: .combine)
    }
}
