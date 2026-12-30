import Darwin
import Foundation

/// One of the reports macOS leaves in its DiagnosticReports folders, sorted by what it means to a person.
public struct Diagnostic: Identifiable, Equatable, Sendable {
    public enum Kind: Int, Comparable, Sendable, CaseIterable {
        case macCrash, suddenRestart, outOfMemory, appCrash, hiccup, overLimit, heavyDisk, heavyProcessor, restart, other
        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
        /// The whole Mac went down, whether or not macOS could write why.
        public var wholeMac: Bool { self <= .suddenRestart }
        public var crashed: Bool { wholeMac || self == .appCrash }
        /// Worth a person's time. Everything else is macOS taking notes.
        public var matters: Bool { self <= .appCrash }
    }
    public var id: String { file }
    public var file: String, date: Date, kind: Kind
    public var name: String              // what a person would call it
    public var program: String           // what macOS calls it
    public var amount: String?           // "2.1 GB", "90 seconds"
    public var span: Int?                // seconds
    public var startup: StartupFailure?
    public var stopped = false           // macOS stepped in
    public var faults = false            // a restart the hardware forced

    public init(file: String, date: Date, kind: Kind, name: String, program: String, amount: String? = nil, span: Int? = nil) {
        self.file = file; self.date = date; self.kind = kind; self.name = name; self.program = program; self.amount = amount; self.span = span
    }

    public static let folders = ["/Library/Logs/DiagnosticReports", NSHomeDirectory() + "/Library/Logs/DiagnosticReports"]

    /// Where TheGuard keeps its own copies of Mac crash reports. Cleaning apps delete the originals, often before anyone has read them.
    public static let kept = Place.folder.appendingPathComponent("crashes").path
    @discardableResult public static func keep(from: String = folders[0], to: String = kept, most: Int = 10) -> Int {
        let fm = FileManager.default; var n = 0
        for f in ((try? fm.contentsOfDirectory(atPath: from)) ?? []) where f.hasSuffix(".panic") && !f.hasPrefix(".") && !fm.fileExists(atPath: to + "/" + f) {
            try? fm.createDirectory(atPath: to, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if (try? fm.copyItem(atPath: from + "/" + f, toPath: to + "/" + f)) != nil { n += 1; chmod(to + "/" + f, 0o600) }
        }
        let all = ((try? fm.contentsOfDirectory(atPath: to)) ?? []).compactMap { f in ((try? fm.attributesOfItem(atPath: to + "/" + f))?[.modificationDate] as? Date).map { (f, $0) } }.sorted { $0.1 > $1.1 }
        for (f, _) in all.dropFirst(most) { try? fm.removeItem(atPath: to + "/" + f) }; return n
    }

    public static func all(in folders: [String] = folders + [kept], since: Date = .distantPast) -> [Diagnostic] {
        let fm = FileManager.default; var seen: Set<String> = []
        return sudden(folders.flatMap { d -> [Diagnostic] in
            ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") }.compactMap { n in
                let p = d + "/" + n
                guard ["ips", "diag", "panic", "crash", "hang", "spin"].contains((n as NSString).pathExtension),
                      let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, m >= since,
                      let h = FileHandle(forReadingAtPath: p) else { return nil }
                defer { try? h.close() }
                var t = String(decoding: (try? h.read(upToCount: 6000)) ?? Data(), as: UTF8.self)     // the start says enough...
                if n.hasPrefix("JetsamEvent"), let rest = try? h.readToEnd() { t += String(decoding: rest, as: UTF8.self) }     // ...except here
                if n.hasSuffix(".ips"), t.prefix(1536).contains("309"),
                   let rest = try? h.read(upToCount: 524288) { t += String(decoding: rest, as: UTF8.self) }
                return parse(t, file: p, date: m)
            }
        }.filter { $0.date >= since && seen.insert(($0.file as NSString).lastPathComponent).inserted }).sorted { $0.date > $1.date }
    }

    /// macOS notes every restart it didn't ask for. After a crash it writes the crash report in the same minutes, and the note adds nothing. A note alone is the only trace of a Mac that went down too fast to say why, or whose crash report was cleaned away.
    static func sudden(_ all: [Diagnostic]) -> [Diagnostic] {
        let told = all.filter { $0.kind == .macCrash }.map(\.date)
        return all.map { d in
            guard d.kind == .restart, d.faults, !told.contains(where: { abs($0.timeIntervalSince(d.date)) < 900 }) else { return d }
            var x = d; x.kind = .suddenRestart; return x
        }
    }
    /// When the report says it happened. The file's own date moves when macOS files the report again, sometimes a day later.
    static func stamp(_ s: String?) -> Date? {
        guard let s else { return nil }; let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for k in ["yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss Z"] { f.dateFormat = k; if let d = f.date(from: s) { return d } }; return nil
    }

