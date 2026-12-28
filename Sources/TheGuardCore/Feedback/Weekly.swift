import Foundation
import Metal

/// Emit only fixed vocabulary, validated product classes and aggregate counters.
public enum Weekly {
    static let apps = ["Claude","Claude Code","ChatGPT","Codex","Gemini","Copilot","Cursor","Windsurf","Ollama","LM Studio","Amplifier","OpenCode","Qwen","Aider","Safari","Google Chrome","Firefox","Microsoft Edge","Brave Browser","Arc","Xcode","Simulator","Terminal","iTerm2","Visual Studio Code","Code","Docker","Docker Desktop","node","python","python3","Slack","Microsoft Teams","Zoom","Finder","WindowServer","TheGuard"]
    static func product(_ text: String, pattern: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression), range == text.startIndex..<text.endIndex else { return nil }
        return text
    }
    static func hardware(model: String, cpu: String, gpu: String) -> String {
        let machine = product(model, pattern: #"(?:Mac|MacBookPro|MacBookAir|MacBook|MacPro|Macmini|iMac|iMacPro|MacStudio)[0-9]{1,2},[0-9]{1,2}"#) ?? "Mac"
        func chip(_ text: String) -> String {
            if let apple = product(text, pattern: #"Apple M[0-9]{1,2}(?: Pro| Max| Ultra)?"#) { return apple }
            return ["Intel","AMD","NVIDIA","Apple"].first { text.hasPrefix($0) } ?? "unknown"
        }
        return "Apple \(machine) · CPU \(chip(cpu)) · GPU \(chip(gpu))"
    }
    static func machine() -> String {
        func read(_ key: String) -> String {
            var size = 0
            guard sysctlbyname(key, nil, &size, nil, 0) == 0, (1...256).contains(size) else { return "" }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return "" }
            return String(cString: buffer)
        }
        return hardware(model: read("hw.model"), cpu: read("machdep.cpu.brand_string"), gpu: MTLCreateSystemDefaultDevice()?.name ?? "")
    }
    public static func summary(_ samples: [Sample], now: Int = Int(Date().timeIntervalSince1970)) -> String {
        var counts = [String:Int](), days = Set<Int>(), readings = 0, n = 0
        var sums = [0,0,0], peaks = [0,0,0]
        for s in samples where s.t > now - 604800 && s.t <= now && s.e == nil {
            n += 1
            days.insert((now - s.t) / 86400)
            for (i, value) in [s.m,s.c,s.g].enumerated() {
                let n = min(100,max(0,value)); sums[i] += n; peaks[i] = max(peaks[i],n)
            }
            guard let names = s.a?.keys, !names.isEmpty else { continue }
            readings += 1
            for name in Set(names.map({ name in apps.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? "Other" })) {
                counts[name, default: 0] += 1
            }
        }
        var lines = ["Last 7 days · \(days.count) days sampled · \(n) readings", machine()]
        if n > 0 { lines.append("Memory / CPU / GPU (%) · average " + sums.map { String($0 / n) }.joined(separator: "/") + " · peak " + peaks.map(String.init).joined(separator: "/")) }
        if readings > 0 {
            lines.append("Share of \(readings) app samples in memory top 10 (not screen time):")
            lines.append(counts.keys.sorted().map { name in
                let percent = counts[name, default: 0] * 100 / readings
                return name + (percent == 0 ? " <1%" : " \(percent)%")
            }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}
