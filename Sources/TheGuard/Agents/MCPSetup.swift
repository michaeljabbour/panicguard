import AppKit
import SwiftUI

/// A matching entry proves registration only. The client owns approval and activation.
@MainActor final class MCPSetup: ObservableObject {
    static let shared = MCPSetup()
    @Published private(set) var busy = false
    @Published private(set) var report = ""
    @Published private(set) var profiles: [MCPProfile] = []
    @Published private(set) var inventoryError = ""
    var summary: String {
        if busy { return "Checking profiles…" }
        if report.isEmpty { return "Connect existing profiles for bidding. Requires Python 3.11 or later." }
        let lines = report.split(separator: "\n")
        let count = lines.filter { $0.hasSuffix(" · Registered") }.count
        if count == 0 && lines.count == 1 { return report }
        if report.contains(" · Removed") { return "Removal complete. Review clients to check the remaining entries." }
        return "\(count) of \(lines.count) profiles registered. Review clients for details and reload after changes."
    }
    enum Action { case inspect, register, remove, inventory }

    static var available: Bool {
        SessionSetup.available && Bundle.main.url(forResource: "connect-agents", withExtension: "py") != nil
    }

    func run(_ action: Action) {
        guard !busy, Self.available, let binary = Bundle.main.executableURL,
              let script = Bundle.main.url(forResource: "connect-agents", withExtension: "py") else { return }
        busy = true
        Task {
            if action != .inventory {
                report = await Task.detached(priority: .utility) {
                    Self.execute(action, script: script, binary: binary)
                }.value
            }
            if action != .inspect {
                let result = await Task.detached(priority: .utility) {
                    Self.execute(.inventory, script: script, binary: binary)
                }.value
                let rows = try? JSONDecoder().decode([MCPProfile].self, from: Data(result.utf8))
                profiles = rows ?? []
                inventoryError = rows == nil ? result : ""
            }
            busy = false
        }
    }

    nonisolated static func execute(_ action: Action, script: URL, binary: URL) -> String {
        if action == .register && (binary.path.hasPrefix("/Volumes/") || binary.path.contains("/AppTranslocation/")) {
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
            if action == .inventory { task.arguments?.append("--inventory") }
            if action == .register || action == .remove { task.arguments?.append("--apply") }
            if action == .remove { task.arguments?.append("--remove") }
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { continue }
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            if task.terminationStatus == 11 { continue }
            guard task.terminationStatus == 0 else { return "Setup failed. Check the installation and retry." }
            let lines = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return lines.isEmpty ? "No supported profiles found. Set up a client first, then refresh." : lines
        }
        return "Python 3.11 or later is required. Install Python and refresh."
    }
}

struct MCPControls: View {
    @ObservedObject var setup: MCPSetup
    let sharing: Bool
    @State private var showing = false
    @State private var confirmRemoval = false

    var body: some View {
        Button("Review clients") { showing = true }
            .buttonStyle(PillButton()).disabled(!MCPSetup.available)
            .sheet(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("MCP registration").font(.title2)
                    Text("Register TheGuard in the existing profiles below. Agents can claim memory, bid for turns, renew and release. This connection can’t pause apps or read history.")
                    Text(sharing ? "Reload each client and approve its tools if prompted. Registered means configured, not necessarily running." : "Sharing is off. Enable sharing in AI agents to offer resource tools.")
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(setup.busy ? "Checking profiles…" : setup.report)
                            .lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 190)
                    HStack {
                        Button("Refresh") { setup.run(.inspect) }
                        Button("Remove…") { confirmRemoval = true }
                            .confirmationDialog("Remove matching TheGuard resource entries from all listed clients?", isPresented: $confirmRemoval) {
                                Button("Remove entries", role: .destructive) { setup.run(.remove) }
                            }
                        Spacer()
                        Button("Register all") { setup.run(.register) }.disabled(!sharing)
                        Button("Done") { showing = false }.keyboardShortcut(.defaultAction)
                    }.disabled(setup.busy)
                }.padding(24).frame(width: 480).onAppear { setup.run(.inspect) }
            }
    }
}
