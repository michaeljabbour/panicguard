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
    public var askedBy: String?            // nil in an emergency. Otherwise an agent, "You", or "TheGuard" for an agent's work that went past a limit
    public init(name: String, bundlePath: String?, startedBy: String?, mainPid: Int32, members: [Int32: UInt64], memory: UInt64) {
        self.name = name; self.bundlePath = bundlePath; self.startedBy = startedBy
        self.mainPid = mainPid; self.members = members; self.memory = memory
    }
}

/// Freezes and unfreezes programs. Pausing (SIGSTOP) keeps everything in memory and can always be undone, but the outside world doesn't wait: connections can drop.
/// The list is written to disk *before* anything is frozen, so a crash here can never strand an app.
public final class Pauser {
    public private(set) var paused: [PausedApp] = []
    private let file: URL
    /// Set when the record of what was frozen couldn't be read. A copy is kept beside it.
    public private(set) var unreadable = false
    /// What was still held when the last run ended without letting go. It has been let go now.
    public private(set) var freed: [PausedApp] = []

    public init(file: URL) {
        self.file = file
        guard let d = try? Data(contentsOf: file) else { return }
        if let old = try? JSONDecoder().decode([PausedApp].self, from: d) { paused = old; freed = old.filter(isRunning); resumeAll() } else {
            unreadable = true; try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    public var pids: Set<Int32> { Set(paused.flatMap { $0.members.keys }) }

    /// The processes to pause as they are now. When the choice recorded start times, only those still the same process count:
    /// a pid that ended and was reused while the choice waited its turn is someone else.
    public static func exactly(_ c: Candidate) -> [Int32: UInt64] { c.pids.reduce(into: [:]) { let t = Processes.startTime($1); if t != 0, c.starts.isEmpty || c.starts[$1] == t { $0[$1] = t } } }
    /// `only` limits it to the exact processes a person agreed to.
    @discardableResult
    public func pause(_ c: Candidate, askedBy: String? = nil, only: [Int32: UInt64]? = nil) -> PausedApp? {
        let m = Self.exactly(c).filter { only == nil || only![$0.key] == $0.value }
        // Quit is sent to the main process, so that has to be one of those agreed to.
        guard let main = m[c.mainPid] != nil ? c.mainPid : m.keys.min() else { return nil }
        var app = PausedApp(name: c.name, bundlePath: c.bundlePath, startedBy: c.startedBy, mainPid: main, members: m, memory: c.memory)
        app.askedBy = askedBy
        paused.append(app)
        guard save() else { paused.removeLast(); return nil }
        // Main process first, so it cannot react to its helpers stopping.
        let order = [main] + m.keys.filter { $0 != main }
        let hit = order.filter { signal(app, $0, SIGSTOP) }
        if hit.isEmpty { paused.removeLast(); save(); return nil }
        return app
    }

    /// Freezes more that belongs with something already paused, such as what it started just before it stopped. Written down first, like the rest.
    @discardableResult public func extend(_ id: UUID, with more: [Int32: UInt64]) -> Bool {
        guard let i = paused.firstIndex(where: { $0.id == id }) else { return false }
        let new = more.filter { $0.value != 0 && paused[i].members[$0.key] == nil && Processes.startTime($0.key) == $0.value }; guard !new.isEmpty else { return false }
        let was = paused[i]; paused[i].members.merge(new) { a, _ in a }; paused[i].memory += new.keys.reduce(0) { $0 + Processes.footprint($1) }
        guard save() else { paused[i] = was; return false }
        for p in new.keys { _ = signal(paused[i], p, SIGSTOP) }; return true
    }

    public func resume(_ app: PausedApp) {
        let app = paused.first { $0.id == app.id } ?? app      // it may have grown since the caller last saw it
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
        guard (try? d.write(to: file, options: .atomic)) != nil else { return false }
        chmod(file.path, 0o600); return true
    }
}
