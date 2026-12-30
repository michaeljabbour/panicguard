#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

/// One container. Nothing is always "it didn't say", never zero. `share` is how many processors it kept busy since the last look.
public struct Container: Equatable, Identifiable, Sendable {
    public enum State: String, Sendable { case running, paused, restarting }
    public var id: String, name: String, project: String? = nil, image: String, state: State, sick = false, bytes: UInt64? = nil, limit: UInt64? = nil, share: Double? = nil, session: String? = nil
    var places: [String] = []
    public var title: String { project.map { "\(name) · \($0)" } ?? name }
    /// Close enough to its own limit that the engine may stop a program in it.
    public var tight: Bool { if let b = bytes, let l = limit, l > 0 { return Double(b) >= Double(l) * 0.9 }; return false }
    public var matters: Bool { state == .restarting || sick || tight }
    public var words: String {
        var w = [image]; if state == .paused { w.append("paused") }
        if let c = share, c >= 0.1 { w.append(String(format: "%.1f processors busy", c)) }
        if let l = limit, !tight { w.append("limited to \(Words.size(l))") }
        if let s = session { w.append("same folder as \(s)") }
        var s = w.joined(separator: ", ") + "."
        if state == .restarting { s += " It keeps stopping and starting again." }
        if tight, let l = limit { s += " It is close to its own limit of \(Words.size(l)), and programs in it can be stopped there." }
        if sick { s += " Its own health check is failing." }
        return s
    }
}

/// Docker, or an engine that speaks its language. From outside it is one program, or a virtual machine, that uses a lot of memory.
/// This only ever asks: every request is a GET on the engine's own private line on this Mac. `DOCKER_HOST` is never followed, because it can lead to another computer.
/// The same rules are in `portable/src/containers.rs`.
public struct ContainerEngine: Equatable, Identifiable, Sendable {
    public var id: String { name }
    /// `held` is what the engine's app and its virtual machine take from this Mac.
    public var name: String, total: UInt64 = 0, processors = 0, held: UInt64? = nil, all: [Container] = [], more = 0
    static let most = 40

    public var used: UInt64 { all.reduce(0) { $0 + ($1.bytes ?? 0) } }
    /// Containers have filled most of what the engine's own machine was given, while the Mac may have plenty.
    public var full: Bool { held != nil && total > 0 && Double(used) >= Double(total) * 0.85 }
    public var words: String {
        let big = held.flatMap { $0 >= 1 << 30 ? $0 : nil }
        if all.isEmpty { return big.map { "No container is running, but \(name) holds \(Words.size($0)). Quitting it gives that back." } ?? "\(name) is open. No container is running." }
        let n = all.count + more; var s = "\(n == 1 ? "1 container uses" : "\(n) containers use") \(Words.size(used))"
        if let h = big, h >= used * 3 / 2 { s += ", but \(name) holds \(Words.size(h)) of this computer\u{2019}s memory. Quitting it gives all of that back, and stops them" }
        s += "."
        if full { s += " That is most of the \(Words.size(total)) \(name) may use. Programs in them can be stopped even while this computer has room." }
        return s
    }
    /// For a notice that already names the engine: which part of it is responsible.
    public var blame: String? {
        guard let t = all.filter({ $0.bytes != nil }).max(by: { $0.bytes! < $1.bytes! }), let b = t.bytes, b >= 256 << 20 else { return nil }
        return "In \(name), \(t.title) uses the most, \(Words.size(b))."
    }
    public struct Told: Encodable {
        struct One: Encodable { var name: String, project: String?, image, state: String, memory_mb, limit_mb: Int?, processors: Double?, matters: Bool, says: String }
        var engine: String, memory_mb: Int, held_mb: Int?, may_use_mb, processors: Int, summary: String, containers: [One]
    }
    public var told: Told {
        func mb(_ b: UInt64?) -> Int? { b.map { Int($0 >> 20) } }
        return Told(engine: name, memory_mb: Int(used >> 20), held_mb: mb(held), may_use_mb: Int(total >> 20), processors: processors, summary: words,
                    containers: all.map { .init(name: $0.name, project: $0.project, image: $0.image, state: $0.state.rawValue, memory_mb: mb($0.bytes), limit_mb: mb($0.limit), processors: $0.share.map { ($0 * 10).rounded() / 10 }, matters: $0.matters, says: $0.words) })
    }

