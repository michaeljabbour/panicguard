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
    // Preserve the local sample without changing the agent protocol or integer policy thresholds.
    public var sampledCPU: Double?
    public var cpuLabel: String {
        let value = sampledCPU ?? Double(cpu_percent)
        if value > 0 && value < 0.1 { return "<0.1%" }
        return value > 0 && value < 10 ? String(format: "%.1f%%", value) : "\(cpu_percent)%"
    }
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
        for (pid, g) in gpu { if let p = all[pid], !paused.contains(where: { $0.members[pid] != nil }) { graphics[Processes.name(Processes.owner(p, all).path), default: 0] += g } }
        let could = Processes.candidates(all, me: me, selfPid: selfPid, protected: protected, atLeast: 0), can = Set(could.filter { $0.bundlePath != nil }.map(\.name))
        let mine = Set(all.values.filter { p in p.uid == me && !Processes.isSystem(Processes.owner(p, all).path) }.map { Processes.name(Processes.owner($0, all).path) }), kept = Set(protected.map { $0.lowercased() })
        func row(_ n: String, _ memory: UInt64, _ cpu: Double, _ g: Double, on: Bool, _ why: String?, _ path: String?) -> AppLoad {
            let m = Int((Double(memory) / Double(total) * 100).rounded()), c = min(100, Int((cpu / Double(cores)).rounded())), g = min(100, Int(g.rounded()))
            var app = AppLoad(name: n, rag: rag(memory: m, cpu: c, gpu: g), memoryMB: Int(memory >> 20), memory: m, cpu: c, gpu: g, paused: on, whyNot: why, path: path)
            app.sampledCPU = min(100, max(0, cpu / Double(cores)))
            return app
        }
        // A program run from a terminal belongs to the terminal, which can't be paused. If it's big, or paused, it needs a row of its own.
        let held = Set(paused.flatMap { $0.members.keys })
        let loose = could.filter { $0.bundlePath == nil && $0.memory >= 1 << 30 && held.isDisjoint(with: $0.pids) }, apart = held.union(loose.flatMap(\.pids))
        var rows = paused.map { p in row(p.name, p.members.keys.reduce(0) { $0 + (all[$1]?.memory ?? 0) }, p.members.keys.reduce(0) { $0 + (all[$1]?.cpu ?? 0) }, 0, on: true, nil, p.bundlePath) }
        rows += loose.map { c in row(c.name, c.memory, c.pids.reduce(0) { $0 + (all[$1]?.cpu ?? 0) }, c.pids.reduce(0) { $0 + (gpu[$1] ?? 0) }, on: false, nil, nil) }
        let names = Set(rows.map(\.name))
        rows += Processes.usage(all, except: apart).filter { !names.contains($0.name) }.map { u in
            let free = can.contains(u.name) || could.contains { $0.bundlePath == nil && $0.name == u.name }
            let why: String? = free ? nil : kept.contains(u.name.lowercased()) ? "You asked TheGuard never to pause it." : !mine.contains(u.name) ? "It's part of macOS, or belongs to your administrator." : "Pausing it could lock you out or break your Mac."
            return row(u.name, u.memory, u.cpu, graphics[u.name] ?? 0, on: false, why, u.bundlePath)
        }
        return rows.sorted { ($0.weight, $1.name) > ($1.weight, $0.name) }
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
    public var privacy_today: [DayUse]?   // and who has been, since midnight
    public var agents: [TurnNote]?        // who has claimed memory; missing when nobody is taking turns
    public var room_mb, kept_free_mb: Int?

    public init(_ r: Reading, level: Level, apps: [AppLoad]) {
        time = Int(r.time.timeIntervalSince1970); rag = level == .calm ? .green : level == .warning ? .amber : .red
        summary = Words.headline(level, paused: apps.filter(\.paused).count, busy: r.cpu >= 90 || r.gpu >= 95).title
        memory_percent = r.usedPercent; memory_pressure = r.pressure >= 4 ? "critical" : r.pressure >= 2 ? "warning" : "normal"
        swap_mb = Int(r.swapUsed >> 20); cpu_percent = Int(r.cpu); gpu_percent = Int(r.gpu); heat = ["normal", "warm", "hot", "critical"][min(3, max(0, r.heat))]
        self.apps = apps
    }
}
