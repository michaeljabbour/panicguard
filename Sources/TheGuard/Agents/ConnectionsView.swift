import SwiftUI
import TheGuardCore

struct MCPProfile: Decodable, Identifiable {
    let name, status: String
    var scope: String?
    var id: String { name }
}

struct ConnectionsView: View {
    @ObservedObject var watch: Watch
    @ObservedObject private var setup = MCPSetup.shared
    @ObservedObject private var reports = SessionSetup.shared
    @AppStorage("turnOrder") private var order = "bid"
    @State private var sessions: [MCPConnection] = []
    @Environment(\.palette) private var p

    private var profiles: [MCPProfile] {
        if !watch.demo { return setup.profiles }
        return ["Claude Code", "Codex", "Amplifier", "Gemini CLI", "Cursor"].map {
            MCPProfile(name: $0, status: "Registered", scope: $0 == "Cursor" ? "Full tools" : "Resources")
        } + [.init(name: "OpenCode", status: "Ready"), .init(name: "Copilot CLI", status: "Disabled")]
    }

    var body: some View {
        let live = watch.demo ? MCPConnection.sample : sessions
        let known = Dictionary(uniqueKeysWithValues: profiles.map { ($0.name, $0) })
        let names = Set(known.keys).union(live.map(\.name)).sorted { a, b in
            let first = live.contains { $0.name == a }, second = live.contains { $0.name == b }
            return first == second ? a < b : first
        }
        let count = profiles.filter { $0.status == "Registered" }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("Session reports").partHeading()
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reports.message.isEmpty ? "Shows each session\u{2019}s folder, state, context and limits." : reports.message)
                        Text("After connecting, review the hooks in Claude Code or Codex and start a new session.").foregroundStyle(p.quiet)
                    }
                    Spacer(); SessionControls()
                }
                Link("How session reports work", destination: Updates.home.appendingPathComponent("blob/main/docs/HEALTH.md"))
                Divider()
                Text("MCP connections").partHeading()
                HStack(spacing: 14) {
                    Label("\(live.count) live", systemImage: "point.3.connected.trianglepath.dotted")
                    Text("\(count) registered")
                    Text(!watch.agents.sharing ? "Sharing off" : watch.demo || order == "bid" ? "Highest bid" : "First to ask").foregroundStyle(p.quiet)
                    Spacer()
                    Button("Refresh") { setup.run(.inventory) }.buttonStyle(PillButton()).disabled(setup.busy || !MCPSetup.available)
                    MCPControls(setup: setup, sharing: watch.agents.sharing)
                }.font(.system(size: 16, weight: .medium))
                if !watch.demo {
                    if !MCPSetup.available { Text("Open the installed Mac app to inspect client profiles.") }
                    else if setup.busy { Text("Checking profiles…") }
                    else if !setup.inventoryError.isEmpty { Text(setup.inventoryError) }
                    else if profiles.isEmpty { Text("No supported profiles found. Set up a client, then refresh.") }
                }
                if !names.isEmpty {
                    VStack(spacing: 0) {
                        columns("Client", "Profile", "Configured tools", "Live sessions")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(p.quiet).padding(.bottom, 6)
                        ForEach(names, id: \.self) { name in
                            let active = live.filter { $0.name == name }
                            let profile = known[name]
                            Divider()
                            columns(name, profile?.status ?? "—", profile?.scope ?? "—", Self.description(active), active: !active.isEmpty)
                                .font(.system(size: 14)).accessibilityElement(children: .combine)
                        }
                    }.padding(.horizontal, 18).padding(.vertical, 10).background(p.deep, in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Registered profiles point to this app. Reload the client and approve tools if asked. Live sessions report their own name. A dash under Live sessions means none observed.")
                    Text("Resources includes claims, bids, renewals and releases when sharing is on. Full tools adds Mac readings, history, feedback and pause or resume requests.")
                    Text("Context and progress come from separate session reports.")
                }.font(.system(size: 13)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 40).padding(.vertical, 20)
        }.task {
            guard !watch.demo else { return }
            setup.run(.inventory)
            while !Task.isCancelled {
                sessions = await Task.detached(priority: .utility) { MCPConnection.live() }.value
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    static func description(_ sessions: [MCPConnection]) -> String {
        guard !sessions.isEmpty else { return "—" }
        let groups = Dictionary(grouping: sessions, by: \.scope)
        return groups.keys.sorted().map { "\(groups[$0]!.count) × \($0)" }.joined(separator: " · ")
    }

    private func columns(_ name: String, _ status: String, _ scope: String, _ live: String, active: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text(name).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
            Text(status).frame(width: 134, alignment: .leading)
            Text(scope).frame(width: 144, alignment: .leading)
            HStack(spacing: 7) {
                if active { Circle().fill(p.strong).frame(width: 7, height: 7) }
                Text(live).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }.frame(width: 230, alignment: .leading)
        }.padding(.vertical, 10)
    }
}

extension MCPConnection {
    static let sample = ["Claude Code", "Codex", "Codex"].map { MCPConnection(name: $0, scope: "Resources") }
}
