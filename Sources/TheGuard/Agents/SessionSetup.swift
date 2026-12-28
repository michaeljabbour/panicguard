import AppKit
import SwiftUI

/// Installed clients own the trust decision. Never edit approval flags or replace a status renderer.
@MainActor final class SessionSetup: ObservableObject {
    static let shared = SessionSetup()
    @Published var busy = false
    @Published var message = Prefs.d.string(forKey: "sessionSetupMessage") ?? ""
    static var available: Bool {
        Bundle.main.url(forResource: "setup_sessions", withExtension: "py") != nil &&
        Bundle.main.bundleIdentifier == "io.github.michaeljabbour.theguard" && !AppDelegate.watch.demo
    }
    func apply(_ enable: Bool) {
        guard !busy, Self.available, let script = Bundle.main.url(forResource: "setup_sessions", withExtension: "py") else { return }
        busy = true
        Task {
            let result = await Task.detached(priority: .utility) {
                let fm = FileManager.default
                var paths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
                if fm.fileExists(atPath: "/Library/Developer/CommandLineTools") || fm.fileExists(atPath: "/Applications/Xcode.app") { paths.append("/usr/bin/python3") }
                guard let python = paths.first(where: { fm.isExecutableFile(atPath: $0) }) else { return "Python 3.9 or later needed" }
                let task = Process(), output = Pipe()
                task.executableURL = URL(fileURLWithPath: python)
                task.arguments = ["-I","-B",script.path] + (enable ? [] : ["--remove"])
                task.standardOutput = output
                task.standardError = FileHandle.nullDevice
                do { try task.run() } catch { return "Setup could not start" }
                task.waitUntilExit()
                guard task.terminationStatus == 0 else { return "Check Python and retry setup" }
                let clients = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").joined(separator: ", ")
                if clients.isEmpty { return "No Claude Code or Codex profile found" }
                return enable ? "Hooks · " + clients : "Removed · " + clients
            }.value
            message = result
            Prefs.d.set(result, forKey: "sessionSetupMessage")
            busy = false
        }
    }
}

struct SessionControls: View {
    @ObservedObject private var setup = SessionSetup.shared
    @AppStorage("sessionHooks") private var enabled = false
    var body: some View {
        HStack {
            if enabled { Button("Refresh") { setup.apply(true) }.buttonStyle(PillButton()) }
            Button(enabled ? "Disconnect" : "Connect") {
                enabled.toggle()
                setup.apply(enabled)
            }.buttonStyle(PillButton())
        }.disabled(setup.busy || !SessionSetup.available)
    }
}