    public static func parse(_ text: String, file: String, date: Date) -> Diagnostic {
        let head = (text.split(separator: "\n", maxSplits: 1).first.map { Data($0.utf8) }).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func field(_ k: String) -> String? {
            for l in text.split(separator: "\n").prefix(60) where l.hasPrefix(k + ":") { return l.dropFirst(k.count + 1).trimmingCharacters(in: .whitespaces) }
            return nil
        }
        let base = (file as NSString).lastPathComponent
        let named: String? = (head["app_name"] as? String) ?? (head["name"] as? String), start: String = String(base.prefix { $0 != "_" && $0 != "-" })
        let program: String = field("Command") ?? named ?? start
        let path = field("Path") ?? ""
        var d = Diagnostic(file: file, date: date, kind: .other, name: friendly(program, path), program: program)
        switch head["bug_type"] as? String {
        case "210": d.kind = .macCrash; d.name = "macOS"
        case "298": d.name = "macOS"
            // The same report covers the whole Mac running short and one program passing its own limit. Only the first matters.
            d.kind = ["vm-pageshortage", "vm-compressor", "vm-thrashing", "zone-map"].contains { text.contains("\"reason\" : \"" + $0) } ? .outOfMemory : .overLimit
        case "115": d.kind = .restart; d.name = "macOS"; d.faults = !(field("Boot faults") ?? "").isEmpty; d.date = stamp(head["timestamp"] as? String) ?? date
        case "309": d.kind = (head["is_simulated"] as? Int ?? 0) == 1 ? .hiccup : .appCrash; d.date = stamp(head["timestamp"] as? String) ?? date
        default:
            let e = field("Event") ?? ""
            if e.contains("disk writes") {
                d.kind = .heavyDisk
                d.amount = field("Writes caused").flatMap(bytes)
            } else if e.contains("cpu") {
                d.kind = .heavyProcessor; d.amount = field("CPU used").flatMap { Int($0.prefix { $0.isNumber }) }.map { "\($0) seconds" }
            }
        }
        if d.kind == .appCrash {
            d.startup = StartupFailure.parse(text, program: program, version: head["app_version"] as? String)
        }
        d.span = field("Duration").flatMap { Double($0.prefix { $0.isNumber || $0 == "." }) }.map { Int($0) }
        if let a = field("Action taken") { d.stopped = a.lowercased() != "none" }
        return d
    }

    static func bytes(_ s: String) -> String? {
        let p = s.split(separator: " ")
        guard p.count >= 2, let n = Double(p[0]), let u = ["KB": 1024.0, "MB": 1_048_576, "GB": 1_073_741_824, "TB": 1_099_511_627_776][String(p[1])] else { return nil }
        return Words.size(UInt64(n * u))
    }

    /// Background parts of macOS, by the job they do.
    static let jobs: [(String, [String])] = [
        ("Spotlight search", ["mds", "mdworker", "mdsync", "spotlight", "corespotlight", "knowledgeconstruction"]),
        ("Photos", ["photolibraryd", "photoanalysisd", "mediaanalysisd"]),
        ("Siri", ["siri", "assistantd", "suggestd"]),
        ("The system log", ["logd"]), ("Graphics", ["MTLCompiler", "WindowServer"]),
        ("Software updates", ["mobileassetd", "softwareupdate", "SetStoreUpdate"]),
        ("iCloud", ["cloudd", "bird", "fileproviderd"]), ("Text formatting", ["nsattributedstring"]),
    ]
    static func friendly(_ program: String, _ path: String) -> String {
        if Processes.bundle(path) != nil, !path.hasPrefix("/System/") { return Processes.name(path) }
        return jobs.first { $0.1.contains { program.lowercased().hasPrefix($0.lowercased()) } }?.0 ?? Processes.tidy(program)
    }
}

/// What crashed on one day: the whole Mac, apps, or both. They are drawn and told apart.
public struct CrashDay: Equatable, Sendable {
    public var mac = 0, sudden = 0, apps = 0
    public init(mac: Int = 0, sudden: Int = 0, apps: Int = 0) { self.mac = mac; self.sudden = sudden; self.apps = apps }
    public var whole: Bool { mac + sudden > 0 }
    /// Under the day, short. Nil when that didn't happen.
    public var macWords: String? { mac + sudden == 0 ? nil : (mac > 0 ? "Mac crashed" : "Mac restarted") + (mac + sudden > 1 ? " " + Words.times(mac + sudden) : "") }
    public var appWords: String? { apps == 0 ? nil : apps == 1 ? "1 app crash" : "\(apps) app crashes" }
    public var words: String {
        var w: [String] = []; if mac > 0 { w.append("your Mac crashed" + (mac > 1 ? " " + Words.times(mac) : "")) }
        if sudden > 0 { w.append("your Mac restarted without warning" + (sudden > 1 ? " " + Words.times(sudden) : "")) }; if let a = appWords { w.append(a) }
        return w.isEmpty ? "no crashes" : w.joined(separator: ", ")
    }
    /// Seven days, 0 for today. `back` says how many days ago each was.
    public static func week(_ all: [(kind: Diagnostic.Kind, back: Int)]) -> [Int: CrashDay] {
        all.reduce(into: [:]) { o, d in
            guard d.kind.crashed, (0..<7).contains(d.back) else { return }
            switch d.kind { case .macCrash: o[d.back, default: CrashDay()].mac += 1; case .suddenRestart: o[d.back, default: CrashDay()].sudden += 1; default: o[d.back, default: CrashDay()].apps += 1 }
        }
    }
}

