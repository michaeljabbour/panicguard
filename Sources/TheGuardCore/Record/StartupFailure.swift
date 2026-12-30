import Foundation

/// Keep just the classification. Never forward crash report contents to an agent.
public struct StartupFailure: Equatable, Sendable {
    public var launcher: String?
    public var metal: Bool
    public var captured: Date
    public var signal: String
    public var olderBlender: Bool

    static func parse(_ text: String, program: String, version: String?) -> Self? {
        guard let line = text.firstIndex(of: "\n"),
              let obj = try? JSONSerialization.jsonObject(with: Data(text[text.index(after: line)...].utf8)) as? [String: Any],
              let start = obj["procLaunch"] as? String, let end = obj["captureTime"] as? String,
              let cause = obj["exception"] as? [String: Any], let signal = cause["signal"] as? String,
              ["SIGSEGV","SIGBUS","SIGABRT","SIGILL","SIGTRAP"].contains(signal) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        guard let a = format.date(from: start), let b = format.date(from: end),
              (0...10).contains(b.timeIntervalSince(a)) else { return nil }
        let known = ["codex":"Codex", "claude":"Claude", "antigravity":"Antigravity",
                     "chatgpt":"ChatGPT", "cursor":"Cursor", "amplifier":"Amplifier", "gemini":"Gemini"]
        let parent = (obj["parentProc"] as? String ?? "").lowercased()
        var metal = false
        if program.lowercased() == "blender", signal == "SIGSEGV",
           let index = obj["faultingThread"] as? Int,
           let threads = obj["threads"] as? [[String: Any]], threads.indices.contains(index),
           let frames = threads[index]["frames"] as? [[String: Any]] {
            let symbols = frames.prefix(16).compactMap { $0["symbol"] as? String }
            metal = ["supports_barycentric_whitelist", "metal_is_supported", "WM_init"].allSatisfy { part in
                symbols.contains { $0.contains(part) }
            }
        }
        let older = version.map { $0.compare("5.3.0", options: .numeric) == .orderedAscending } ?? false
        return Self(launcher: known[parent], metal: metal, captured: b, signal: signal, olderBlender: older)
    }

    public var explanation: String {
        var parts = [launcher.map { "\($0) launched this process." } ?? "The process stopped within ten seconds of launch."]
        if metal {
            parts.append("Blender crashed while checking Metal graphics support. A restricted launch can leave it without a GPU.")
            if olderBlender { parts.append("Blender 5.3.0 includes a fix for a missing Metal device.") }
        } else { parts.append("Startup failed (\(signal)).") }
        return parts.joined(separator: " ")
    }
}

public extension DiagnosticGroup {
    var similar: Int {
        guard let latestFailure = latest.startup else { return 0 }
        return all.filter {
            guard let f = $0.startup else { return false }
            return f.launcher == latestFailure.launcher && f.metal == latestFailure.metal &&
                f.signal == latestFailure.signal && abs(f.captured.timeIntervalSince(latestFailure.captured)) <= 3600
        }.count
    }

    func startupSummary(samples: [Sample]) -> String? {
        guard let failure = latest.startup else { return nil }
        var detail = failure.explanation
        let nearby = samples.filter { abs($0.date.timeIntervalSince(failure.captured)) <= 10 && $0.e == nil }
        if !nearby.isEmpty {
            detail += nearby.allSatisfy { $0.p == 1 } ? " Memory pressure was normal in nearby samples." :
                " Memory pressure was elevated in nearby samples."
        }
        if similar > 1 { detail += " \(similar) similar launches failed within an hour. Check the launch environment before retrying." }
        return detail
    }
}
