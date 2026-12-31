import SwiftUI
import TheGuardCore

struct MCPProfile: Decodable, Identifiable {
    let name, status: String
    var scope: String?
    var managed: Bool?
    var guidance: String?
    var customStatus: Bool?
    var id: String { name }
    var canAdd: Bool { status == "Ready" }
    var canRemove: Bool { managed == true }
    static let sample: [MCPProfile] = ["Claude Code", "Codex", "Amplifier", "Gemini CLI", "Cursor"].map {
            MCPProfile(name: $0, status: "Registered", scope: $0 == "Cursor" ? "Full tools" : "Resources", managed: $0 != "Cursor")
    } + [.init(name: "Antigravity", status: "Ready", guidance: "Missing"), .init(name: "OpenCode", status: "Ready"), .init(name: "Copilot CLI", status: "Disabled")]
}

/// Asked once, for people who had TheGuard before it connected tools at the start. Whatever the answer, it isn't asked again.
struct ToolOffer: View {
    let watch: Watch
    var small = false
    @ObservedObject private var setup = MCPSetup.shared
    @AppStorage("toolsOffered") private var offered = false
    @AppStorage("agentsShare") private var share = true
    @Environment(\.palette) private var p
    var body: some View {
        let new = (watch.demo ? MCPProfile.sample : setup.profiles).filter(\.canAdd).map(\.name)
        if !offered, share, !setup.busy, !new.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Connect \(Words.list(new)) to TheGuard?").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                if !small { Text("They can then ask for memory and take turns. TheGuard adds one entry to each tool\u{2019}s own settings file. They can\u{2019}t see your history, and you can disconnect them here.").font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Button(small ? "Review AI tools" : "Connect") { if small { watch.openTools() } else { answer(true) } }.buttonStyle(PillButton(prominent: true)).accessibilityIdentifier("console.offer.yes")
                    Button("No thanks") { answer(false) }.buttonStyle(PillButton()).accessibilityIdentifier("console.offer.no")
                }
            }.accessibilityElement(children: .contain)
        }
    }
    private func answer(_ yes: Bool) { guard !watch.demo else { return }; offered = true; if yes { setup.run(.register) } }
}

struct ConnectionsView: View {
    var stacked = false
    @ObservedObject var watch: Watch
    @ObservedObject private var setup = MCPSetup.shared
    @ObservedObject private var hooks = SessionSetup.shared
    @State private var sessions: [MCPConnection] = []
    @State private var client: MCPProfile?
    @State private var notice = false
    @Environment(\.palette) private var p

    private var profiles: [MCPProfile] {
        if !watch.demo { return setup.profiles }
        return MCPProfile.sample
    }

