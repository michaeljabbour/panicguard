import CFNetwork
import Darwin
import Foundation
import IOKit
import IOKit.ps

/// This Mac: what it is made of, and what about it can slow an agent down or stop it.
/// It is read while the console is open, unless the person turned that off, and when they ask. It is shown to them and forgotten.
/// Nothing that tells one Mac from another is read: no serial numbers, accounts or addresses. No agent tool offers it.
/// The same words are in `portable/src/check.rs`.
public struct Conditions: Equatable, Sendable {
    public enum Power: Sendable { case unknown, noBattery, plugged, battery }
    public struct Row: Codable, Equatable, Identifiable, Sendable { public var group = Conditions.checks; public var name, `is`, why: String, matters: Bool; public var id: String { group + name + `is` } }
    public static let checks = "Checks"
    /// Nothing is always "couldn't be told", never "no".
    public var power: Power, saving: Bool?, virtualMachine: Bool?, processors: Part?, diskMB: Part?, proxy: Bool?
    /// Agents running through Intel translation. Nothing on an Intel Mac, which has no such thing.
    public var translated: [String]?
    public var clock: Int?                    // seconds this clock is ahead
    public var moved: [String]?               // AI providers that the hosts file sends elsewhere
    public var up: Int?                       // seconds since it started
    public var parts: [Row]                   // what it is made of, in the order to show it. Only what could be told
    /// Raw readings for the console. Keep the rounded text and CLI output separate.
    public private(set) var availableMB: Part?
    public private(set) var load: Double?
    public private(set) var chargePercent: Int?
    public struct Part: Equatable, Sendable { public var some, all: Int; public init(_ some: Int, of all: Int) { self.some = some; self.all = all } }
    public init(power: Power, saving: Bool?, virtualMachine: Bool?, processors: Part?, diskMB: Part?, proxy: Bool?, translated: [String]? = nil, clock: Int? = nil, moved: [String]? = nil, up: Int? = nil, parts: [Row] = [], availableMB: Part? = nil, load: Double? = nil, chargePercent: Int? = nil) {
        self.availableMB = availableMB; self.load = load; self.chargePercent = chargePercent
        self.power = power; self.saving = saving; self.virtualMachine = virtualMachine; self.processors = processors; self.diskMB = diskMB; self.proxy = proxy
        self.translated = translated; self.clock = clock; self.moved = moved; self.up = up; self.parts = parts
    }
    public static let sample = Conditions(power: .battery, saving: false, virtualMachine: false, processors: Part(16, of: 16), diskMB: Part(38_000, of: 953_000), proxy: true, translated: ["Codex"], clock: 3, moved: [], up: 17 * 86_400, parts: [
        part("Computer", "Model", "MacBook Pro (16-inch, 2024)"), part("Computer", "System", "macOS 26.2"), part("Computer", "Kind of processor", "Apple silicon"), part("Processor", "Name", "Apple M4 Max"), part("Processor", "Cores", "16: 12 performance, 4 efficiency"), part("Processor", "Work in line", "5.2 for 16", queue), part("Processor", "Heat", "Normal"),
        part("Graphics", "Name", "Apple M4 Max"), part("Graphics", "Cores", "40"), part("Memory", "Installed", "64 GB"), part("Memory", "Available now", "46 GB", available), part("Memory", "Moved to disk", "1 GB", swap), part("Battery", "Charge", "64%"), part("Battery", "Still holds", "91% of what it did when new"), part("Battery", "Times charged", "212")],
        availableMB: Part(46 * 1024, of: 64 * 1024), load: 5.2, chargePercent: 64)
    static let queue = "How many things wanted a processor in the last minute. Above the number of processors, they wait for each other.", available = "Free, plus what the system can take back at once.", swap = "Memory with no room left in the chips. Reading it back is slow.", vram = "A local model that fits in it runs much faster."
    static func part(_ group: String, _ name: String, _ x: String, _ why: String = "") -> Row { Row(group: group, name: name, is: x, why: why, matters: false) }
    public static func size(_ mb: Int) -> String { mb < 1024 ? "\(mb) MB" : "\(Int((Double(mb) / 1024).rounded())) GB" }
    static func ago(_ s: Int) -> String { func n(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s") ago" }; return s < 3600 ? n(max(1, s / 60), "minute") : s < 2 * 86_400 ? n(s / 3600, "hour") : n(s / 86_400, "day") }