    // MARK: reading what an engine says. Nothing here looks at the Mac

    struct Listed: Decodable {
        struct Mount: Decodable { var Kind, Source: String?; enum CodingKeys: String, CodingKey { case Kind = "Type", Source } }
        var Id: String, Names: [String]?, Image, State, Status: String?, Labels: [String: String]?, Mounts: [Mount]?, Created: Int?
        /// The folders on this Mac that it was set up in or may use.
        var places: [String] { ["com.docker.compose.project.working_dir", "devcontainer.local_folder"].compactMap { Labels?[$0] } + (Mounts ?? []).filter { $0.Kind == "bind" }.compactMap(\.Source) }
    }
    struct Info: Decodable { var MemTotal: UInt64?, NCPU: Int? }
    struct Stats: Decodable {
        struct Memory: Decodable { struct Files: Decodable { var total_inactive_file, inactive_file: UInt64? }; var usage, limit: UInt64?, stats: Files? }
        struct Processor: Decodable { struct Use: Decodable { var total_usage: UInt64? }; var cpu_usage: Use? }
        var memory_stats: Memory?, cpu_stats: Processor?
        /// Without the files it only keeps at hand, the way Docker's own tools count it.
        var bytes: UInt64? { guard let m = memory_stats, let all = m.usage else { return nil }; let f = m.stats?.total_inactive_file ?? m.stats?.inactive_file ?? 0; return f < all ? all - f : all }
        var busy: UInt64? { cpu_stats?.cpu_usage?.total_usage }
    }
    /// One odd entry doesn't cost the others.
    struct Lenient<T: Decodable>: Decodable { var it: T?; init(from d: Decoder) throws { it = try? T(from: d) } }
    /// Times are in nanoseconds, on a clock of our own.
    typealias Before = [String: (busy: UInt64, at: UInt64)]

    private static func clean(_ s: String, _ n: Int) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.:/@-".unicodeScalars.contains($0)) }.prefix(n))) }
    static func read(_ name: String, _ list: [Listed], _ info: Info, _ stats: [String: (Stats, UInt64)], before: Before) -> ContainerEngine {
        let total = info.MemTotal ?? 0
        let all = list.prefix(most).compactMap { c -> Container? in
            guard let state = c.State.flatMap(Container.State.init) else { return nil }
            let l = c.Labels ?? [:], own = clean(String((c.Names?.first ?? "").drop { $0 == "/" }), 60)
            let project = l["com.docker.compose.project"].map { clean($0, 40) }.flatMap { $0.isEmpty ? nil : $0 }, service = project == nil ? "" : clean(l["com.docker.compose.service"] ?? "", 60)
            let image = clean(c.Image ?? "", 80)
            var share: Double?
            if let (s, at) = stats[c.Id], let now = s.busy, let was = before[c.Id], now >= was.busy, at > was.at { let v = Double(now - was.busy) / Double(at - was.at); share = v <= 4096 ? v : nil }
            let s = stats[c.Id]?.0, limit = s?.memory_stats?.limit.flatMap { $0 > 0 && (total == 0 || $0 < total / 100 * 99) ? $0 : nil }
            return Container(id: c.Id, name: !service.isEmpty ? service : own.isEmpty ? clean(c.Id, 12) : own, project: project, image: image.isEmpty || image.hasPrefix("sha256:") ? "an image without a name" : String(image.prefix { $0 != "@" }), state: state,
                             sick: c.Status?.contains("(unhealthy)") == true, bytes: state == .restarting ? nil : s?.bytes, limit: limit, share: share,
                             places: c.places)
        }.sorted { ($0.matters ? 1 : 0, $0.bytes ?? 0, $1.name) > ($1.matters ? 1 : 0, $1.bytes ?? 0, $0.name) }
        return ContainerEngine(name: name, total: total, processors: info.NCPU ?? 0, all: all, more: max(0, list.count - most))
    }
    /// A container belongs beside a session when it was set up in that session's folder, or one inside it. The closest folder wins. It says nothing about who started it.
    public mutating func beside(_ sessions: [(folder: String, name: String)], home: String) {
        func holds(_ a: String, _ b: String) -> Bool { a == b || b.hasPrefix(a.hasSuffix("/") ? a : a + "/") }
        for i in all.indices {
            all[i].session = sessions.filter { s in !holds(s.folder, home) && all[i].places.contains { holds(s.folder, $0) || !holds($0, home) && holds($0, s.folder) } }.max { $0.folder.count < $1.folder.count }?.name
        }
    }