    var body: some View {
        let live = watch.demo ? MCPConnection.sample : sessions
        let count = profiles.filter { $0.status == "Registered" }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Label("\(live.count) live", systemImage: "point.3.connected.trianglepath.dotted")
                    Text("\(count) registered").foregroundStyle(p.quiet)
                    Spacer()
                    Button(setup.busy ? "Checking…" : "Refresh") { inspect() }
                        .buttonStyle(PillButton()).disabled(setup.busy || hooks.busy || watch.demo || !MCPSetup.available)
                    MCPControls(setup: setup, sharing: watch.agents.sharing).disabled(watch.demo)
                }.font(.system(size: 15, weight: .medium))
                ToolOffer(watch: watch)
                if !watch.agents.sharing {
                    HStack {
                        Text("Sharing is off. Turn it on to accept agent requests.")
                        Spacer()
                        Button("Review sharing") { watch.openAgentSettings() }.buttonStyle(PillButton())
                    }
                }
                let columns = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                columns {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Agent apps").font(.headline).accessibilityAddTraits(.isHeader)
                        Text("Coordinate memory and bids over MCP.").foregroundStyle(p.quiet)
                        if !watch.demo {
                            if !MCPSetup.available { Text("Open the installed app to connect agents.") }
                            else if !setup.inventoryError.isEmpty { Text(setup.inventoryError) }
                            else if profiles.isEmpty && !setup.busy { Text("Open your agent once, then refresh to find its profile.") }
                            if notice && !setup.busy { Text(setup.report).font(.callout).fixedSize(horizontal: false, vertical: true) }
                        }
                        clients(live)
                        Text("Reload the app after connecting and approve its tools if asked. Only live sessions have completed the handshake.")
                            .font(.caption).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    SourceList(resources: watch.resources, demo: watch.demo)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                AdviceSettings(demo: watch.demo)
            }.padding(.horizontal, 28).padding(.vertical, 16)
        }.task {
            guard !watch.demo else { return }
            inspect()
            while !Task.isCancelled {
                sessions = await Task.detached(priority: .utility) { MCPConnection.live() }.value
                try? await Task.sleep(for: .seconds(3))
            }
        }.sheet(item: $client) { profile in
            ClientPermission(profile: profile, sharing: watch.agents.sharing) { action in
                notice = true
                setup.run(action, client: profile.name)
            }.finished()
        }
    }

    private func inspect() {
        notice = false
        setup.run(.inventory)
        hooks.inspect()
    }

    private func clients(_ live: [MCPConnection]) -> some View {
        let known = Dictionary(uniqueKeysWithValues: profiles.map { ($0.name, $0) })
        let names = Set(known.keys).union(live.map(\.name)).sorted { a, b in
            func priority(_ name: String) -> Int {
                if live.contains(where: { $0.name == name }) { return 0 }
                return known[name]?.canAdd == true ? 1 : 2
            }
            return (priority(a), a) < (priority(b), b)
        }
        return VStack(spacing: 0) {
            ForEach(names, id: \.self) { name in
                let active = live.filter { $0.name == name }
                let profile = known[name]
                let status = profile?.status ?? "No profile"
                let detail = active.isEmpty ? (profile?.scope ?? (status == "Ready" ? "Resource access" : "Review in app")) : Self.summary(active)
                if name != names.first { Divider() }
                ConnectionLine(name: name, icon: "point.3.connected.trianglepath.dotted",
                               detail: status + " · " + detail, live: !active.isEmpty) {
                    if let profile {
                        Button(profile.canAdd ? "Connect" : "Manage") { client = profile }
                            .buttonStyle(PillButton(prominent: profile.canAdd))
                            .disabled(watch.demo || setup.busy || !MCPSetup.available)
                            .accessibilityLabel((profile.canAdd ? "Connect " : "Manage ") + name + " MCP")
                    }
                }
            }
        }.padding(.horizontal, 14).background(p.deep, in: RoundedRectangle(cornerRadius: 12))
    }

    static func summary(_ sessions: [MCPConnection]) -> String {
        let best = ["Coordinating","Participating","Connected"].first { label in sessions.contains { $0.phase == label } }
        return best.map { $0 + " · " + description(sessions) } ?? "—"
    }

    static func description(_ sessions: [MCPConnection]) -> String {
        guard !sessions.isEmpty else { return "—" }
        let groups = Dictionary(grouping: sessions, by: \.scope)
        return groups.keys.sorted().map { "\(groups[$0]!.count) × \($0)" }.joined(separator: " · ")
    }
}

struct ConnectionLine<Actions: View>: View {
    let name, icon, detail: String
    let live: Bool
    @ViewBuilder var actions: () -> Actions
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 24)
                .foregroundStyle(live ? p.strong : p.quiet).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 14, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            actions().fixedSize()
        }.padding(.vertical, 9)
    }
}

struct ClientPermission: View {
    let profile: MCPProfile
    let sharing: Bool
    let perform: (MCPSetup.Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rule = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text((profile.canAdd ? "Connect " : "Manage ") + profile.name).font(.title2)
            if profile.canAdd || profile.canRemove {
                Label("Claim memory, bid for a turn, renew and release", systemImage: "memorychip")
                Label("Local access only. No app controls or history.", systemImage: "lock")
                Text("TheGuard edits only this client’s profile. Reload the client to apply changes and review any approval prompt.")
                if !sharing { Text("Sharing is off. Review AI agents in Settings to enable resource requests.") }
                if profile.guidance == "Missing" && sharing {
                    Toggle("Add a global rule to ask before heavy work", isOn: $rule)
                } else if profile.guidance == "Installed" {
                    Text("Disconnecting also removes the unchanged Antigravity rule.")
                } else if profile.guidance == "Custom" { Text("Your custom rule will stay in place.") }
            } else {
                Text(profile.status + " · " + (profile.scope ?? "Check this profile in the client."))
                Text("This entry can’t be managed here. Review theguard in the app’s MCP settings. Custom entries and approvals are preserved.")
                if profile.scope == "Full tools" { Text("Full tools also includes Mac readings, history, feedback and requests to pause or resume apps.") }
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if profile.canRemove {
                    Button("Disconnect", role: .destructive) { perform(.remove); dismiss() }
                }
                if profile.canAdd || (profile.canRemove && profile.guidance == "Missing" && rule) {
                    Button(profile.canAdd ? "Allow access" : "Add rule") {
                        perform(profile.guidance == "Missing" && rule ? .withRule : .register)
                        dismiss()
                    }.buttonStyle(PillButton(prominent: true)).disabled(!sharing)
                }
            }.buttonStyle(PillButton())
        }.fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 438)
    }
}

extension MCPConnection {
    static let sample = ["Claude Code", "Codex", "Codex"].map {
        MCPConnection(name: $0, scope: "Resources", phase: $0 == "Codex" ? "Coordinating" : "Participating")
    }
}