    public var rows: [Row] {
        func row(_ n: String, _ x: String, _ why: String = "") -> Row { Row(name: n, is: x, why: why, matters: !why.isEmpty) }
        func unknown(_ n: String) -> Row { Row(name: n, is: "Unknown", why: "This system doesn\u{2019}t say.", matters: false) }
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
        if let d = diskMB { v.append(row("Free disk space", "\(Self.size(d.some)) of \(Self.size(d.all))", d.some < 10 * 1024 || d.some * 20 < d.all ? "Builds, downloads and swap fail when it runs out, often with an unclear error." : "")) } else { v.append(unknown("Free disk space")) }
        if let m = virtualMachine { v.append(m ? row("Virtual machine", "Yes", "Memory and processors are shared with the computer around it, so readings here can\u{2019}t show everything.") : row("Virtual machine", "No sign of one")) } else { v.append(unknown("Virtual machine")) }
        if let x = proxy { v.append(x ? row("Proxy", "Set", "If agents can\u{2019}t reach their provider, look here first. Its address isn\u{2019}t shown or kept.") : row("Proxy", "None found")) } else { v.append(unknown("Proxy")) }
        if let m = moved { v.append(m.isEmpty ? row("AI provider addresses", "As usual") : row("AI provider addresses", m.joined(separator: ", ") + " changed", "The hosts file on this computer sends them somewhere else. If you or your company didn\u{2019}t do that, agents may be talking to the wrong server, or to none.")) } else { v.append(unknown("AI provider addresses")) }
        if let s = clock {
            let m = abs(s) / 60, far = m < 120 ? "\(m) minutes" : m < 2880 ? "\(m / 60) hours" : "\(m / 1440) days"
            v.append(abs(s) < 120 ? row("Clock", "Right") : row("Clock", far + (s > 0 ? " ahead" : " behind"), "Signing in and secure connections can fail. Let the system set the time by itself."))
        } else { v.append(Row(name: "Clock", is: "Not compared yet", why: "TheGuard compares it with GitHub\u{2019}s when it looks for a new version.", matters: false)) }
        if let t = translated { v.append(t.isEmpty ? row("Intel translation", "No agent uses it") : row("Intel translation", t.joined(separator: ", "), "Made for Intel, so it is translated while it runs. That is slower and takes more memory. Install the version for this processor.")) }
        if let s = up { v.append(row("Last restart", Self.ago(s), s >= 14 * 86_400 ? "Some programs slowly take memory and never give it back. Restarting clears that, when it suits you." : "")) } else { v.append(unknown("Last restart")) }
        return v
    }
    /// The checks, then what the Mac is made of.
    public var all: [Row] { rows + parts }

    public static func look() -> Conditions {
        let info = ProcessInfo.processInfo
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        var disk: Part?; if let free = v?.volumeAvailableCapacityForImportantUsage, let all = v?.volumeTotalCapacity, all > 0 { disk = Part(Int(free >> 20), of: all >> 20) }
        var vm: Int32 = 0, n = MemoryLayout<Int32>.size; let known = sysctlbyname("kern.hv_vmm_present", &vm, &n, nil, 0) == 0
        let hardware = Inside.parts()
        return Conditions(power: source(), saving: info.isLowPowerModeEnabled, virtualMachine: known ? vm != 0 : nil, processors: Part(info.activeProcessorCount, of: info.processorCount), diskMB: disk, proxy: proxied(info.environment),
                          translated: Inside.translated(), clock: Clock.ahead(), moved: hosts(), up: Clock.running(), parts: hardware.rows, availableMB: hardware.available, load: hardware.load, chargePercent: hardware.charge)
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

    // MARK: where the providers are

    private static let providers = ["api.anthropic.com": "Anthropic", "claude.ai": "Anthropic", "console.anthropic.com": "Anthropic", "platform.claude.com": "Anthropic", "api.openai.com": "OpenAI", "auth.openai.com": "OpenAI", "chatgpt.com": "OpenAI",
                                    "generativelanguage.googleapis.com": "Google", "cloudcode-pa.googleapis.com": "Google", "aiplatform.googleapis.com": "Google", "api.githubcopilot.com": "GitHub Copilot", "api.individual.githubcopilot.com": "GitHub Copilot", "api.business.githubcopilot.com": "GitHub Copilot",
                                    "api2.cursor.sh": "Cursor", "openrouter.ai": "OpenRouter", "api.mistral.ai": "Mistral", "api.x.ai": "xAI", "api.deepseek.com": "DeepSeek"]
    /// Only whose names are in it. Where they are sent, and everything else in the file, goes no further than this.
    static func moved(_ hosts: String) -> [String] {
        var v: [String] = []
        for l in hosts.split(whereSeparator: \.isNewline) {
            for n in l.prefix(while: { $0 != "#" }).split(whereSeparator: \.isWhitespace).dropFirst() {
                var n = n.lowercased(); while n.hasSuffix(".") { n.removeLast() }
                if let p = providers[n], !v.contains(p) { v.append(p) }
            }
        }
        return v
    }
    private static func hosts() -> [String]? {
        guard FileManager.default.fileExists(atPath: "/etc/hosts") else { return [] }
        return FileManager.default.contents(atPath: "/etc/hosts").map { moved(String(decoding: $0, as: UTF8.self)) }
    }
}

/// Whether this Mac's clock is right. It takes the time from GitHub's answer to the daily look for a new version, so nothing is asked for on its account.
public enum Clock {
    private final class Heard: @unchecked Sendable { private let l = NSLock(); private var v: (Int, Int)?; var at: (Int, Int)? { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } } }
    private static let heard = Heard()       // their time, and how long this Mac had been running
    /// Seconds since it started. Time asleep counts.
    static func running() -> Int? { let n = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); return n == 0 ? nil : Int(n / 1_000_000_000) }
    static func hear(_ date: String?) { if let t = date.flatMap(moment), let up = running() { heard.at = (t, up) } }
    /// "Wed, 30 Dec 2026 17:20:26 GMT", the one way a server may write it, in seconds since 1970.
    static func moment(_ s: String) -> Int? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.date(from: s).map { Int($0.timeIntervalSince1970) }
    }
    /// Seconds ahead. Because sleep counts as running, a clock put right since then is right again here.
    static func ahead() -> Int? {
        let wall = Int(Date().timeIntervalSince1970)
        if let (t, up) = heard.at, let now = running() { return wall - t - (now - up) }
        guard let p = Bundle.main.executablePath, let made = (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date else { return nil }
        let off = wall - Int(made.timeIntervalSince1970); return off < -86_400 ? off : nil      // before this app was even put here
    }
}

