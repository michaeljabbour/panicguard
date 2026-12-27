import Darwin
import Foundation
import IOKit

/// Reads the Mac's vital signs without launching other programs or needing any permission.
public final class Sensors: @unchecked Sendable {     // used from one queue
    private let host = mach_host_self()
    private var ticks: (busy: UInt64, total: UInt64)?
    private var gpuTimes: [Int32: UInt64] = [:]
    public private(set) var busiestGPUProcess: Int32?
    /// Percent of the graphics processor each process used since the last reading.
    public private(set) var gpuShare: [Int32: Double] = [:]
    private var gpuTime = Date()

    public init() {}

    /// `who` also works out which program is using the graphics, which costs ten times as much as everything else here.
    public func read(who: Bool = true) -> Reading {
        let free = Self.int("kern.memorystatus_level")
        return Reading(time: Date(), freePercent: free < 0 ? 100 : free,
                       pressure: max(1, Self.int("kern.memorystatus_vm_pressure_level")), swapUsed: Self.swap(),
                       cpu: cpu(), gpu: gpu(who), heat: ProcessInfo.processInfo.thermalState.rawValue, usedBytes: Self.memoryUsed(host: host))
    }

    static func int(_ name: String) -> Int {
        var v: Int32 = 0, n = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &n, nil, 0) == 0 ? Int(v) : -1
    }
    static func swap() -> UInt64 {
        var x = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &x, &n, nil, 0) == 0 ? x.xsu_used : 0
    }

    /// Memory in use as people understand it: what apps hold, what macOS has locked, and what is compressed.
    /// Show this. Keep kern.memorystatus_level for deciding when to act, because that is what macOS acts on.
    static func memoryUsed(host: mach_port_t) -> UInt64? {
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) } }
        guard r == KERN_SUCCESS else { return nil }
        let held = UInt64(v.internal_page_count), spare = min(held, UInt64(v.purgeable_count))
        return (held - spare + UInt64(v.wire_count) + UInt64(v.compressor_page_count)) * UInt64(vm_kernel_page_size)
    }

    private func cpu() -> Double {
        var info = host_cpu_load_info()
        var c = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &c) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), total = busy + UInt64(t.2)
        defer { ticks = (busy, total) }
        guard let l = ticks, total > l.total, busy >= l.busy else { return 0 }
        return 100 * Double(busy - l.busy) / Double(total - l.total)
    }

    private func gpu(_ who: Bool) -> Double {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(it) }
        var percent = 0.0, now: [Int32: UInt64] = [:]
        func prop(_ e: io_object_t, _ k: String) -> Any? {
            IORegistryEntryCreateCFProperty(e, k as CFString, nil, 0)?.takeRetainedValue()
        }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            if let p = prop(s, "PerformanceStatistics") as? [String: Any], let u = p["Device Utilization %"] as? NSNumber {
                percent = max(percent, u.doubleValue)
            }
            guard who || percent >= 95 else { continue }
            var kids: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(s, kIOServicePlane, &kids) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(kids) }
            while case let k = IOIteratorNext(kids), k != 0 {
                defer { IOObjectRelease(k) }
                // "pid 1234, Name"
                guard let who = prop(k, "IOUserClientCreator") as? String,
                      let pid = Int32(who.dropFirst(4).prefix { $0.isNumber }),
                      let use = prop(k, "AppUsage") as? [[String: Any]] else { continue }
                for u in use { now[pid, default: 0] += (u["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0 }
            }
        }
        busiestGPUProcess = now.compactMap { p, v in gpuTimes[p].flatMap { v > $0 ? (p, v - $0) : nil } }.max { $0.1 < $1.1 }?.0
        let ns = max(0.05, Date().timeIntervalSince(gpuTime)) * 1e9; gpuTime = Date()
        gpuShare = now.reduce(into: [:]) { o, x in if let was = gpuTimes[x.key], x.value > was { o[x.key] = Double(x.value - was) / ns * 100 } }
        gpuTimes = now
        return percent
    }
}
