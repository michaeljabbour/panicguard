import CFNetwork
import Darwin
import Foundation
import IOKit.ps

/// What about this Mac can slow an agent down or stop it. It is read only when a person asks, shown to them, and forgotten.
/// Nothing that tells one Mac from another is read: no serial numbers, accounts or addresses. No agent tool offers it.
/// The same words are in `portable/src/check.rs`.
public struct Conditions: Equatable, Sendable {
    public enum Power: Sendable { case unknown, noBattery, plugged, battery }
    public struct Row: Codable, Equatable, Identifiable, Sendable { public var name, `is`, why: String, matters: Bool; public var id: String { name } }
    /// Nothing is always "couldn't be told", never "no".
    public var power: Power, saving: Bool?, virtualMachine: Bool?, processors: Part?, diskMB: Part?, proxy: Bool?
    public struct Part: Equatable, Sendable { public var some, all: Int; public init(_ some: Int, of all: Int) { self.some = some; self.all = all } }
    public init(power: Power, saving: Bool?, virtualMachine: Bool?, processors: Part?, diskMB: Part?, proxy: Bool?) {
        self.power = power; self.saving = saving; self.virtualMachine = virtualMachine; self.processors = processors; self.diskMB = diskMB; self.proxy = proxy
    }
    public static let sample = Conditions(power: .battery, saving: false, virtualMachine: false, processors: Part(16, of: 16), diskMB: Part(38_000, of: 953_000), proxy: true)

    public var rows: [Row] {
        func row(_ n: String, _ x: String, _ why: String = "") -> Row { Row(name: n, is: x, why: why, matters: !why.isEmpty) }
        func unknown(_ n: String) -> Row { Row(name: n, is: "Unknown", why: "This system doesn\u{2019}t say.", matters: false) }
        func size(_ mb: Int) -> String { mb < 1024 ? "\(mb) MB" : "\(Int((Double(mb) / 1024).rounded())) GB" }
        var v: [Row] = []
        switch (power, saving) {
        case (.battery, true): v.append(row("Power", "On battery, saving power", "Builds and local models run slower until it\u{2019}s off."))
        case (_, true): v.append(row("Power", "Saving power", "Builds and local models run slower until it\u{2019}s off."))
        case (.battery, _): v.append(row("Power", "On battery", "Many computers run builds and local models slower to save power."))
        case (.unknown, _): v.append(unknown("Power"))
        case (.noBattery, _): v.append(row("Power", "No battery found"))
        case (.plugged, _): v.append(row("Power", "Plugged in"))
        }
        if let p = processors { v.append(p.some < p.all ? row("Processors", "\(p.some) of \(p.all)", "Programs here may not use the rest, so builds take longer than the computer suggests.") : row("Processors", p.all == 1 ? "1" : "All \(p.all) may be used")) } else { v.append(unknown("Processors")) }
        if let d = diskMB { v.append(row("Free disk space", "\(size(d.some)) of \(size(d.all))", d.some < 10 * 1024 || d.some * 20 < d.all ? "Builds, downloads and swap fail when it runs out, often with an unclear error." : "")) } else { v.append(unknown("Free disk space")) }
        if let m = virtualMachine { v.append(m ? row("Virtual machine", "Yes", "Memory and processors are shared with the computer around it, so readings here can\u{2019}t show everything.") : row("Virtual machine", "No sign of one")) } else { v.append(unknown("Virtual machine")) }
        if let x = proxy { v.append(x ? row("Proxy", "Set", "If agents can\u{2019}t reach their provider, look here first. Its address isn\u{2019}t shown or kept.") : row("Proxy", "None found")) } else { v.append(unknown("Proxy")) }
        return v
    }

    public static func look() -> Conditions {
        let info = ProcessInfo.processInfo
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        var disk: Part?; if let free = v?.volumeAvailableCapacityForImportantUsage, let all = v?.volumeTotalCapacity, all > 0 { disk = Part(Int(free >> 20), of: all >> 20) }
        var vm: Int32 = 0, n = MemoryLayout<Int32>.size; let known = sysctlbyname("kern.hv_vmm_present", &vm, &n, nil, 0) == 0
        return Conditions(power: source(), saving: info.isLowPowerModeEnabled, virtualMachine: known ? vm != 0 : nil, processors: Part(info.activeProcessorCount, of: info.processorCount), diskMB: disk, proxy: proxied(info.environment))
    }
    private static func source() -> Power {
        guard let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return .unknown }
        if let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef], list.isEmpty { return .noBattery }
        switch IOPSGetProvidingPowerSourceType(all)?.takeUnretainedValue() as String? { case "Battery Power"?: return .battery; case "AC Power"?: return .plugged; default: return .unknown }
    }
    /// Only whether one is there. The address can hold a name and a password, so it isn't kept.
    private static func proxied(_ env: [String: String]) -> Bool? {
        if ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"].contains(where: { env[$0]?.isEmpty == false }) { return true }
        guard let s = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return nil }
        return ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable"].contains { (s[$0] as? NSNumber)?.boolValue == true }
    }
}