/// What a Mac says about its own parts. Each value is asked for by name, so a serial number beside it is never read.
enum Inside {
    private static let host = mach_host_self()
    static func text(_ name: String) -> String? {
        var n = 0; guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 1 else { return nil }
        var b = [UInt8](repeating: 0, count: n); guard sysctlbyname(name, &b, &n, nil, 0) == 0 else { return nil }
        return tidy(String(decoding: b.prefix(n).prefix { $0 != 0 }, as: UTF8.self))
    }
    /// A name as its maker wrote it, without the marks.
    static func tidy(_ s: String) -> String? {
        let t = s.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "").components(separatedBy: " @")[0]
        let w = t.split(whereSeparator: \.isWhitespace).filter { $0 != "CPU" && $0 != "Processor" }.joined(separator: " "); return w.isEmpty || w.count > 80 ? nil : w
    }
    static var apple: Bool { Sensors.int("hw.optional.arm64") == 1 }        // also when TheGuard itself is translated
    private static func value(_ e: io_registry_entry_t, _ key: String) -> Any? { IORegistryEntryCreateCFProperty(e, key as CFString, nil, 0)?.takeRetainedValue() }
    private static func words(_ v: Any?) -> String? { (v as? String ?? (v as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }).flatMap(tidy) }
    private static func number(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }

    static func parts() -> (rows: [Conditions.Row], available: Conditions.Part?, load: Double?, charge: Int?) {
        var v: [Conditions.Row] = []
        func add(_ g: String, _ n: String, _ x: String?, _ why: String = "") { if let x { v.append(Conditions.part(g, n, x, why)) } }
        let info = ProcessInfo.processInfo, os = info.operatingSystemVersion, all = info.processorCount
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product"); if product != 0 { defer { IOObjectRelease(product) }; add("Computer", "Model", words(value(product, "product-name")) ?? text("hw.model")) } else { add("Computer", "Model", text("hw.model")) }
        add("Computer", "System", "macOS \(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : "")); add("Computer", "Kind of processor", apple ? "Apple silicon" : "Intel")
        add("Processor", "Name", text("machdep.cpu.brand_string")); add("Processor", "Cores", cores(all))
        var reading = [0.0]
        let load = getloadavg(&reading, 1) == 1 ? reading[0] : nil
        if let load { add("Processor", "Work in line", String(format: "%.1f for %d", load, all), Conditions.queue) }
        let heat = info.thermalState.rawValue; add("Processor", "Heat", ["Normal", "Warm", "Hot", "Too hot"][min(3, max(0, heat))], heat > 1 ? "macOS slows the processors until it cools down." : "")
        graphics(add)
        add("Memory", "Installed", Conditions.size(Int(info.physicalMemory >> 20)))
        let available = Sensors.memoryUsed(host: host).map { used in
            Conditions.Part(Int((info.physicalMemory - min(used, info.physicalMemory)) >> 20), of: Int(info.physicalMemory >> 20))
        }
        if let available { add("Memory", "Available now", Conditions.size(available.some), Conditions.available) }
        let swap = Int(Sensors.swap() >> 20); add("Memory", "Moved to disk", swap == 0 ? "Nothing" : Conditions.size(swap), swap == 0 ? "" : Conditions.swap)
        let charge = battery(add)
        return (v, available, load, charge)
    }
    /// Each kind has a name of its own, which has changed with the chips, so macOS is asked for it.
    private static func cores(_ threads: Int) -> String {
        let n = Sensors.int("hw.physicalcpu"), kinds = max(0, Sensors.int("hw.nperflevels"))
        let each = kinds < 2 ? [] : (0..<kinds).compactMap { i -> String? in let c = Sensors.int("hw.perflevel\(i).physicalcpu"); return text("hw.perflevel\(i).name").flatMap { c > 0 ? "\(c) \($0.lowercased())" : nil } }
        return n < 1 ? "\(threads)" : each.isEmpty ? (threads > n ? "\(n), running \(threads) things at once" : "\(n)") : "\(n): " + each.joined(separator: ", ")
    }
    private static func graphics(_ add: (String, String, String?, String) -> Void) {
        var it: io_iterator_t = 0; guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return }; defer { IOObjectRelease(it) }; var had = Set<String>()
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            // On Intel the name belongs to the card, one step up.
            guard let name = words(IORegistryEntrySearchCFProperty(s, kIOServicePlane, "model" as CFString, nil, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))), had.insert(name).inserted else { continue }
            add("Graphics", "Name", name, ""); add("Graphics", "Cores", number(value(s, "gpu-core-count")).map(String.init), "")
            if !apple, let mb = number(value(s, "VRAM,totalMB")), mb > 0 { add("Graphics", "Own memory", Conditions.size(mb), Conditions.vram) }
        }
    }
    private static func battery(_ add: (String, String, String?, String) -> Void) -> Int? {
        let b = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); guard b != 0 else { return nil }; defer { IOObjectRelease(b) }
        func share(_ a: Int?, _ of: Int?) -> Int? { guard let a, let of, a >= 0, of > 0 else { return nil }; return min(100, a * 100 / of) }
        guard value(b, "BatteryInstalled") as? Bool != false else { return nil }
        let charge = share(number(value(b, "CurrentCapacity")), number(value(b, "MaxCapacity")))
        add("Battery", "Charge", charge.map { String($0) + "%" }, "")
        let holds = number(value(b, "NominalChargeCapacity")) ?? number(value(b, "AppleRawMaxCapacity")) ?? (apple ? nil : number(value(b, "MaxCapacity")))
        add("Battery", "Still holds", share(holds, number(value(b, "DesignCapacity"))).map { String($0) + "% of what it did when new" }, "")
        add("Battery", "Times charged", number(value(b, "CycleCount")).flatMap { $0 > 0 ? String($0) : nil }, "")
        return charge
    }

    // MARK: translation

    private static let agents = ["claude": "Claude", "claude-code": "Claude", "chatgpt": "ChatGPT", "codex": "Codex", "gemini": "Gemini", "gemini-cli": "Gemini", "antigravity": "Antigravity", "copilot": "Copilot", "cursor": "Cursor", "cursor-agent": "Cursor", "windsurf": "Windsurf", "opencode": "OpenCode", "qwen": "Qwen Code", "qwen-code": "Qwen Code", "goose": "Goose", "aider": "Aider", "amplifier": "Amplifier", "ollama": "Ollama", "lm studio": "LM Studio"]
    /// Which known agent a program is. One that runs in Node or Python is known by its script: the file's name, or the package it is in.
    static func agent(_ name: String, _ args: [String]) -> String? {
        if let a = agents[name.lowercased()] { return a }
        guard ["node", "bun", "deno"].contains(name.lowercased()) || name.lowercased().hasPrefix("python"), let script = args.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return nil }
        let p = script.split(separator: "/").map(String.init); guard let last = p.last else { return nil }
        let package = p.lastIndex(of: "node_modules").map { p[($0 + 1)...].prefix(2) } ?? []
        return ([(last as NSString).deletingPathExtension] + package).lazy.compactMap { agents[$0.lowercased()] }.first
    }
    static func translated() -> [String]? {
        guard apple else { return nil }; var v = Set<String>()
        for p in Processes.snapshot(cpu: false).values where p.uid == getuid() && foreign(p.pid) { if let a = agent((p.path as NSString).lastPathComponent, Machine.arguments(p.pid)) ?? agent(Processes.name(p.path), []) { v.insert(a) } }
        return v.sorted()
    }
    private static func foreign(_ pid: Int32) -> Bool {
        var k = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&mib, 4, &k, &n, nil, 0) == 0 && n > 0 && k.kp_proc.p_flag & 0x20000 != 0      // P_TRANSLATED
    }
}
