import Foundation

/// Green, amber, red. Always shown with a shape and a word as well, never colour alone.
public enum Rag: String, Codable, Sendable, Comparable {
    case green, amber, red
    private var n: Int { self == .green ? 0 : self == .amber ? 1 : 2 }
    public static func < (a: Rag, b: Rag) -> Bool { a.n < b.n }
}

/// One app, as a person or an agent sees it. Percentages are of the whole Mac, so they can be compared.
public struct AppLoad: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var rag: Rag
    public var memory_mb: Int
    public var memory_percent: Int
    public var cpu_percent: Int
    public var gpu_percent: Int
    public var paused: Bool
    public var can_pause: Bool
    public var why_not: String?
    var path: String?                    // for the icon; never leaves the app
    public var bundlePath: String? { path }

    enum CodingKeys: String, CodingKey { case name, rag, memory_mb, memory_percent, cpu_percent, gpu_percent, paused, can_pause, why_not }
    public init(name: String, rag: Rag = .green, memoryMB: Int, memory: Int, cpu: Int, gpu: Int, paused: Bool = false, whyNot: String? = nil, path: String? = nil) {
        self.name = name; self.rag = rag; memory_mb = memoryMB; memory_percent = memory; cpu_percent = cpu; gpu_percent = gpu
        self.paused = paused; can_pause = whyNot == nil && !paused; why_not = whyNot; self.path = path
    }
    var weight: Int { max(memory_percent, cpu_percent, gpu_percent) * 1000 + memory_percent }
}

public enum Loads {
    /// Amber: a quarter of the memory, or half the processor or graphics. Red: half the memory.
    /// A busy processor is never red on its own, because it slows a Mac but doesn't bring it down.
    public static func rag(memory: Int, cpu: Int, gpu: Int) -> Rag { memory >= 50 ? .red : memory >= 25 || cpu >= 50 || gpu >= 50 ? .amber : .green }

    public static func list(_ all: ProcessTable, gpu: [Int32: Double] = [:], total: UInt64 = ProcessInfo.processInfo.physicalMemory,
                            cores: Int = ProcessInfo.processInfo.activeProcessorCount, me: UInt32 = getuid(), selfPid: Int32 = getpid(),
                            protected: Set<String> = [], paused: [PausedApp] = []) -> [AppLoad] {
        var graphics: [String: Double] = [:]
        for (pid, g) in gpu { if let p = all[pid] { graphics[Processes.name(Processes.owner(p, all).path), default: 0] += g } }
        let can = Set(Processes.candidates(all, me: me, selfPid: selfPid, protected: protected, atLeast: 0).map(\.name)), frozen = Set(paused.map(\.name))
        let mine = Set(all.values.filter { p in p.uid == me && !Processes.systemPrefixes.contains { Processes.owner(p, all).path.hasPrefix($0) } }.map { Processes.name(Processes.owner($0, all).path) }), kept = Set(protected.map { $0.lowercased() })
        return Processes.usage(all).map { u in
            let m = Int((Double(u.memory) / Double(total) * 100).rounded()), c = min(100, Int((u.cpu / Double(cores)).rounded())), g = min(100, Int((graphics[u.name] ?? 0).rounded()))
            let why: String? = can.contains(u.name) ? nil : kept.contains(u.name.lowercased()) ? "You asked TheGuard never to pause it." : !mine.contains(u.name) ? "It belongs to macOS or your administrator." : "Pausing it could lock you out or break your Mac."
            return AppLoad(name: u.name, rag: rag(memory: m, cpu: c, gpu: g), memoryMB: Int(u.memory >> 20), memory: m, cpu: c, gpu: g, paused: frozen.contains(u.name), whyNot: why, path: u.bundlePath)
        }.sorted { ($0.weight, $1.name) > ($1.weight, $0.name) }
    }
}

/// The whole picture. This is the contract: the same shape on every system TheGuard runs on.
public struct Snapshot: Codable, Equatable, Sendable {
    public var schema = 1
    public var time: Int
    public var rag: Rag
    public var summary: String
    public var memory_percent: Int
    public var memory_pressure: String
    public var swap_mb: Int
    public var cpu_percent: Int
    public var gpu_percent: Int
    public var heat: String
    public var apps: [AppLoad]
    public var privacy: [Access]?         // who is watching or listening; missing when it can't be known

    public init(_ r: Reading, level: Level, apps: [AppLoad]) {
        time = Int(r.time.timeIntervalSince1970); rag = level == .calm ? .green : level == .warning ? .amber : .red
        summary = Words.headline(level, paused: apps.filter(\.paused).count, busy: r.cpu >= 90 || r.gpu >= 95).title
        memory_percent = 100 - r.freePercent; memory_pressure = r.pressure >= 4 ? "critical" : r.pressure >= 2 ? "warning" : "normal"
        swap_mb = Int(r.swapUsed >> 20); cpu_percent = Int(r.cpu); gpu_percent = Int(r.gpu); heat = ["normal", "warm", "hot", "critical"][min(3, max(0, r.heat))]
        self.apps = apps
    }
}