    struct Disk: Decodable {
        struct Usage: Decodable { var TotalSize, Reclaimable: UInt64? }
        var LayersSize: UInt64?, ImageUsage, BuildCacheUsage, VolumeUsage, ContainerUsage: Usage?
        /// Older engines list every piece instead of a total. A size they don't know is -1.
        struct Piece: Decodable { struct Used: Decodable { var Size: Int64? }; var Size, SizeRw: Int64?, UsageData: Used? }
        var BuildCache, Volumes, Containers: [Lenient<Piece>]?
        private func sum(_ all: [Lenient<Piece>]?, _ f: (Piece) -> Int64?) -> UInt64? { all.map { $0.compactMap { $0.it.flatMap(f) }.filter { $0 > 0 }.reduce(0) { $0 + UInt64($1) } } }
        /// What an engine keeps on the disk. Its volumes hold people's data, so they are never called spare.
        func places(_ name: String) -> [DiskPlace] {
            func one(_ n: String, _ b: UInt64?, _ spare: UInt64?, _ say: (String) -> String) -> DiskPlace? { b.map { DiskPlace(name: "\(name) \(n)", kind: .container, mb: Int($0 >> 20), note: (spare ?? 0) >= 1 << 30 ? say(Words.size(spare!)) : nil) } }
            return [one("images", ImageUsage?.TotalSize ?? LayersSize, ImageUsage?.Reclaimable) { "\($0) in images no container uses" }, one("build cache", BuildCacheUsage?.TotalSize ?? sum(BuildCache) { $0.Size }, nil) { $0 },
                    one("volumes", VolumeUsage?.TotalSize ?? sum(Volumes) { $0.UsageData?.Size }, VolumeUsage?.Reclaimable) { "\($0) in volumes no container uses. They can hold data" }, one("containers", ContainerUsage?.TotalSize ?? sum(Containers) { $0.SizeRw }, ContainerUsage?.Reclaimable) { "\($0) in containers that have stopped" }].compactMap { $0 }
        }
    }

