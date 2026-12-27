import Foundation

/// One look at the Mac's vital signs.
public struct Reading: Equatable, Sendable {
    public var time: Date
    public var freePercent: Int        // memory macOS could still hand out
    public var pressure: Int           // 1 normal, 2 warning, 4 critical (as macOS reports it)
    public var swapUsed: UInt64
    public var cpu: Double             // 0...100, all cores
    public var gpu: Double             // 0...100
    public var heat: Int               // ProcessInfo.ThermalState raw value, 0...3
    public var usedBytes: UInt64?      // what apps hold, what macOS has locked, and what is compressed. For showing, never for deciding when to act.
    public var totalBytes: UInt64

    public init(time: Date = Date(), freePercent: Int = 80, pressure: Int = 1, swapUsed: UInt64 = 0,
                cpu: Double = 0, gpu: Double = 0, heat: Int = 0, usedBytes: UInt64? = nil, totalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.time = time; self.freePercent = freePercent; self.pressure = pressure
        self.swapUsed = swapUsed; self.cpu = cpu; self.gpu = gpu; self.heat = heat
        self.usedBytes = usedBytes; self.totalBytes = totalBytes
    }
    /// Memory in use, as people understand it.
    public var usedPercent: Int { usedBytes.map { min(100, Int((Double($0) / Double(max(1, totalBytes)) * 100).rounded())) } ?? 100 - freePercent }
    public var freeBytes: UInt64 { usedBytes.map { totalBytes - min(totalBytes, $0) } ?? UInt64(Double(totalBytes) * Double(max(0, freePercent)) / 100) }
}

public enum Level: Int, Comparable {
    case calm, warning, critical
    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

public enum Signal: Equatable {
    case memoryLow
    case memoryRunningOut(seconds: Int)
    case memoryCritical
    case memoryRecovered
    case cpuBusy
    case gpuBusy
    case hot(critical: Bool)

    var key: String {
        switch self {
        case .memoryLow, .memoryRunningOut: return "memory"
        case .memoryCritical: return "critical"
        case .memoryRecovered: return "recovered"
        case .cpuBusy: return "cpu"
        case .gpuBusy: return "gpu"
        case .hot(let c): return c ? "hot!" : "hot"
        }
    }
}

public struct Thresholds {
    public var lowFree = 15, criticalFree = 6, recoveredFree = 20
    public var lowFor = 15.0, criticalFor = 8.0, recoveredFor = 15.0
    public var criticalRepeat = 25.0             // wait for one pause to take effect before the next
    public var forecastBelow = 40, forecastWithin = 90.0, forecastWindow = 30.0
    public var cpu = 90.0, cpuFor = 60.0
    public var gpu = 95.0, gpuFor = 300.0
    public var heatFor = 15.0
    public var quietPeriod = 1800.0              // same warning at most twice an hour
    public init() {}
    /// With agents taking turns, memory is meant to be used down to what is kept free. So warnings start just under that.
    public static func keeping(_ floorMB: Int, of totalMB: Int) -> Thresholds { var t = Thresholds(); (t.lowFree, t.recoveredFree) = Turns.lines(totalMB, floorMB); return t }
}

/// Decides when something is worth interrupting a person for. No side effects, so every rule is testable.
public struct Policy {
    public var limits: Thresholds
    private var since: [String: Date] = [:]
    private var lastSent: [String: Date] = [:]
    private var history: [(Date, Int)] = []
    private var wasCritical = false
    private var last: Date?

    public init(_ limits: Thresholds = Thresholds()) { self.limits = limits }

    public static func isCritical(_ r: Reading, _ t: Thresholds = Thresholds()) -> Bool {
        r.pressure >= 4 || r.freePercent <= t.criticalFree
    }

    public func level(_ r: Reading) -> Level {
        if Policy.isCritical(r, limits) || r.heat >= 3 { return .critical }
        if r.pressure >= 2 || r.freePercent <= limits.lowFree || r.heat == 2 { return .warning }
        return .calm
    }

    public mutating func step(_ r: Reading) -> [Signal] {
        let critical = Policy.isCritical(r, limits)
        // After sleep, old timers mean nothing. But if memory was critical and still is, the gap was the Mac stalling, and it's time to act.
        if let l = last, r.time.timeIntervalSince(l) > 30 { let was = since["critical"]; since = [:]; history = []; if critical { since["critical"] = was } }
        last = r.time
        var out: [Signal] = []

        if held("critical", critical, limits.criticalFor, r.time),
           send(.memoryCritical, every: limits.criticalRepeat, r.time) { out.append(.memoryCritical); wasCritical = true }

        let low = r.pressure >= 2 || r.freePercent <= limits.lowFree
        if held("low", low, limits.lowFor, r.time), !critical, !wasCritical,
           send(.memoryLow, every: limits.quietPeriod, r.time) { out.append(.memoryLow) }

        history.append((r.time, r.freePercent))
        history.removeAll { r.time.timeIntervalSince($0.0) > limits.forecastWindow }
        if !critical, !wasCritical, let s = secondsLeft(r),
           send(.memoryRunningOut(seconds: s), every: limits.quietPeriod, r.time) { out.append(.memoryRunningOut(seconds: s)) }

        if held("ok", wasCritical && r.pressure < 2 && r.freePercent >= limits.recoveredFree, limits.recoveredFor, r.time) {
            wasCritical = false; lastSent["critical"] = nil; out.append(.memoryRecovered)
        }
        if held("cpu", r.cpu >= limits.cpu, limits.cpuFor, r.time), send(.cpuBusy, every: limits.quietPeriod, r.time) { out.append(.cpuBusy) }
        if held("gpu", r.gpu >= limits.gpu, limits.gpuFor, r.time), send(.gpuBusy, every: limits.quietPeriod, r.time) { out.append(.gpuBusy) }
        if held("hot", r.heat >= 2, limits.heatFor, r.time),
           send(.hot(critical: r.heat >= 3), every: limits.quietPeriod, r.time) { out.append(.hot(critical: r.heat >= 3)) }
        return out
    }

    /// Straight-line guess at when memory reaches the critical mark. Nil unless it is falling fast and steadily.
    func secondsLeft(_ r: Reading) -> Int? {
        guard r.freePercent <= limits.forecastBelow, let first = history.first,
              r.time.timeIntervalSince(first.0) >= limits.forecastWindow * 0.6 else { return nil }
        let mid = history[history.count / 2].1
        guard first.1 > mid, mid > r.freePercent else { return nil }
        let rate = Double(first.1 - r.freePercent) / r.time.timeIntervalSince(first.0)
        guard rate > 0.1 else { return nil }
        let s = Double(r.freePercent - limits.criticalFree) / rate
        return s <= limits.forecastWithin ? max(0, Int(s)) : nil
    }

    private mutating func held(_ k: String, _ on: Bool, _ need: Double, _ now: Date) -> Bool {
        guard on else { since[k] = nil; return false }
        let s = since[k] ?? now; since[k] = s
        return now.timeIntervalSince(s) >= need
    }
    private mutating func send(_ s: Signal, every: Double, _ now: Date) -> Bool {
        if let l = lastSent[s.key], now.timeIntervalSince(l) < every { return false }
        lastSent[s.key] = now; return true
    }
}