/// The same thing happening to the same app, told once.
public struct DiagnosticGroup: Identifiable, Equatable, Sendable {
    public var id: String { latest.kind.wholeMac ? latest.file : "\(latest.kind)|\(latest.name)" }
    public var all: [Diagnostic]
    public var latest: Diagnostic { all[0] }

    public static func from(_ d: [Diagnostic]) -> [DiagnosticGroup] {
        var g: [String: [Diagnostic]] = [:], order: [String] = []
        for x in d.sorted(by: { $0.date > $1.date }) {
            let k = x.kind.wholeMac ? x.file : "\(x.kind)|\(x.name)"
            if g[k] == nil { order.append(k) }; g[k, default: []].append(x)
        }
        return order.map { DiagnosticGroup(all: g[$0]!) }
    }
}

public extension Words {
    static func times(_ n: Int) -> String { n == 1 ? "once" : n == 2 ? "twice" : "\(n) times" }
    static func span(_ s: Int) -> String { s < 90 ? "\(s) seconds" : s < 5400 ? "\(Int((Double(s) / 60).rounded())) minutes" : "\(Int((Double(s) / 3600).rounded())) hours" }

    static func summary(_ d: [Diagnostic]) -> Message {
        let mac = d.filter { $0.kind == .macCrash }.count, app = d.filter { $0.kind == .appCrash }.count, low = d.filter { $0.kind == .outOfMemory }.count, sudden = d.filter { $0.kind == .suddenRestart }.count
        let notes = d.filter { !$0.kind.matters }.count
        var parts: [String] = []
        if sudden > 0, mac > 0 { parts.append("It also restarted without warning \(times(sudden)).") }
        if low > 0 { parts.append("It ran short of memory \(times(low)).") }
        if app > 0 { parts.append("Apps crashed \(times(app)).") }
        if notes > 0 { parts.append("The other \(notes == 1 ? "report is a routine note" : "\(notes) reports are routine notes") you can ignore.") }
        return Message(mac == 0 && sudden > 0 ? "Your Mac restarted without warning \(times(sudden))" : mac == 0 ? "Your Mac hasn't crashed" : "Your Mac crashed \(times(mac))", parts.isEmpty ? "macOS has nothing to report." : parts.joined(separator: " "))
    }
    static func explain(_ g: DiagnosticGroup) -> Message {
        let d = g.latest, n = g.all.count, often = n > 1 ? " This happened \(times(n)); the numbers are from the latest." : ""
        if let detail = g.startupSummary(samples: []) {
            return Message("\(d.name) crashed at startup", detail)
        }
        switch d.kind {
        case .macCrash: return Message("Your Mac crashed", "macOS itself failed, and the Mac restarted. One crash is usually a bug in macOS. If it keeps happening, install macOS updates and run Apple Diagnostics.")
        case .suddenRestart: return Message("Your Mac restarted without warning", "It went down without shutting down first, and there is no crash report to say why. A loss of power, holding the power button, or a crash too sudden to record can do that. If it keeps happening, install macOS updates and run Apple Diagnostics.")
        case .outOfMemory: return Message("Memory ran short", "macOS closed background programs to free some. Apps with your work in them are closed last.\(n > 1 ? " This happened \(times(n))." : "")")
        case .overLimit: return Message("A background program was closed", "It went over the memory limit macOS sets for it. Your Mac had enough memory, and macOS restarts these when they're needed.\(n > 1 ? " This happened \(times(n))." : "")")
        case .appCrash: return Message("\(d.name) crashed" + (n > 1 ? " \(times(n))" : ""), "Only \(d.name) was affected, not your Mac. Open it again. An update for it may help.")
        case .hiccup: return Message("\(d.name) hit a small problem", "It reported a fault to its makers and carried on. Nothing closed.\(n > 1 ? " This happened \(times(n))." : "")")
        case .heavyDisk:
            return Message("\(d.name) wrote a lot to disk", "\(d.amount ?? "A lot") in \(d.span.map(span) ?? "a while"). macOS makes a note when a program does this. \(d.stopped ? "macOS stopped it." : "It was left running, and nothing is broken.")\(often)")
        case .heavyProcessor:
            return Message("\(d.name) worked the processor hard", "\(d.amount ?? "A lot") of processor time in \(d.span.map(span) ?? "a while"). \(d.stopped ? "macOS stopped it." : "It was left running, and nothing is broken.")\(often)")
        case .restart: return Message("The restart was logged", "A record that the Mac restarted unexpectedly. It goes with a crash or a loss of power.")
        case .other: return Message("\(d.name) left a report", "TheGuard doesn't recognise this kind. The full text is below.")
        }
    }
}
