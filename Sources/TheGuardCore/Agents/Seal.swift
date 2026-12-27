import CryptoKit
import Foundation

/// Notices when the settings, the rubric or the record are changed by anyone but TheGuard, while it runs and across restarts.
///
/// It keeps what each looked like when TheGuard last wrote it. Our own changes go through here (or, for settings, are announced by macOS inside this process and by nobody else), so they never count.
/// It is not a lock: a program running as you could rewrite the seal as well. It notices, and says so.
/// Only settings that loosen or tighten protection are watched. The colour of a window isn't worth an alarm.
public final class Seal: @unchecked Sendable {
    public enum Part: String, Codable, Sendable, CaseIterable { case settings, rubric, record }
    struct Sum: Codable, Equatable { var size: Int, sha: String }
    struct Kept: Codable { var seen: Int, settings: [String: String], rubric: String, rubricBefore: String? = nil, record: Sum, before: Sum?, changed: Set<Part> }

    private let folder: URL, read: () -> [String: String], limit: Int, now: () -> Int
    private let lock = NSRecursiveLock()
    private var kept = Kept(seen: 0, settings: [:], rubric: "", record: Sum(size: 0, sha: ""), before: nil, changed: [])
    private var hash = SHA256(), size = 0, marks: [String: Mark] = [:], doubt: [String: String]?, sealed = Data(), closed = false
    public private(set) var rubric = Rubric.shipped
    /// The last seven days of it, in memory.
    public private(set) var minutes: [Minute] = []

