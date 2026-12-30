import Darwin
import Foundation

/// How much of the disk TheGuard may use: 110 MB for everything it keeps. The oldest goes first.
public enum Keep {
    public static let readingsMB = 60, crashesMB = 20, turnsMB = 15, sessionsMB = 10, logsMB = 5       // turns: agents' bids and decisions
    enum Share: CaseIterable { case readings, crashes, turns, sessions, logs, state
        var limit: Int { switch self { case .readings: return Keep.readingsMB << 20; case .crashes: return Keep.crashesMB << 20; case .turns: return Keep.turnsMB << 20; case .sessions: return Keep.sessionsMB << 20; case .logs: return Keep.logsMB << 20; case .state: return .max } }
        static func of(_ path: String) -> Share {
            let p = path.split(separator: "/"), n = p.last.map(String.init) ?? "", top = p.count > 1 ? String(p[0]) : ""
            return top == "crashes" ? .crashes : top == "logs" || n.hasSuffix(".log") ? .logs : !n.hasSuffix(".jsonl") ? .state : top.isEmpty && n.hasPrefix("flight.") ? .readings : top.isEmpty && n.hasPrefix("sessions.") ? .sessions : .turns
        }
    }
    struct File { var url: URL, share: Share, bytes: Int, date: Date }
    /// This folder and the ones directly inside it, and no further.
    static func files(in folder: URL) -> [File] {
        let fm = FileManager.default, keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        func look(_ d: URL, _ pre: String) -> [File] {
            ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: Array(keys))) ?? []).flatMap { u -> [File] in
                guard let v = try? u.resourceValues(forKeys: keys) else { return [] }
                if v.isDirectory == true { return pre.isEmpty ? look(u, u.lastPathComponent + "/") : [] }
                return v.isRegularFile == true ? [File(url: u, share: .of(pre + u.lastPathComponent), bytes: v.fileSize ?? 0, date: v.contentModificationDate ?? .distantPast)] : []
            }
        }
        return look(folder, "")
    }
    public static func bytes(in folder: URL = Place.folder) -> Int { files(in: folder).reduce(0) { $0 + $1.bytes } }
    /// Brings every share back under its limit. The small files that say what is happening now (what is paused, who has been met) are never removed, so they come out of the logs' share.
    @discardableResult public static func trim(folder: URL = Place.folder) -> Int {
        let all = files(in: folder), state = all.filter { $0.share == .state }.reduce(0) { $0 + $1.bytes }; var gone = 0
        for s in Share.allCases where s != .state {
            let mine = all.filter { $0.share == s }.sorted { $0.date < $1.date }, limit = s == .logs ? max(0, s.limit - state) : s.limit
            var sum = mine.reduce(0) { $0 + $1.bytes }
            for f in mine where sum > limit { if (try? FileManager.default.removeItem(at: f.url)) != nil { sum -= f.bytes; gone += 1 } }
        }
        return gone
    }
}

/// A list of facts on disk, one JSON object to a line, that never outgrows its limit. It is kept in sixteen pieces, so letting go of the oldest loses little.
public final class Ledger: @unchecked Sendable {
    public let file: URL
    let limit: Int
    private let lock = NSLock(), coder: JSONEncoder
    private var handle: FileHandle?, size = 0

    public convenience init(file: URL, limitMB: Double) { self.init(file: file, limit: Int(limitMB * 1_048_576)) }
    init(file: URL, limit: Int) {
        self.file = file; self.limit = limit; coder = JSONEncoder(); coder.outputFormatting = [.sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    /// Adds one line. Returns false if it couldn't be saved.
    @discardableResult public func add<T: Encodable>(_ x: T) -> Bool { lock.lock(); defer { lock.unlock() }; guard var d = try? coder.encode(x) else { return false }; d.append(10); return put(d, sync: false) }
    /// Whole lines, each already ending in a newline. `sync` waits until they are on the disk.
    @discardableResult func write(_ d: Data, sync: Bool) -> Bool { lock.lock(); defer { lock.unlock() }; return put(d, sync: sync) }

    private func put(_ d: Data, sync: Bool) -> Bool {
        var s = stat(); if let h = handle, fstat(h.fileDescriptor, &s) != 0 || s.st_nlink == 0 { try? h.close(); handle = nil }       // someone deleted it while we were writing
        if handle == nil, !open() { return false }
        if size > 0, size + d.count > limit / 16 { roll(d.count); if handle == nil, !open() { return false } }
        guard let h = handle, (try? h.write(contentsOf: d)) != nil else { handle = nil; return false }
        size += d.count; if sync { fsync(h.fileDescriptor) }; return true
    }
    private func open() -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let h = try? FileHandle(forUpdating: file), let end = try? h.seekToEnd() else { return false }
        handle = h; size = Int(end)
        // A line cut short by a crash would swallow the next one.
        if end > 0, (try? h.seek(toOffset: end - 1)) != nil, let last = try? h.read(upToCount: 1), last != Data([10]) { try? h.write(contentsOf: Data([10])); size += 1 }
        return true
    }
    private func roll(_ coming: Int) {
        try? handle?.close(); handle = nil
        let old = pieces(), n = max(Int(Date().timeIntervalSince1970), (old.last?.0 ?? 0) + 1), fm = FileManager.default
        try? fm.moveItem(at: file, to: stem.appendingPathExtension("\(n)").appendingPathExtension("jsonl"))
        var all = pieces(), sum = all.reduce(0) { $0 + $1.2 }
        while sum + max(coming, limit / 16) > limit, let f = all.first { try? fm.removeItem(at: f.1); sum -= f.2; all.removeFirst() }
    }
    private var stem: URL { file.deletingPathExtension() }
    /// Finished pieces, oldest first: name.1.jsonl from older versions, then name.<when it ended>.jsonl.
    private func pieces() -> [(Int, URL, Int)] {
        let d = file.deletingLastPathComponent(), pre = stem.lastPathComponent + "."
        return ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).compactMap { f in
            guard f.hasPrefix(pre), f.hasSuffix(".jsonl"), let n = Int(f.dropFirst(pre.count).dropLast(6)) else { return nil }
            let u = d.appendingPathComponent(f); return (n, u, ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int) ?? 0)
        }.sorted { $0.0 < $1.0 }
    }
    /// Every piece that could hold something newer than `since`, oldest first.
    public func files(since: Date = .distantPast) -> [URL] {
        (pieces().map(\.1) + [file]).filter { u in ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date).map { $0 >= since } ?? false }
    }
    /// Lines that can't be read are skipped.
    public func read<T: Decodable>(_ type: T.Type, since: Date = .distantPast) -> [T] {
        let c = JSONDecoder(); return files(since: since).flatMap { u in ((try? Data(contentsOf: u)) ?? Data()).split(separator: 10).compactMap { try? c.decode(T.self, from: $0) } }
    }
}