    /// One answer's body, if it went well. Bodies come whole or in pieces.
    static func body(_ raw: [UInt8]) -> Data? {
        guard let at = mark(raw, 0, [13, 10, 13, 10]) else { return nil }
        let head = String(decoding: raw[..<at], as: UTF8.self).lowercased(), words = head.split(separator: " "); guard words.count > 1, words[1] == "200" else { return nil }
        var i = at + 4
        guard head.components(separatedBy: "\r\n").contains(where: { $0.hasPrefix("transfer-encoding:") && $0.contains("chunked") }) else {
            // One that says how long it is must be all there.
            let long = head.components(separatedBy: "\r\n").lazy.compactMap { $0.hasPrefix("content-length:") ? Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) : nil }.first
            return raw.count - i < long ?? 0 ? nil : Data(raw[i...])
        }
        var out = Data()
        while let e = mark(raw, i, [13, 10]) {
            guard let n = Int(String(decoding: raw[i..<e], as: UTF8.self).prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces), radix: 16), n >= 0 else { return nil }
            if n == 0 { return out }
            guard n <= raw.count - e - 4 else { return nil }; out.append(contentsOf: raw[(e + 2)..<(e + 2 + n)]); i = e + n + 4
        }
        return nil
    }
    private static func mark(_ d: [UInt8], _ from: Int, _ m: [UInt8]) -> Int? { var i = from; while i + m.count <= d.count { if d[i] == m[0], d[i..<(i + m.count)].elementsEqual(m) { return i }; i += 1 }; return nil }

    // MARK: asking the engine

    /// Where the engines on this Mac listen, and what each is called. None of them starts because someone asks here: a closed engine leaves no one to answer.
    static func lines(home: String = NSHomeDirectory(), system: String = "/var/run/docker.sock", _ fm: FileManager = .default) -> [(name: String, path: String)] {
        var v = [("Docker", home + "/.docker/run/docker.sock"), ("OrbStack", home + "/.orbstack/run/docker.sock"), ("Rancher Desktop", home + "/.rd/docker.sock")]
        for d in ((try? fm.contentsOfDirectory(atPath: home + "/.colima")) ?? []).sorted().prefix(20) { v.append((d == "default" ? "Colima" : "Colima \(clean(d, 30))", home + "/.colima/\(d)/docker.sock")) }
        v.append(("Docker", system))
        var seen = Set<String>(); return v.filter { fm.fileExists(atPath: $0.1) && seen.insert(URL(fileURLWithPath: $0.1).resolvingSymlinksInPath().path).inserted }.map { (name: $0.0, path: $0.1) }
    }
    static func clock() -> UInt64 { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec) }
    private static let largest = 16 << 20
    static func get<T: Decodable>(_ line: String, _ what: String, until: UInt64, as: T.Type) -> T? { ask(line, "GET \(what) HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n", until: until).flatMap(body).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private static func ask(_ line: String, _ q: String, until: UInt64) -> [UInt8]? {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return nil }; defer { close(fd) }
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX); let path = Array(line.utf8), room = MemoryLayout.size(ofValue: a.sun_path); guard path.count < room else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path) }
        // Writing to a line that was just closed would otherwise end the app.
        #if canImport(Darwin)
        var on: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4); let quiet: Int32 = 0
        #else
        let quiet = Int32(MSG_NOSIGNAL)
        #endif
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }) == 0 else { return nil }
        let said = Array(q.utf8); guard send(fd, said, said.count, quiet) == said.count else { return nil }
        var out: [UInt8] = [], b = [UInt8](repeating: 0, count: 64 << 10)
        while out.count <= largest {
            let now = clock(); guard now < until else { return nil }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0); let ready = poll(&p, 1, Int32((until - now) / 1_000_000 + 1)); if ready < 0, errno == EINTR { continue }; guard ready > 0 else { return nil }
            let n = recv(fd, &b, b.count, 0); if n == 0 { return out }; if n < 0 { if errno == EINTR { continue }; return nil }; out.append(contentsOf: b[0..<n])
        }
        return nil
    }

    private final class Kept: @unchecked Sendable { let lock = NSLock(); var before: Before = [:]; func with<T>(_ f: (inout Before) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(&before) } }
    private static let kept = Kept()
    /// {"status":["running","paused","restarting"]}, written for an address.
    private static let listed = "/containers/json?filters=%7B%22status%22%3A%5B%22running%22%2C%22paused%22%2C%22restarting%22%5D%7D"
    /// Every engine that answers in time, and what runs in it. Never on the main thread.
    public static func look(within seconds: Double = 4) -> [ContainerEngine] {
        let until = clock() + UInt64(seconds * 1e9), before = kept.with { $0 }; var after: Before = [:], out: [ContainerEngine] = []
        for l in lines() {
            guard let rows = get(l.path, listed, until: until, as: [Lenient<Listed>].self)?.compactMap(\.it), let info = get(l.path, "/info", until: until, as: Info.self) else { continue }
            let ids = rows.prefix(most).map(\.Id).filter(plain)
            var stats: [String: (Stats, UInt64)] = [:]
            for id in ids { if let s = get(l.path, "/containers/\(id)/stats?stream=false&one-shot=true", until: until, as: Stats.self) { let at = clock(); stats[id] = (s, at); if let b = s.busy { after[id] = (b, at) } } }
            out.append(read(l.name, rows, info, stats, before: before))
        }
        kept.with { $0 = after }; return out
    }
    /// Safe to put in an address.
    private static func plain(_ id: String) -> Bool { id.utf8.count <= 80 && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || (65...90).contains($0) } }
    /// Every container and when it was made, with what it holds for those that `wanted` picks. Nothing if an engine didn't answer in time.
    public static func made(_ wanted: (_ id: String, _ made: Int, _ places: [String]) -> Bool) -> [Started.Listed] {
        let until = clock() + 3_000_000_000; var out: [Started.Listed] = []
        for l in lines() {
            for c in get(l.path, listed, until: until, as: [Lenient<Listed>].self)?.compactMap(\.it) ?? [] {
                guard let at = c.Created, plain(c.Id) else { continue }
                out.append(.init(c.Id, made: at, mb: wanted(c.Id, at, c.places) ? get(l.path, "/containers/\(c.Id)/stats?stream=false&one-shot=true", until: until, as: Stats.self)?.bytes.map { Int($0 >> 20) } : nil))
            }
        }
        return out
    }
    /// How much each engine keeps on the disk. It adds up every layer, so it can take a minute.
    public static func space() -> [DiskPlace] { lines().flatMap { l in get(l.path, "/system/df", until: clock() + 90_000_000_000, as: Disk.self)?.places(l.name) ?? [] } }
    /// Whether an app of this name holds the machine that containers run in.
    public static func isEngine(_ app: String) -> Bool { ["docker", "orbstack", "rancher desktop", "limactl", "colima"].contains(app.lowercased()) }
    /// When memory runs low because of an engine: which container holds the most.
    public static func blame(_ app: String) -> String? { isEngine(app) ? look(within: 1.5).filter { belongs($0.name, app) }.max { $0.used < $1.used }?.blame : nil }
    /// Colima's machine is run by a program called limactl.
    static func belongs(_ engine: String, _ app: String) -> Bool { let e = engine.lowercased(), a = app.lowercased(); return e == a || e.hasPrefix("colima") && (a == "limactl" || a == "colima") }
    /// What each engine's app holds, from what every app does. Several Colima machines share one program, so none of them is given the whole.
    public static func held(_ all: [ContainerEngine], _ use: [Usage]) -> [ContainerEngine] {
        all.map { e in var e = e; let m = use.filter { belongs(e.name, $0.name) }.reduce(0) { $0 + $1.memory }; if m > 0, !e.name.hasPrefix("Colima") || all.filter({ $0.name.hasPrefix("Colima") }).count == 1 { e.held = m }; return e }
    }
    public static let sample = ContainerEngine(name: "Docker", total: 8 << 30, processors: 4, held: 6900 << 20, all: [
        Container(id: "1", name: "worker", project: "site", image: "site-worker", state: .running, bytes: 489 << 20, limit: 512 << 20, share: 1.4, session: "site · Codex"),
        Container(id: "2", name: "db", project: "site", image: "postgres:16", state: .running, bytes: 640 << 20, share: 0.2, session: "site · Codex"),
        Container(id: "3", name: "cache", project: "notes", image: "redis:7", state: .running, bytes: 44 << 20)])
}
