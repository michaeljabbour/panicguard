import AppKit
import SwiftUI

/// A matching entry proves registration only. The client owns approval and activation.
@MainActor final class MCPSetup: ObservableObject {
    static let shared = MCPSetup()
    @Published private(set) var busy = false
    @Published private(set) var report = ""
    @Published private(set) var profiles: [MCPProfile] = []
    @Published private(set) var inventoryError = ""
    private var waiting: [(Action, String?)] = []
    private var renewed: Set<String> = []      // once each, so a folder that can't be written isn't tried forever
    enum Action { case inspect, register, withRule, remove, repair, inventory }

    static var available: Bool {
        SessionSetup.available && Bundle.main.url(forResource: "connect-agents", withExtension: "py") != nil
    }

    func run(_ action: Action, client: String? = nil) {
        // What a person asked for waits for the look that is going on, instead of being forgotten.
        if busy { if action != .inspect, action != .inventory { waiting.append((action, client)) }; return }
        guard Self.available, let binary = Bundle.main.executableURL,
              let script = Bundle.main.url(forResource: "connect-agents", withExtension: "py") else { return }
        if let client, !profiles.contains(where: { $0.name == client }) { return }
        busy = true
        Task {
            if action != .inventory {
                report = await Task.detached(priority: .utility) {
                    Self.execute(action, script: script, binary: binary, client: client)
                }.value
            }
            if action != .inspect {
                let result = await Task.detached(priority: .utility) {
                    Self.execute(.inventory, script: script, binary: binary)
                }.value
                let rows = try? JSONDecoder().decode([MCPProfile].self, from: Data(result.utf8))
                profiles = rows ?? []
                inventoryError = rows == nil ? result : ""
                // The skill names this app's place and version. One that nobody changed is kept up to date, for tools that are connected already.
                for old in profiles where old.hasOldSkill && renewed.insert(old.name).inserted { waiting.append((.register, old.name)) }
            }
            if let client, report.contains("Registered") {
                report += "\nReopen " + client + " to load the tools, and approve them if prompted."
            } else if let client, report.isEmpty || report == "No supported profiles found. Set up a client first, then refresh." {
                report = "Reopen " + client + " and refresh its profile."
            }
            busy = false
            if !waiting.isEmpty { let next = waiting.removeFirst(); run(next.0, client: next.1) }
        }
    }

    nonisolated static func execute(_ action: Action, script: URL, binary: URL, client: String? = nil) -> String {
        if (action == .register || action == .withRule || action == .repair) && (binary.path.hasPrefix("/Volumes/") || binary.path.contains("/AppTranslocation/")) {
            return "Move TheGuard to Applications and reopen it before registering."
        }
        let fm = FileManager.default
        var paths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        if fm.fileExists(atPath: "/Library/Developer/CommandLineTools") || fm.fileExists(atPath: "/Applications/Xcode.app") {
            paths.append("/usr/bin/python3")
        }
        for path in paths where fm.isExecutableFile(atPath: path) {
            let task = Process(), pipe = Pipe()
            task.executableURL = URL(fileURLWithPath: path)
            task.arguments = ["-I", "-B", script.path, "--binary", binary.path]
            if let client { task.arguments? += ["--client", client] }
            if action == .inventory { task.arguments?.append("--inventory") }
            if action == .repair { task.arguments?.append("--repair") }
            if action == .withRule { task.arguments?.append("--rule") }
            if action == .register || action == .withRule || action == .remove { task.arguments?.append("--apply") }
            if action == .remove { task.arguments?.append("--remove") }
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { continue }
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            if task.terminationStatus == 11 { continue }
            // A check ends with 1 when something needs the person, and says what.
            guard task.terminationStatus == 0 || action == .repair && task.terminationStatus == 1 && !output.isEmpty else { return "Setup failed. Check the installation and retry." }
            let lines = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return lines.isEmpty ? "No supported profiles found. Set up a client first, then refresh." : lines
        }
        return "Profile setup needs Python 3.9 or later."
    }
}

struct MCPControls: View {
    @ObservedObject var setup: MCPSetup
    let sharing: Bool
    @State private var showing = false
    @State private var rule = true
    @State private var confirmRemoval = false

    var body: some View {
        Button("Manage all") { showing = true }
            .buttonStyle(PillButton()).disabled(!MCPSetup.available || setup.busy)
            .sheet(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("MCP registration").font(.title2)
                    Text("Register TheGuard with the clients below, and add a short skill that tells their agents when to ask. They can claim memory, bid for turns, renew and release. This connection can’t pause apps or read history.")
                    Text(sharing ? "Reopen each client and approve its tools if prompted. Registered means configured, not necessarily running." : "Sharing is off. Enable sharing in AI agents to offer resource tools.")
                        .foregroundStyle(.secondary)
                    if setup.report.contains("Antigravity") || setup.busy {
                        Toggle("Add a global rule for Antigravity to ask before heavy work", isOn: $rule)
                    }
                    ScrollView {
                        Text(setup.busy ? "Checking profiles…" : setup.report)
                            .lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 190)
                    HStack {
                        Button("Refresh") { setup.run(.inspect) }
                        Button("Remove…") { confirmRemoval = true }
                            .confirmationDialog("Remove matching entries, and the skills and Antigravity rule if unchanged?", isPresented: $confirmRemoval) {
                                Button("Remove entries", role: .destructive) { setup.run(.remove) }
                            }
                        Spacer()
                        Button("Register all") { setup.run(rule && setup.report.contains("Antigravity") ? .withRule : .register) }.disabled(!sharing)
                        Button("Done") { showing = false }.keyboardShortcut(.defaultAction)
                    }.disabled(setup.busy)
                }.padding(24).frame(width: 480).onAppear { setup.run(.inspect) }
            }
    }
}
