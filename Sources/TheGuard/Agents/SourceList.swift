import SwiftUI
import UniformTypeIdentifiers
import TheGuardCore

enum SourceChoice: String, CaseIterable, Identifiable {
    case codex = "Codex", antigravity = "Antigravity", copilot = "Copilot", gemini = "Gemini"
    case claude = "Claude Code", context = "Codex sessions", ollama = "Ollama", llama = "llama.cpp"
    var id: String { rawValue }
    var key: String {
        switch self { case .claude: return "Claude"; case .context: return "Codex"; default: return rawValue }
    }
    var hook: Bool { self == .claude || self == .context }
    var local: Bool { self == .ollama || self == .llama }
    var cli: String? {
        switch self { case .codex: return "codex"; case .antigravity: return "agy"; case .copilot: return "gh"; default: return nil }
    }
    var purpose: String {
        switch self {
        case .codex: return "Subscription limits and resets"
        case .antigravity: return "Shared model allowances"
        case .copilot: return "Monthly allowance and reset"
        case .gemini: return "Quota report · JSON file"
        case .claude: return "Context, activity and available limits"
        case .context: return "Context and activity"
        case .ollama: return "Loaded models · localhost 11434"
        case .llama: return "Model activity · localhost 8080"
        }
    }
    /// What is missing, in words that don't assume anyone knows the command.
    var needs: String {
        switch self {
        case .codex: return "Install Codex’s command, codex, and sign in"
        case .antigravity: return "Install Antigravity’s command, agy. It uses the app’s sign-in"
        case .copilot: return "Install GitHub’s command, gh, and sign in"
        default: return purpose
        }
    }
    /// The maker's own instructions for it.
    var guide: URL? {
        switch self {
        case .codex: return URL(string: "https://developers.openai.com/codex/cli")
        case .antigravity: return URL(string: "https://antigravity.google/docs/getting-started?tab=cli#setup")
        case .copilot: return URL(string: "https://cli.github.com")
        default: return nil
        }
    }
    var icon: String { hook ? "waveform" : local ? "desktopcomputer" : self == .gemini ? "doc" : "gauge.with.dots.needle.50percent" }
    func installed(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let cli else { return true }
        return [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".gemini/bin"), home.appendingPathComponent(".antigravity/bin"),
                URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")].contains {
            FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent(cli).path)
        }
    }
}

struct SourceList: View {
    @ObservedObject var resources: Resources
    let demo: Bool
    @ObservedObject private var hooks = SessionSetup.shared
    @Environment(\.palette) private var p
    @State private var selection: SourceChoice?
    @State private var ready = Set<SourceChoice>()
    @State private var changedHooks = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AI sources").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Choose which usage reports to read.").foregroundStyle(p.quiet)
            if changedHooks && !hooks.busy { Text(hooks.message).font(.callout) }
            VStack(spacing: 0) {
                ForEach(SourceChoice.allCases) { source in
                    if source != .codex { Divider() }
                    SourceLine(source: source, resources: resources, hook: profile(source),
                               installed: demo || ready.contains(source), demo: demo) { selection = source }
                        .disabled(demo || !SessionSetup.available || (source.hook && hooks.busy))
                }
            }.padding(.horizontal, 14).background(p.deep, in: RoundedRectangle(cornerRadius: 12))
            Text("Only you can approve access in a provider or agent app. Disconnecting stops future checks and keeps local history.")
                .font(.caption).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
        }.task(id: hooks.busy) {
            if !demo { ready = Set(SourceChoice.allCases.filter { $0.installed() }) }
        }.sheet(item: $selection) { item in
            SourcePermission(source: item, resources: resources, hook: profile(item), installed: item.installed()) { on in
                changedHooks = true
                hooks.apply(on, client: item.key)
            }.finished()
        }
    }
    private func profile(_ source: SourceChoice) -> MCPProfile? {
        guard source.hook else { return nil }
        if demo { return .init(name: source.key, status: "Configured", managed: true) }
        return hooks.profiles.first { $0.name == source.key }
    }
}

