import Foundation

/// A kernel panic macOS recorded.
public struct PanicReport: Equatable {
    public var file: String
    public var date: Date
    public var process: String?
    public var summary: String
    public init(file: String, date: Date, process: String?, summary: String) {
        self.file = file; self.date = date; self.process = process; self.summary = summary
    }

    public static func parse(_ text: String, file: String, date: Date) -> PanicReport? {
        guard text.contains("panicString") else { return nil }
        func first(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r]).trimmingCharacters(in: .whitespaces)
        }
        let name = first(#"Panicked task [^:]+:[^:]+: pid \d+: ([^\\\n"]+)"#)
        let why = first(#"panic\(cpu \d+ caller [^)]+\): ([^\\\n"(]+)"#) ?? "Unknown reason"
        return PanicReport(file: file, date: date, process: name, summary: why)
    }

    /// When it happened. The file is written after the restart, which can be hours later.
    public static func time(ofFile f: String) -> Date? {
        guard f.hasSuffix(".panic"), let t = try? String(contentsOfFile: f, encoding: .utf8), let r = t.range(of: "panicTimeInSecsAndUsecs") else { return nil }
        return Double(t[r.upperBound...].prefix(60).drop { !$0.isNumber }.prefix { $0.isNumber }).map { Date(timeIntervalSince1970: $0) }
    }

    public static func latest(in dir: String = "/Library/Logs/DiagnosticReports") -> PanicReport? {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".panic") && !$0.hasPrefix(".") }
            .map { dir + "/" + $0 }
            .compactMap { p in ((try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date).map { (p, $0) } }
        guard let f = files.max(by: { $0.1 < $1.1 }), let t = try? String(contentsOfFile: f.0, encoding: .utf8) else { return nil }
        return parse(t, file: f.0, date: time(ofFile: f.0) ?? f.1)
    }
}

/// macOS can keep sending screen frames to an app that has quit. It wastes power and floods the log.
public enum CaptureLeak {
    public static func errorsInLastTenSeconds() -> Int {
        let s = Processes.run("/usr/bin/log", ["show", "--last", "10s", "--style", "compact", "--predicate",
            "process == \"replayd\" AND eventMessage CONTAINS \"Client terminated the queue\""])
        return s.components(separatedBy: "Client terminated the queue").count - 1
    }
    public static func reset() { _ = Processes.run("/usr/bin/killall", ["replayd"]) }
}
