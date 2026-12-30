import SwiftUI
import TheGuardCore

struct PressureMenu: View {
    @ObservedObject var watch: Watch
    var wide = false
    @State private var rows: [HealthRow] = []
    @ObservedObject private var setup = MCPSetup.shared
    @State private var live: [MCPConnection] = []
    @State private var now = Int(Date().timeIntervalSince1970)
    @Environment(\.palette) private var p

    init(watch: Watch, wide: Bool = false) {
        self.watch = watch
        self.wide = wide
        if watch.demo && !watch.agents.turns.isEmpty {
            _rows = State(initialValue: Array(HealthRow.sample().prefix(2)))
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        HStack {
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Text(detail).foregroundStyle(p.quiet).monospacedDigit()
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 19, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(label).font(.system(size: 11)).foregroundStyle(p.quiet)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func usage(_ apps: [AppLoad]) -> some View {
        let mb = apps.reduce(0) { $0 + $1.memory_mb }
        let cpu = apps.reduce(0.0) { $0 + ($1.sampledCPU ?? Double($1.cpu_percent)) }
        let percent = cpu > 0 && cpu < 0.1 ? "<0.1%" : String(format: "%.1f%%", cpu)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                metric("AI memory", apps.isEmpty ? "—" : AgentWords.size(mb))
                metric("AI CPU", apps.isEmpty ? "—" : percent)
                metric("AI apps", String(apps.count))
            }.padding(12).background(p.wash, in: RoundedRectangle(cornerRadius: 10))
            if apps.isEmpty {
                Text("No recognized AI apps in this sample.").foregroundStyle(p.quiet)
            } else {
                HStack {
                    Text("By app")
                    Spacer()
                    Text("CPU")
                    Text("Memory").frame(width: 70, alignment: .trailing)
                }.font(.system(size: 11)).foregroundStyle(p.quiet)
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        AppPicture(path: app.bundlePath, size: 19)
                        Text(app.name).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(app.cpuLabel).foregroundStyle(p.quiet)
                        Text(AgentWords.size(app.memory_mb)).frame(width: 70, alignment: .trailing)
                    }.monospacedDigit().accessibilityElement(children: .combine)
                }
            }
        }.help("CPU is each app’s share of the whole Mac. Idle apps can still hold memory.")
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
                    Circle().fill(Color.teal).frame(width: 6, height: 6)
                    Text(name)
                    Spacer()
                    Text(ConnectionsView.summary(groups[name] ?? [])).foregroundStyle(p.quiet)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    private func reports(_ sessions: [HealthRow]) -> some View {
        let estimates = sessions.compactMap { $0.context(now) }
        let highlights = Self.highlights(sessions, now: now)
        let helpers = watch.remaining.filter { !watch.expectedHelpers.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            if let issue = watch.agents.signals.first { Text(issue.title).foregroundStyle(p.heavy) }
            if !helpers.isEmpty { heading("Helpers left running", String(helpers.count)) }
            if sessions.isEmpty {
                heading("Context", "No recent estimate")
                Text("A session needs to report its context usage.").font(.system(size: 12)).foregroundStyle(p.quiet)
            }
            ForEach(highlights) { row in
                VStack(alignment: .leading, spacing: 4) {
                    let status = row.status(now)
                    Text(row.source + " · " + (row.model ?? String(row.id.prefix(6)))).fontWeight(.medium)
                    if status != "Context reported" {
                        Text(status).foregroundStyle(status == "Needs approval" || status.hasPrefix("Possible") ? p.heavy : p.ink)
                    }
                    if estimates.count > 1, let value = row.context(now) { ContextBar(value: value, label: "Context") }
                    Text(row.detail(now)).font(.caption).foregroundStyle(p.quiet).lineLimit(2)
                }
            }
            if sessions.count > highlights.count {
                Text("\(sessions.count - highlights.count) more in Agents").font(.caption).foregroundStyle(p.quiet)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    /// A large backlog of finished sessions must not bury live connections.
    static func highlights(_ rows: [HealthRow], now: Int) -> [HealthRow] {
        func priority(_ row: HealthRow) -> Int {
            let state = row.status(now)
            if state == "Needs approval" { return 0 }
            if state.hasPrefix("Possible") || state == "Repeated failures or retries" || state == "Rate limited" { return 1 }
            if state == "Finished" || state.hasPrefix("Stale") { return 3 }
            return 2
        }
        return Array(rows.sorted {
            let a = priority($0), b = priority($1)
            return a == b ? $0.seen > $1.seen : a < b
        }.prefix(3))
    }

    var body: some View {
        let apps = watch.apps.filter { Privacy.isAI($0.name) }.sorted { $0.memory_mb > $1.memory_mb }
        let sessions = rows.filter { $0.seen > now - 86400 && $0.state != "online" }
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 6) {
                    metric("Memory", "\(watch.reading.usedPercent)%")
                    metric("CPU", "\(Int(watch.reading.cpu))%")
                    metric("GPU", "\(Int(watch.reading.gpu))%")
                    metric("Heat", ["Cool", "Warm", "Hot", "Critical"][min(3,max(0,watch.reading.heat))])
                }
                Divider()
                LaunchWarnings(resources: watch.resources, compact: true)
                BudgetView(resources: watch.resources, now: now, compact: true, demo: watch.demo)
                Divider()
                if !sessions.isEmpty { ContextMeter(rows: sessions, now: now) }
                if let urgent = Self.highlights(sessions, now: now).first {
                    let state = urgent.status(now)
                    if state.hasPrefix("Possible") || state == "Rate limited" || state.hasPrefix("Repeated") || state == "Needs approval" {
                        Text(urgent.source + " · " + state).foregroundStyle(p.heavy)
                    }
                }
                connections(watch.demo ? MCPConnection.sample : live)
                Divider()
                turns
                Divider()
                usage(apps)
                Divider()
                reports(sessions)
            }.padding(.vertical, 14)
        }.font(.system(size: 13)).frame(height: wide ? nil : 318).task {
            guard !watch.demo else { return }
            if setup.profiles.isEmpty { setup.run(.inventory) }
            while !Task.isCancelled {
                (rows, live) = await Task.detached(priority: .utility) { (HealthRow.read(), MCPConnection.live()) }.value
                now = Int(Date().timeIntervalSince1970)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