private struct SourceLine: View {
    let source: SourceChoice
    @ObservedObject var resources: Resources
    let hook: MCPProfile?
    let installed, demo: Bool
    let show: () -> Void
    @AppStorage private var automatic: Bool
    init(source: SourceChoice, resources: Resources, hook: MCPProfile?, installed: Bool, demo: Bool, show: @escaping () -> Void) {
        self.source = source; self.resources = resources; self.hook = hook
        self.installed = installed; self.demo = demo; self.show = show
        _automatic = AppStorage(wrappedValue: false, "refresh" + source.key)
    }
    var body: some View {
        let managed = source.hook ? hook?.canRemove == true : demo ? source == .codex : automatic
        let checking = !source.hook && resources.refreshing.contains(source.key)
        let label = managed ? "Manage" : source == .gemini ? "Import" : installed ? "Connect" : "Set up"
        ConnectionLine(name: source.rawValue, icon: source.icon, detail: detail(managed, checking), live: managed) {
            Button(label, action: show).buttonStyle(PillButton(prominent: !managed && installed))
                .disabled(checking).accessibilityLabel(label + " " + source.rawValue + " usage")
        }
    }
    private func detail(_ managed: Bool, _ checking: Bool) -> String {
        if checking { return "Checking…" }
        if source.hook {
            if hook?.customStatus == true { return "Custom status line · activity only" }
            if managed { return (hook?.status ?? "Configured") + " · review hooks in client" }
            if hook == nil { return "Open the client to set up a profile" }
        } else {
            if !demo, let msg = resources.messages[source.key], msg != "Updated" { return msg }
            if !managed && resources.messages[source.key] == "Updated" && !demo { return "Reading received · " + source.purpose }
            if !installed { return source.needs }
            if managed && source.local { return "Local checks on · every 15 seconds" }
            if managed { return "Automatic · every 30 minutes" }
            if resources.rows.contains(where: { $0.provider == source.key && $0.current(Int(Date().timeIntervalSince1970)) }) {
                return "Report received · " + source.purpose
            }
        }
        return source.purpose
    }
}

struct SourcePermission: View {
    let source: SourceChoice
    @ObservedObject var resources: Resources
    let hook: MCPProfile?
    let installed: Bool
    let configure: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @State private var picker = false
    @State private var error = false
    var body: some View {
        let active = source.hook ? hook?.canRemove == true : Prefs.d.bool(forKey: "refresh" + source.key)
        VStack(alignment: .leading, spacing: 14) {
            Text((active ? "Manage " : "Connect ") + source.rawValue).font(.title2)
            Label(source.purpose, systemImage: source.icon)
            if source.hook {
                if hook == nil { Text("Open the client once, then refresh AI tools.") }
                else if !active && hook?.canAdd != true { Text("Review the existing hooks in this client. Custom entries stay in place.") }
                else {
                    Text("TheGuard adds local event handlers to this profile. It keeps activity counters and timing on this Mac. Reload the client and review hook approvals there.")
                    if source == .claude {
                        Text(hook?.customStatus == true ? "Your status line stays in place. Limits require forwarding its reports." : "TheGuard uses the Claude Code status line to receive available subscription limits.")
                    }
                }
            } else if source.local {
                Text("Read model activity from this Mac every 15 seconds. Start the local server first. TheGuard won’t start or stop models.")
            } else {
                if let cli = source.cli {
                    if installed {
                        Text("Use your existing \(cli) sign-in to check usage once or every 30 minutes. The client may contact its provider. Automatic checks begin only after a successful reading.")
                    } else {
                        Text("TheGuard reads your limits by running \(cli), \(source.rawValue)’s own command. It isn’t on this Mac yet. " + source.needs + ", then come back here and choose Connect.")
                        if let guide = source.guide { Link("How to install \(cli)", destination: guide) }
                    }
                }
                Text(source == .gemini ? "Gemini has no command that reports limits, so TheGuard reads a report file you saved. It keeps numbers, groups and times. Never choose a file with credentials." : "You don’t need a file. Import is only for a report you saved from another computer. Never choose a file with credentials.")
                    .font(.callout).foregroundStyle(p.quiet)
                if error { Text("Couldn’t read the selected report.") }
            }
            if active { Text("Disconnecting keeps earlier readings on this Mac.") }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if active {
                    Button("Disconnect", role: .destructive) {
                        if source.hook { configure(false) }
                        else {
                            Prefs.d.set(false, forKey: "refresh" + source.key)
                            resources.messages[source.key] = nil
                        }
                        dismiss()
                    }
                }
                Spacer()
                if source.hook {
                    if !active && hook?.canAdd == true {
                        Button("Allow reports") { configure(true); dismiss() }.buttonStyle(PillButton(prominent: true))
                    }
                } else {
                    if !source.local { Button(source == .gemini ? "Choose a report…" : "Import a file…") { picker = true } }
                    if installed && source != .gemini {
                        Button(active ? "Refresh" : "Check once") { resources.refresh(source.key); dismiss() }
                        if !active {
                            Button("Allow automatic") { resources.refresh(source.key, connect: true); dismiss() }
                                .buttonStyle(PillButton(prominent: true))
                        }
                    }
                }
            }.buttonStyle(PillButton())
        }.fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 552)
            .fileImporter(isPresented: $picker, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result {
                    resources.refresh(source.key, report: url)
                    dismiss()
                } else { error = true }
            }
    }
}
