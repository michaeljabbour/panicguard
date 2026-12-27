import Darwin
import Foundation

public struct PausedApp: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var bundlePath: String?
    public var startedBy: String?
    public var mainPid: Int32
    public var members: [Int32: UInt64]     // pid: start time, so a reused pid is never signalled
    public var memory: UInt64
    public var date = Date()
    public var askedBy: String?            // nil when PanicGuard decided
    public init(name: String, bundlePath: String?, startedBy: String?, mainPid: Int32, members: [Int32: UInt64], memory: UInt64) {
        self.name = name; self.bundlePath = bundlePath; self.startedBy = startedBy
        self.mainPid = mainPid; self.members = members; self.memory = memory
    }
}

/// Freezes and unfreezes programs. Pausing (SIGSTOP) loses nothing and can always be undone.
/// The list is written to disk *before* anything is frozen, so a crash here can never strand an app.
public final class Pauser {
    public private(set) var paused: [PausedApp] = []
    private let file: URL

    public init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file), let old = try? JSONDecoder().decode([PausedApp].self, from: d) {
            paused = old; resumeAll()
        }
    }

    public var pids: Set<Int32> { Set(paused.flatMap { $0.members.keys }) }

    @discardableResult
    public func pause(_ c: Candidate, askedBy: String? = nil) -> PausedApp? {
        var m: [Int32: UInt64] = [:]
        for p in c.pids { let t = Processes.startTime(p); if t != 0 { m[p] = t } }
        guard !m.isEmpty else { return nil }
        var app = PausedApp(name: c.name, bundlePath: c.bundlePath, startedBy: c.startedBy, mainPid: c.mainPid, members: m, memory: c.memory)
        app.askedBy = askedBy
        paused.append(app)
        guard save() else { paused.removeLast(); return nil }
        // Main process first, so it cannot react to its helpers stopping.
        let order = [c.mainPid] + c.pids.filter { $0 != c.mainPid }
        let hit = order.filter { signal(app, $0, SIGSTOP) }
        if hit.isEmpty { paused.removeLast(); save(); return nil }
        return app
    }

    public func resume(_ app: PausedApp) {
        for p in app.members.keys where p != app.mainPid { _ = signal(app, p, SIGCONT) }
        _ = signal(app, app.mainPid, SIGCONT)
        paused.removeAll { $0.id == app.id }; save()
    }
    public func resumeAll() { for a in paused { resume(a) } }

    /// Drop apps that have exited by other means.
    public func prune() {
        let gone = paused.filter { !isRunning($0) }
        if !gone.isEmpty { paused.removeAll { a in gone.contains { $0.id == a.id } }; save() }
    }
    public func isRunning(_ a: PausedApp) -> Bool { a.members.contains { $0.value == Processes.startTime($0.key) } }
    public func terminate(_ a: PausedApp, force: Bool) {
        if force { for p in a.members.keys { _ = signal(a, p, SIGKILL) } } else { _ = signal(a, a.mainPid, SIGTERM) }
    }

    private func signal(_ a: PausedApp, _ pid: Int32, _ s: Int32) -> Bool {
        guard let t = a.members[pid], t != 0, Processes.startTime(pid) == t else { return false }
        return kill(pid, s) == 0
    }
    @discardableResult private func save() -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(paused) else { return false }
        return (try? d.write(to: file, options: .atomic)) != nil
    }
}
