import Foundation
import TheGuardCore

struct LaunchIssue: Identifiable, Equatable {
    let app, detail: String
    let repeated: Bool
    var id: String { app }
}

/// One monitor per watch. Reading local snapshots never starts a provider client.
@MainActor final class Resources: ObservableObject {
    @Published var status = AIStatus()
    @Published var rows = [Allowance]()
    @Published var failures = [LaunchIssue]()
    @Published var refreshing = Set<String>()
    @Published var messages = [String: String]()
    private var lastLocal = Date.distantPast, lastScan = Date.distantPast
    private var loading = false
    nonisolated static let runtimes = ["Ollama", "llama.cpp"]
    static let cli = ["Codex", "Antigravity", "Copilot"]

    func tick(recorder: Recorder?, isolated: URL? = nil) {
        let now = Date()
        guard !loading, now.timeIntervalSince(lastLocal) >= 15 else { return }
        lastLocal = now
        let scan = isolated == nil && now.timeIntervalSince(lastScan) >= 90
        if scan { lastScan = now }
        loading = true
        Task {
            let result = await Task.detached(priority: .utility) {
                let live = isolated == nil ? AIStatus.read(HealthRow.read(), MCPConnection.live(), now: Int(now.timeIntervalSince1970)) : AIStatus()
                return (isolated.map(Allowance.read) ?? Allowance.read(), scan ? Self.scan(recorder) : nil, live)
            }.value
            if status != result.2 { status = result.2 }
            if result.0 != rows { rows = result.0 }
            if let issues = result.1, failures != issues { failures = issues }
            loading = false
        }
        guard isolated == nil else { return }
        for provider in Self.runtimes where Prefs.d.bool(forKey: "refresh" + provider) {
            refresh(provider)
        }
        for provider in Self.cli where Prefs.d.bool(forKey: "refresh" + provider) {
            let last = Prefs.d.double(forKey: "lastUsage" + provider)
            if now.timeIntervalSince1970 - last >= 1800 { refresh(provider) }
        }
    }

    nonisolated static func scan(_ recorder: Recorder?) -> [LaunchIssue] {
        let start = Date().addingTimeInterval(-86400)
        let reports = Diagnostic.all(in: [Diagnostic.folders[1]], since: start)
            .filter { $0.startup.map { $0.captured >= start && $0.captured <= Date() } ?? false }
        guard !reports.isEmpty else { return [] }
        let samples = recorder?.samples(since: reports.map { $0.startup!.captured }.min()!.addingTimeInterval(-10)) ?? []
        return DiagnosticGroup.from(reports).prefix(10).compactMap { group in
            guard let detail = group.startupSummary(samples: samples) else { return nil }
            return LaunchIssue(app: group.latest.name, detail: detail, repeated: group.similar > 1)
        }
    }

    func configure(_ desk: Desk) {
        let allowed = Prefs.agentsShare && Prefs.d.bool(forKey: "shareAdvice")
        desk.capacity = allowed ? Capacity(rows, reserve: Prefs.d.object(forKey: "usageReserve") as? Int ?? 10,
            alternatives: Allowance.providers.filter { Prefs.d.bool(forKey: "consider" + $0) }) : nil
        desk.adjustBids = allowed && Prefs.d.bool(forKey: "adjustBids")
        desk.startupWarnings = allowed ? Set(failures.filter(\.repeated).map { $0.app.lowercased() }) : []
    }

    func refresh(_ provider: String, connect: Bool = false, report: URL? = nil) {
        let local = Self.runtimes.contains(provider)
        guard (local || Self.cli.contains(provider) || (provider == "Gemini" && report != nil)), !refreshing.contains(provider), SessionSetup.available,
              let script = Bundle.main.url(forResource: local ? "health" : "budgets", withExtension: "py") else { return }
        refreshing.insert(provider)
        if !local && report == nil { Prefs.d.set(Date().timeIntervalSince1970, forKey: "lastUsage" + provider) }
        Task {
            let result = await Task.detached(priority: .utility) {
                (Self.run(script, provider, report: report), Allowance.read())
            }.value
            if connect && report == nil && result.0 == "Updated" {
                Prefs.d.set(true, forKey: "refresh" + provider)
            }
            messages[provider] = result.0
            if rows != result.1 { rows = result.1 }
            refreshing.remove(provider)
        }
    }

    nonisolated static var python: String? {
        let fm = FileManager.default
        var paths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        if fm.fileExists(atPath: "/Library/Developer/CommandLineTools") || fm.fileExists(atPath: "/Applications/Xcode.app") {
            paths.append("/usr/bin/python3")
        }
        return paths.first(where: fm.isExecutableFile(atPath:))
    }

    nonisolated static func run(_ script: URL, _ provider: String, report: URL? = nil) -> String {
        guard let path = python else { return "Python 3.9 or later needed" }
        let local = runtimes.contains(provider)
        var input = FileHandle.nullDevice
        if let report {
            guard ["Gemini", "Antigravity", "Claude", "Codex", "Copilot"].contains(provider),
                  let info = try? report.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? .max) <= 1048576,
                  let handle = try? FileHandle(forReadingFrom: report) else { return "Choose a JSON file under 1 MB." }
            input = handle
        }
        defer { if report != nil { try? input.close() } }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-I", "-B", script.path, provider] + (report != nil ? [] : local ? ["--check"] : ["--refresh"])
        process.standardOutput = pipe
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "Couldn’t start the collector" }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if local && text.isEmpty { return provider == "Ollama" ? "Start Ollama and retry." : "Enable llama.cpp metrics on port 8080." }
        return text.isEmpty ? "Check the provider CLI" : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
