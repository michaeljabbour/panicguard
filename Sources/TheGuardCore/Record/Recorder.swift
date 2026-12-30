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
    public var u: Int?                     // memory in use as shown, MB. Missing in older records.
    public var e: String?                  // something TheGuard said or did

    public init(_ r: Reading, apps: [Usage]? = nil, event: String? = nil) {
        t = Int(r.time.timeIntervalSince1970); m = 100 - r.freePercent; p = r.pressure; s = Int(r.swapUsed >> 20)
        c = Int(r.cpu); g = Int(r.gpu); h = r.heat; e = event; u = r.usedBytes.map { Int($0 >> 20) }
        a = apps.map { Dictionary($0.sorted { $0.memory > $1.memory }.prefix(10).map { ($0.name, Int($0.memory >> 20)) }, uniquingKeysWith: +) }
    }
    init(t: Int, m: Int, p: Int, s: Int, c: Int, g: Int, h: Int, u: Int?) { self.t = t; self.m = m; self.p = p; self.s = s; self.c = c; self.g = g; self.h = h; self.u = u }
    public var date: Date { Date(timeIntervalSince1970: Double(t)) }
    public static let totalMB = Int(ProcessInfo.processInfo.physicalMemory >> 20)
    /// Memory in use as shown, percent. `m` is what macOS acts on.
    public func used(of totalMB: Int = Sample.totalMB) -> Int { u.map { min(100, Int((Double($0) / Double(max(1, totalMB)) * 100).rounded())) } ?? m }
    public var biggest: (name: String, mb: Int)? { a?.max { $0.value < $1.value }.map { ($0.key, $0.value) } }
}
/// The readings drawn as lines on the time record.
public enum Track: CaseIterable, Sendable { case cpu, gpu, memory }
public extension Sample {
    /// Where a line takes a color: nearly all of it in use, by the same limits as the slowdowns in History. Pressure is macOS's own word for memory.
    func strain(_ t: Track) -> Rag { switch t { case .cpu: return c >= 90 ? .amber : .green; case .gpu: return g >= 90 ? .amber : .green; case .memory: return p >= 4 ? .red : m >= 85 || p >= 2 ? .amber : .green } }
}

/// Remembers the last six weeks or so on this Mac, and nowhere else, so a crash can be explained afterwards.
public final class Recorder: @unchecked Sendable {     // safe from any thread
    let file: URL
    private let ledger: Ledger, lock = NSLock()
    private var synced = Date.distantPast, waiting = Data(), trimmed = Date.distantPast
    private let coder = JSONEncoder()

    public convenience init(folder: URL) { self.init(folder: folder, limit: Keep.readingsMB << 20) }
    init(folder: URL, limit: Int) {
        file = folder.appendingPathComponent("flight.jsonl"); ledger = Ledger(file: file, limit: limit); coder.outputFormatting = [.sortedKeys]
    }

    /// `urgent` forces it onto the disk now, because the next moment may not come.
    public func add(_ s: Sample, urgent: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        guard let d = try? coder.encode(s) else { return }
        waiting.append(d); waiting.append(10)
        // Together, twice a minute, so the disk can stay asleep. Anything unsaved in a crash would have been lost anyway.
        if urgent || Date().timeIntervalSince(synced) >= 30 { save() }
    }
    public func flush() { lock.lock(); save(); lock.unlock() }
    private func save() {
        guard !waiting.isEmpty else { return }
        if ledger.write(waiting, sync: true) || waiting.count > 1 << 20 { waiting.removeAll(keepingCapacity: true) }       // a full disk mustn't fill the memory instead
        synced = Date()
        if synced.timeIntervalSince(trimmed) > 86_400 { trimmed = synced; Keep.trim(folder: file.deletingLastPathComponent()) }
    }

