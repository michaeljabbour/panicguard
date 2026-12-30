import Foundation

/// Which agent started a container. Docker's own service starts it, so it is never the agent's child, and `Families` can't see it.
/// What counts is one of the agent's own `docker` commands running while the container was made. A quick one can come and go between two looks, so a
/// container made during an agent's claim also counts if that claim says it uses Docker, or if the container was set up in a folder the agent works in.
/// If more than one agent could have, nobody is named, because blaming the wrong one is worse. What can be missed: a quick `docker run` of something
/// that has nothing to do with the folder. It counts as other memory in use, as everything did before.
///
/// This only ever fills room an agent has already claimed. It is never a reason to hold anyone's work: that would free nothing here.
/// The same rules are in `portable/src/started.rs`. All times are seconds since 1970, because that is what the engine says.
public struct Started: Sendable {
    /// One container that was listed. Its size is only asked for those that are some agent's.
    public struct Listed: Sendable { public var id: String, made: Int, mb: Int?; public init(_ id: String, made: Int, mb: Int?) { self.id = id; self.made = made; self.mb = mb } }
    /// What one container of an agent's holds.
    public struct Box: Equatable, Sendable { public var made: Int, mb: Int; public init(made: Int, mb: Int) { self.made = made; self.mb = mb } }
    /// An agent with a running claim: since when, whether the claim names Docker, and the folders it and what it started work in.
    public struct Claiming: Sendable { public var by: UInt64, since: Int, names: Bool, folders: [String]; public init(by: UInt64, since: Int, names: Bool, folders: [String] = []) { self.by = by; self.since = since; self.names = names; self.folders = folders } }
    public struct Command: Hashable, Sendable { public var by, id: UInt64; public init(by: UInt64, id: UInt64) { self.by = by; self.id = id } }
    /// A command can pull an image first, but one left open for hours, such as `docker logs -f`, says nothing about what someone else starts.
    static let longest = 120
    private struct Span: Sendable { var from, to: Int }
    private var commands: [Command: Span] = [:], whose: [String: UInt64?] = [:], looked = 0, asked = 0, asking = false, any = false
    public init() {}

    /// The `docker` commands of agents that are running now. Each may have begun at any time since the look before.
    public mutating func saw(_ now: Int, _ c: [Command]) {
        let from = max(looked, now - 6); for x in c { commands[x] = Span(from: commands[x]?.from ?? from, to: now) }
        commands = commands.filter { now - $0.value.to < Self.longest }; looked = now
    }
    /// Time to ask the engine? Without an agent that has a claim or uses Docker, never. Says yes once, until `took`.
    public mutating func due(_ now: Int, claims: Bool) -> Bool {
        let fresh = commands.values.contains { now - $0.to < 10 }
        guard !asking, claims || any || !commands.isEmpty, now - asked >= (fresh ? 2 : 5) else { return false }
        asked = now; asking = true; return true
    }
    /// An answer is kept, so it can't move from one agent to another. `places` are the folders a container was set up in.
    public mutating func whose(_ id: String, made: Int, places: [String], claims: [Claiming], now: Int) -> UInt64? {
        if let k = whose[id] { return k }
        var k = Set(commands.filter { made + 1 >= $0.value.from && made <= min($0.value.to + 1, $0.value.from + Self.longest) }.map(\.key.by))
        if k.isEmpty { k = Set(claims.filter { c in made + 1 >= c.since && (c.names || c.folders.contains { f in places.contains { Self.holds(f, $0) } }) }.map(\.by)) }
        let one = k.count == 1 ? k.first : nil
        if one != nil || now - made > 10 { whose.updateValue(one, forKey: id) }        // the command may not have been seen yet
        return one
    }
    /// What each agent's containers hold. `worked` is the copy that sorted them while the engine was asked.
    public mutating func took(_ all: [Listed], _ worked: Started? = nil) -> [UInt64: [Box]] {
        let here = Set(all.map(\.id)); asking = false; whose = (worked?.whose ?? whose).filter { here.contains($0.key) }
        var out: [UInt64: [Box]] = [:]; for c in all { if let k = whose[c.id] ?? nil, let mb = c.mb { out[k, default: []].append(Box(made: c.made, mb: mb)) } }
        any = !out.isEmpty; return out
    }

    static func holds(_ a: String, _ b: String) -> Bool { a == b || b.hasPrefix(a.hasSuffix("/") ? a : a + "/") }
    /// A folder says whose something is only if it's a place for one piece of work: not a whole disk, a home folder or what holds one.
    public static func tells(_ f: String, home: String) -> Bool { f.hasPrefix("/") && !holds(f, home) && f.split(separator: "/").count > 2 }
    /// Docker's own commands. `docker-compose` is also what `docker compose` runs.
    public static func isCommand(_ path: String) -> Bool { ["docker", "docker-compose", "com.docker.cli"].contains((path as NSString).lastPathComponent) }
    /// Does a claim say it uses Docker? Agents write what they like.
    public static func namesIt(_ uses: [String]) -> Bool { uses.contains { $0.lowercased().hasPrefix("docker") } }
}