    public init(folder: URL, limit: Int = 4 << 20, settings: @escaping () -> [String: String], now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }) {
        self.folder = folder; read = settings; self.limit = limit; self.now = now
        lock.lock(); defer { lock.unlock() }; open()
    }
    /// What was changed from outside and not yet looked at by the person.
    public var changed: Set<Part> { lock.lock(); defer { lock.unlock() }; return kept.changed }

    /// These settings as they are on disk, whatever this process was started with. A dash means never set.
    public static func settings(_ keys: [String], in app: String? = nil) -> [String: String] {
        let a = app.map { $0 as CFString } ?? kCFPreferencesCurrentApplication
        return keys.reduce(into: [:]) { $0[$1] = CFPreferencesCopyValue($1 as CFString, a, kCFPreferencesCurrentUser, kCFPreferencesAnyHost).map { "\($0)" } ?? "-" }
    }

    // MARK: files

    private struct Mark: Equatable { var node: UInt64, size: Int64, at: Int, ns: Int }
    private func url(_ n: String) -> URL { folder.appendingPathComponent(n) }
    private func mark(_ n: String) -> Mark? { var s = stat(); return stat(url(n).path, &s) == 0 ? Mark(node: s.st_ino, size: s.st_size, at: s.st_mtimespec.tv_sec, ns: s.st_mtimespec.tv_nsec) : nil }
    private func data(_ n: String) -> Data? { try? Data(contentsOf: url(n)) }
    @discardableResult private func write(_ d: Data, _ n: String) -> Bool { let ok = (try? d.write(to: url(n), options: .atomic)) != nil; chmod(url(n).path, 0o600); marks[n] = mark(n); return ok }
    private static let rubricFile = "rubric.json", recordFile = "record.jsonl", sealFile = "seal.json"
    private static func sum(_ d: Data) -> Sum { Sum(size: d.count, sha: hex(SHA256.hash(data: d))) }
    private static func hex(_ h: SHA256.Digest) -> String { h.map { String(format: "%02x", $0) }.joined() }

    @discardableResult private func save() -> Bool {
        kept.seen = now(); let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        guard let d = try? e.encode(kept), write(d, Self.sealFile) else { return false }
        sealed = d; return true
    }
    /// Every version is kept, by number. The seal goes first and knows both, so a crash or a full disk in between looks like nobody's doing.
    private func put(_ r: Rubric) {
        rubric = r; let new = String(decoding: r.file, as: UTF8.self); if new != kept.rubric { kept.rubricBefore = kept.rubric; kept.rubric = new }
        let v = "rubric-\(r.version).json"; if data(v) != r.file { write(r.file, v) }
        if save(), write(r.file, Self.rubricFile), kept.rubricBefore != nil { kept.rubricBefore = nil; save() }
    }

    // MARK: starting

    private func open() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = data(Self.rubricFile), rec = data(Self.recordFile) ?? Data(), s = data(Self.sealFile), settings = read()
        var bad: Set<Part> = []
        if let s, let k = try? JSONDecoder().decode(Kept.self, from: s) {
            kept = k; bad = k.changed; rubric = Rubric.read(Data(k.rubric.utf8)) ?? .shipped
            if file != Data(k.rubric.utf8), k.rubricBefore.map({ Data($0.utf8) == file ?? Data() }) != true { bad.insert(.rubric); keepAltered(file) }
            // Written ahead of the record, so whichever came last before a crash is recognised, and so is a line cut short.
            let r = Self.sum(rec), torn = k.before.map { b in rec.count > b.size && rec.count < k.record.size && Self.sum(rec.prefix(b.size)) == b } ?? false
            if r != k.record, r != k.before, !torn { bad.insert(.record) }
            // An older TheGuard doesn't know about the seal. If one ran since, its settings screen may have been used.
            let other = lastReading() > k.seen + 900
            if !other, k.settings.contains(where: { settings[$0.key] != nil && settings[$0.key] != $0.value }) { bad.insert(.settings) }
        } else if s != nil || !rec.isEmpty || (file != nil && file != Rubric.shipped.file) {
            // The first start after an older version finds none of these. Finding some without a seal that fits them means someone took it away.
            bad = s != nil || !rec.isEmpty ? [.record] : []; if file != Rubric.shipped.file { bad.insert(.rubric); keepAltered(file) }
        }
        let c = JSONDecoder(), from = now() - 7 * 86_400
        minutes = rec.split(separator: 10).compactMap { try? c.decode(Minute.self, from: $0) }.filter { $0.t >= from }
        kept.settings = settings; kept.changed = bad; kept.before = nil
        var fixed = rec; if let l = rec.last, l != 10 { fixed.append(10) }
        hash = SHA256(); hash.update(data: fixed); size = fixed.count; kept.record = Sum(size: size, sha: Self.hex(hash.finalize()))
        if fixed.count != rec.count { write(fixed, Self.recordFile) } else { marks[Self.recordFile] = mark(Self.recordFile) }
        put(rubric)
        if Rubric.shipped.version > rubric.version, rubric.objections(to: .shipped, record: minutes).isEmpty { put(.shipped) }
    }
    private func keepAltered(_ d: Data?) { if let d { write(d.prefix(1 << 20), "rubric-changed.json") } }
    private func lastReading() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("flight") }.compactMap { mark($0)?.at }.max() ?? 0
    }

    // MARK: our own changes

    /// Call this from `UserDefaults.didChangeNotification`. macOS posts it only for changes made in this process, before `set` returns.
    public func settingsAreOurs() { lock.lock(); defer { lock.unlock() }; let s = read(); doubt = nil; guard s != kept.settings, !closed else { return }; kept.settings = s; save() }

    public func add(_ m: [Minute]) {
        guard !m.isEmpty else { return }; lock.lock(); defer { lock.unlock() }; guard !closed else { return }
        _ = check(settings: false)                    // never write over someone else's change without noticing it
        minutes += m; let from = now() - 7 * 86_400; if let f = minutes.first, f.t < from { minutes.removeAll { $0.t < from } }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        let d = m.reduce(into: Data()) { if let x = try? e.encode($1) { $0.append(x); $0.append(10) } }
        if size + d.count > limit { rewrite(); return }
        let was = (kept.before, kept.record, hash, size)
        kept.before = kept.record; hash.update(data: d); size += d.count; kept.record = Sum(size: size, sha: Self.hex(hash.finalize()))
        guard save() else { (kept.before, kept.record, hash, size) = was; return }        // a line the seal doesn't know would look like someone else's
        let u = url(Self.recordFile)
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        if let h = try? FileHandle(forWritingTo: u), (try? h.seekToEnd()) != nil, (try? h.write(contentsOf: d)) != nil { fsync(h.fileDescriptor); try? h.close(); marks[Self.recordFile] = mark(Self.recordFile) }
        else { believe() }                            // our own write failed, so what's there now is nobody's doing
    }
    /// The record again from memory, dropping the oldest until it is half its limit.
    private func rewrite() {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys; var lines: [Data] = [], n = 0
        for m in minutes.reversed() { guard let x = try? e.encode(m), n + x.count < limit / 2 else { break }; lines.append(x + [10]); n += x.count + 1 }
        minutes = Array(minutes.suffix(lines.count)); let d = lines.reversed().reduce(into: Data()) { $0.append($1) }
        let was = (kept.before, kept.record, hash, size)
        kept.before = kept.record; hash = SHA256(); hash.update(data: d); size = d.count; kept.record = Sum(size: size, sha: Self.hex(hash.finalize()))
        guard save() else { (kept.before, kept.record, hash, size) = was; return }
        write(d, Self.recordFile); if data(Self.recordFile) != d { believe() }
    }
    private func believe() { let d = data(Self.recordFile) ?? Data(); hash = SHA256(); hash.update(data: d); size = d.count; kept.before = nil; kept.record = Sum(size: size, sha: Self.hex(hash.finalize())); save(); marks[Self.recordFile] = mark(Self.recordFile) }

    /// Why a new rubric can't be used, or nothing if it is in use now.
    public func adopt(_ r: Rubric) -> [String] {
        lock.lock(); defer { lock.unlock() }; var r = r; if r.version <= rubric.version { r.version = rubric.version + 1 }
        let no = rubric.objections(to: r, record: minutes); if no.isEmpty { put(r) }; return no
    }
    /// The person has seen it, and it stands.
    public func accept() { lock.lock(); defer { lock.unlock() }; guard !kept.changed.isEmpty else { return }; kept.changed = []; kept.settings = read(); doubt = nil; save() }

    // MARK: looking

    /// What has been changed from outside since the last look. A setting has to look wrong twice, because one of ours may be half way through.
    /// `again` means it's worth another look in a moment.
    public func check(settings look: Bool = true) -> (found: Set<Part>, again: Bool) {
        lock.lock(); defer { lock.unlock() }; guard !closed else { return ([], false) }
        var found: Set<Part> = []
        if mark(Self.rubricFile) != marks[Self.rubricFile] {
            let d = data(Self.rubricFile); if d != Data(kept.rubric.utf8) { found.insert(.rubric); keepAltered(d); write(Data(kept.rubric.utf8), Self.rubricFile) } else { marks[Self.rubricFile] = mark(Self.rubricFile) }
        }
        if mark(Self.recordFile) != marks[Self.recordFile] {
            if Self.sum(data(Self.recordFile) ?? Data()) != kept.record { found.insert(.record); rewrite() } else { marks[Self.recordFile] = mark(Self.recordFile) }
        }
        if mark(Self.sealFile) != marks[Self.sealFile] {
            if data(Self.sealFile) != sealed { found.insert(.record); write(sealed, Self.sealFile) } else { marks[Self.sealFile] = mark(Self.sealFile) }
        }
        var again = false
        if look {
            let s = read()
            if s == kept.settings { doubt = nil } else if doubt == s { found.insert(.settings); kept.settings = s; doubt = nil } else { doubt = s; again = true }
        }
        if !found.isEmpty { kept.changed.formUnion(found); save() } else if now() - kept.seen > 600 { save() }
        return (found, again)
    }
    /// Going away. Nothing after this is ours to vouch for.
    public func close() { lock.lock(); defer { lock.unlock() }; guard !closed else { return }; _ = check(settings: false); save(); closed = true }
}