    public func samples(since: Date = .distantPast) -> [Sample] {
        lock.lock(); let unsaved = waiting; lock.unlock()
        let from = Int(since.timeIntervalSince1970.rounded(.up)), c = JSONDecoder()
        return (ledger.files(since: since).map { (try? Data(contentsOf: $0, options: .mappedIfSafe)) ?? Data() } + [unsaved]).flatMap { Self.read($0, from: from, c) }
    }
    /// The lines from `from` on. Lines are in order of time, so it halves its way there instead of reading everything before it.
    static func read(_ d: Data, from: Int, _ c: JSONDecoder) -> [Sample] {
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> [Sample] in
            func start(_ i: Int) -> Int { var i = i; while i > 0, b[i - 1] != 10 { i -= 1 }; return i }
            func end(_ i: Int) -> Int { memchr(b.baseAddress! + i, 10, b.count - i).map { b.baseAddress!.distance(to: UnsafeRawPointer($0)) } ?? b.count }
            var lo = 0, hi = b.count
            while hi - lo > 65_536 { let m = start((lo + hi) / 2); guard m > lo, let s = quick(b, m, end(m), c) else { break }; if s.t < from - 120 { lo = m } else { hi = m } }       // a clock can be put back a little
            var out: [Sample] = [], i = lo
            while i < b.count { let e = end(i); if e > i, let s = quick(b, i, e, c), s.t >= from { out.append(s) }; i = e + 1 }     // a line cut short by a crash is skipped
            return out
        }
    }
    /// Most lines are eight small numbers in a fixed order, which is ten times faster to read by hand. Anything else goes the ordinary way.
    private static func quick(_ b: UnsafeRawBufferPointer, _ a: Int, _ e: Int, _ c: JSONDecoder) -> Sample? {
        var i = a + 1, v: (c: Int?, g: Int?, h: Int?, m: Int?, p: Int?, s: Int?, t: Int?, u: Int?)
        while i + 4 < e, b[a] == 123, b[i] == 34, b[i + 2] == 34, b[i + 3] == 58 {
            let k = b[i + 1]; i += 4; var n = 0, digits = 0
            while i < e, b[i] >= 48, b[i] <= 57, digits < 16 { n = n * 10 + Int(b[i] - 48); i += 1; digits += 1 }
            guard digits > 0, i < e, b[i] == 44 || b[i] == 125 else { break }
            switch k { case 99: v.c = n; case 103: v.g = n; case 104: v.h = n; case 109: v.m = n; case 112: v.p = n; case 115: v.s = n; case 116: v.t = n; case 117: v.u = n; default: break }
            if b[i] == 125 { guard i == e - 1, let c = v.c, let g = v.g, let h = v.h, let m = v.m, let p = v.p, let s = v.s, let t = v.t else { break }; return Sample(t: t, m: m, p: p, s: s, c: c, g: g, h: h, u: v.u) }
            i += 1
        }
        return try? c.decode(Sample.self, from: Data(bytes: b.baseAddress! + a, count: e - a))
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
    public static func report(_ all: [Sample], totalMB: Int = Sample.totalMB) -> String {
        let r = all.filter { $0.e == nil }
        guard let a = r.first, let b = r.last else { return "Nothing recorded for that time." }
        func line(_ n: String, _ k: (Sample) -> Int) -> String {
            let v = r.map(k)
            return n.padding(toLength: 10, withPad: " ", startingAt: 0) + spark(v) + "  now \(v.last!)%, highest \(v.max()!)%"
        }
        var peak: [String: Int] = [:]
        for s in r { for (k, v) in s.a ?? [:] { peak[k] = max(peak[k] ?? 0, v) } }
        let f = Date.FormatStyle(date: .abbreviated, time: .shortened)
        var out = ["\(a.date.formatted(f)) to \(b.date.formatted(f)), \(r.count) readings", "",
                   line("Memory") { $0.used(of: totalMB) }, line("Processor") { $0.c }, line("Graphics") { $0.g },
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
