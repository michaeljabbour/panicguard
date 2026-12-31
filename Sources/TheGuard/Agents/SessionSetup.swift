import AppKit
import SwiftUI

/// Local hooks only. Trust and activation remain in the client.
@MainActor final class SessionSetup: ObservableObject {
    static let shared = SessionSetup()
    @Published private(set) var busy = false
    @Published private(set) var profiles = [MCPProfile]()
    @Published private(set) var message = ""
    /// What the last check of every connection found among the session hooks.
    @Published var repairs = ""
    static var available: Bool {
        Bundle.main.url(forResource: "setup_sessions", withExtension: "py") != nil &&
        Bundle.main.bundleIdentifier == "io.github.michaeljabbour.theguard" && !AppDelegate.watch.demo
    }

    func inspect() { run(nil) }
    /// Only hooks that TheGuard wrote. Nobody who left them out gets them.
    func repair() {
        repairs = ""
        guard !busy, Self.available, let script = Bundle.main.url(forResource: "setup_sessions", withExtension: "py") else { return }
        busy = true
        Task {
            let out = await Task.detached(priority: .utility) { Self.execute(script, ["--repair"]) }.value
            let lines = out.split(separator: "\n").map(String.init)
            func named(_ end: String) -> [String] { lines.filter { $0.hasSuffix(end) }.map { String($0.dropLast(end.count)) }.map { $0 == "Claude" ? "Claude Code" : $0 } }
            let (fixed, fine, odd) = (named(" repaired"), named(" working"), named(" skipped"))
            repairs = [fixed.isEmpty ? "" : "Session activity repaired: \(fixed.joined(separator: ", ")). Reload it and review the hooks if asked.",
                       fine.isEmpty ? "" : "Session activity working: \(fine.joined(separator: ", ")).",
                       odd.isEmpty ? "" : "Session activity couldn\u{2019}t be checked: \(odd.joined(separator: ", "))."].filter { !$0.isEmpty }.joined(separator: "\n")
            busy = false
            inspect()
        }
    }
    func apply(_ enable: Bool, client: String? = nil) { run(enable, client: client) }
    private func run(_ enable: Bool?, client: String? = nil) {
        guard !busy, Self.available, let script = Bundle.main.url(forResource: "setup_sessions", withExtension: "py") else { return }
        busy = true
        Task {
            let result = await Task.detached(priority: .utility) {
                let args = client.map { ["--client", $0] } ?? []
                let changed = enable.map { Self.execute(script, args + ($0 ? [] : ["--remove"])) }
                return (changed, Self.execute(script, ["--inventory"]))
            }.value
            profiles = (try? JSONDecoder().decode([MCPProfile].self, from: Data(result.1.utf8))) ?? []
            if let enable, let result = result.0 {
                let name = client == "Claude" ? "Claude Code" : client ?? "your clients"
                if result.isEmpty { message = "No compatible profile found. Open the client first." }
                else if result.contains("skipped") || profiles.isEmpty { message = "Check the profile and Python installation, then retry." }
                else if let client, profiles.first(where: { $0.name == client })?.managed != enable {
                    message = "Couldn’t verify the change. Review the existing hooks in " + name + "."
                } else {
                    message = enable ? "Reload " + name + " and review the new hooks." : "Hooks removed. Reload " + name + "."
                }
                Prefs.d.set(profiles.contains { $0.managed == true }, forKey: "sessionHooks")
            }
            busy = false
        }
    }

    nonisolated static func execute(_ script: URL, _ arguments: [String]) -> String {
        guard let python = Resources.python else { return "Python 3.9 or later needed" }
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = ["-I","-B",script.path] + arguments
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return "Setup could not start" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : "Setup failed"
    }
}
