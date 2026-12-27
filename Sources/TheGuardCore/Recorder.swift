import Darwin
import Foundation

/// One line of the flight recorder. Short keys keep a day's record near a megabyte.
public struct Sample: Codable, Equatable, Sendable {
    public var t: Int                      // seconds since 1970
    public var m: Int                      // memory used, percent
    public var p: Int                      // memory pressure as macOS reports it: 1, 2 or 4
    public var s: Int                      // swapped to disk, MB
    public var c: Int                      // processor, percent
    public var g: Int                      // graphics, percent
    public var h: Int                      // heat, 0...3
    public var a: [String: Int]?           // biggest apps by memory, MB. Names only, never paths or documents.
    public var e: String?                  // something TheGuard said or did

    public init(_ r: Reading, apps: [Usage]? = nil, event: String? = nil) {
        t = Int(r.time.timeIntervalSince1970); m = 100 - r.freePercent; p = r.pressure; s = Int(r.swapUsed >> 20)
        c = Int(r.cpu); g = Int(r.gpu); h = r.heat; e = event
        a = apps.map { Dictionary($0.sorted { $0.memory > $1.memory }.prefix(5).map { ($0.name, Int($0.memory >> 20)) }, uniquingKeysWith: +) }
    }
    public var date: Date { Date(timeIntervalSince1970: Double(t)) }
    public var biggest: (name: String, mb: Int)? { a?.max { $0.value < $1.value }.map { ($0.key, $0.value) } }
}

/// Remembers the last few days on this Mac, and nowhere else, so a crash can be explained afterwards.
public final class Recorder: @unchecked Sendable {     // written from one queue; reading is safe from any
    let file: URL, older: URL, limit: Int
    private var handle: FileHandle?
    private var synced = Date.distantPast, waiting = Data()
    private let coder = JSONEncoder()

    public init(folder: URL, limit: Int = 4 << 20) {
        file = folder.appendingPathComponent("flight.jsonl"); older = folder.appendingPathComponent("flight.1.jsonl"); self.limit = limit
        coder.outputFormatting = [.sortedKeys]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `urgent` forces it onto the disk now, because the next moment may not come.
    public func add(_ s: Sample, urgent: Bool = false) {
        guard let d = try? coder.encode(s) else { return }
        waiting.append(d); waiting.append(10)
        // Together, twice a minute, so the disk can stay asleep. Anything unsaved in a crash would have been lost anyway.
        if urgent || Date().timeIntervalSince(synced) >= 30 { flush() }
    }
    public func flush() {
        guard !waiting.isEmpty else { return }
        if handle == nil {
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            handle = try? FileHandle(forWritingTo: file)
        }
        guard let h = handle, let end = try? h.seekToEnd() else { handle = nil; return }
        try? h.write(contentsOf: waiting); waiting.removeAll(keepingCapacity: true); fsync(h.fileDescriptor); synced = Date()
        if end > limit {
            try? h.close(); handle = nil
            try? FileManager.default.removeItem(at: older); try? FileManager.default.moveItem(at: file, to: older)
        }
    }

    public func samples(since: Date = .distantPast) -> [Sample] {
        let d = JSONDecoder(), from = since.timeIntervalSince1970, unsaved = waiting
        return [older, file, nil].flatMap { u -> [Sample] in
            guard let t = u == nil ? unsaved : try? Data(contentsOf: u!) else { return [] }
            return t.split(separator: 10).compactMap { try? d.decode(Sample.self, from: $0) }     // a line cut short by a crash is skipped
        }.filter { Double($0.t) >= from }
    }

    /// The last thing recorded before the Mac went down, and the biggest app at the time.
    public func before(_ boot: Date, within: Double = 900) -> Sample? {
        let all = samples(since: boot.addingTimeInterval(-within)).filter { $0.date < boot }
        guard var last = all.last(where: { $0.e == nil }) else { return nil }
        if last.a == nil { last.a = all.last { $0.a != nil }?.a }
        return last
    }
    public static func bootTime() -> Date {
        var t = timeval(), n = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &t, &n, nil, 0) == 0 ? Date(timeIntervalSince1970: Double(t.tv_sec)) : .distantPast
    }

    // MARK: reading it back

    public static func spark(_ v: [Int], width: Int = 60) -> String {
        guard !v.isEmpty else { return "" }
        let bars = Array("▁▂▃▄▅▆▇█"), n = min(width, v.count)
        return String((0..<n).map { i in     // the highest value in each slice, so spikes are never averaged away
            let top = v[(i * v.count / n)..<max(i * v.count / n + 1, (i + 1) * v.count / n)].max()!
            return bars[min(7, max(0, top * 8 / 101))]
        })
    }
    public static func report(_ all: [Sample]) -> String {
        let r = all.filter { $0.e == nil }
        guard let a = r.first, let b = r.last else { return "Nothing recorded for that time." }
        func line(_ n: String, _ k: KeyPath<Sample, Int>) -> String {
            let v = r.map { $0[keyPath: k] }
            return n.padding(toLength: 10, withPad: " ", startingAt: 0) + spark(v) + "  now \(v.last!)%, highest \(v.max()!)%"
        }
        var peak: [String: Int] = [:]
        for s in r { for (k, v) in s.a ?? [:] { peak[k] = max(peak[k] ?? 0, v) } }
        let f = Date.FormatStyle(date: .abbreviated, time: .shortened)
        var out = ["\(a.date.formatted(f)) to \(b.date.formatted(f)), \(r.count) readings", "",
                   line("Memory", \.m), line("Processor", \.c), line("Graphics", \.g),
                   "Heat      highest: \(["normal", "warm", "hot", "too hot"][min(3, max(0, r.map(\.h).max()!))])",
                   "Swap      highest: \(Words.size(UInt64(max(0, r.map(\.s).max()!)) << 20))", "",
                   "Biggest apps at their peak: " + peak.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \(Words.size(UInt64($0.value) << 20))" }.joined(separator: ", ")]
        let e = all.filter { $0.e != nil }.suffix(20)
        if !e.isEmpty { out += [""] + e.map { "\($0.date.formatted(f))  \($0.e!)" } }
        return out.joined(separator: "\n")
    }
    /// For sharing: "App 1", "App 2" instead of names, and no messages.
    public static func anonymous(_ all: [Sample]) -> [Sample] {
        var ids: [String: String] = [:]
        return all.filter { $0.e == nil }.map { s in
            var s = s
            s.a = s.a.map { Dictionary(uniqueKeysWithValues: $0.sorted { $0.key < $1.key }.map { k, v in
                let n = ids[k] ?? "App \(ids.count + 1)"; ids[k] = n; return (n, v) }) }
            return s
        }
    }
}
