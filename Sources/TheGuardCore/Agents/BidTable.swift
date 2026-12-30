import Foundation

/// An agent that can bid, whether or not it is bidding now. `points`: left of this hour's hundred. Two sessions of one app have the same name, so `id` tells them apart.
public struct AgentSeat: Identifiable, Equatable, Sendable {
    public var id: UInt64, agent: String, points: Int, mayBid: Bool
    public init(id: UInt64, agent: String, points: Int, mayBid: Bool = true) { self.id = id; self.agent = agent; self.points = points; self.mayBid = mayBid }
}

/// The words and the order on the Bids page. The same are in `portable/src/ui/table.rs`.
public enum BidTable {
    public static let perChip = 10
    /// How long a new bid takes to be pushed forward, how long the winner's chips take to be paid, and how long its seat says so.
    public static let push = 0.6, slide = 1.1, said = 6.0
    /// From 0 to 1, slow at both ends.
    public static func eased(_ age: Double, _ long: Double) -> Double { let e = min(1, max(0, age / long)); return e * e * (3 - 2 * e) }
    public static func chips(_ points: Int) -> Int { min(12, (max(0, points) + perChip - 1) / perChip) }

    /// What decides who is next: the bid, and a point for every ten seconds of waiting.
    public static func standing(_ t: AgentTurn, byBid: Bool) -> Int { (byBid ? max(0, t.bid) : 0) + max(0, t.waited) / 10 }
    /// The same in a word: the points, or how long it has waited where bids don't count.
    public static func counts(_ t: AgentTurn, byBid: Bool) -> String { t.first ? "First" : byBid ? "\(standing(t, byBid: true))" : "\(max(1, t.waited / 60)) min" }
    public static func madeOf(_ t: AgentTurn, byBid: Bool) -> String { t.first ? "your choice" : !byBid ? "waiting" : t.waited < 10 ? "points" : "\(t.bid) + \(t.waited / 10) for waiting" }
    /// Waiting claims, the next to be considered first.
    public static func queue(_ s: AgentsState) -> [AgentTurn] {
        s.turns.filter { $0.state == .waiting }.sorted { a, b in let x = standing(a, byBid: s.byBid), y = standing(b, byBid: s.byBid); return a.first != b.first ? a.first : x != y ? x > y : a.waited != b.waited ? a.waited > b.waited : a.id < b.id }
    }
    public static func title(_ s: AgentsState) -> String {
        guard s.sharing else { return "Agents aren’t sharing" }; let w = queue(s), n = Set(w.map(\.seat)).count
        if n == 1 { return AgentWords.isolated(AgentWords.name(w[0].agent)) + (s.byBid ? " is bidding for " : " is waiting for ") + AgentWords.size(w[0].mb) }
        return n > 1 ? AgentWords.count(n) + (s.byBid ? " agents are bidding for a turn" : " agents are waiting for a turn") : s.turns.isEmpty ? "The table is open" : "No bids right now"
    }
    public static func note(_ s: AgentsState) -> String {
        !s.sharing ? "Turn it on, and they take turns instead of running out of memory." : s.byBid ? "Each agent has 100 points an hour. The highest bid goes first, and waiting adds a point every ten seconds." : "You chose first to ask, first to go. Bids don’t count."
    }
    /// The second line at a seat. `won`: what it just paid.
    public static func line(_ t: AgentTurn?, _ seat: AgentSeat, byBid: Bool, won: Int? = nil) -> String {
        guard let t else { return seat.mayBid ? "Not bidding" : "You don’t let it bid" }
        switch t.state {
        case .running: return won.map { $0 > 0 ? "Won, and paid \($0)" : "Its turn. Nobody bid against it" } ?? AgentWords.doing(t)
        case .held: return "On hold"
        case .waiting: let n = AgentWords.size(t.mb); return t.first ? "Next for \(n), your choice" : !t.mayBid || !byBid ? "Waits for \(n)" : "Bids \(t.bid) for \(n)"
        }
    }
    public static func left(_ points: Int, claims: Int = 1) -> String { "\(points) \(points == 1 ? "point" : "points") left" + (claims > 1 ? " · \(claims) claims" : "") }
    /// Everyone at the table, in the order they came. When there isn't room, those with a claim come first.
    public static func seats(_ s: AgentsState, most: Int) -> (shown: [AgentSeat], more: Int) {
        guard s.sharing else { return ([], 0) }; var all = s.seats
        for t in s.turns where !all.contains(where: { $0.id == t.seat }) { all.append(AgentSeat(id: t.seat, agent: t.agent, points: 0, mayBid: t.mayBid)) }
        if all.count > most { let busy = Set(s.turns.map(\.seat)); all = all.filter { busy.contains($0.id) } + all.filter { !busy.contains($0.id) } }
        return (Array(all.prefix(most)), max(0, all.count - most))
    }
}

/// What has just happened at the table, worked out from one state to the next. The first state is never news.
public struct BidNews: Sendable {
    public struct Win: Sendable { public let id: UInt32, bid, paid: Int, at: Date }
    public private(set) var won: [Win] = [], came: [(id: UInt32, at: Date)] = [], count = 0
    private var was: [UInt32: AgentTurn]?
    public init() {}
    /// True when something is new.
    @discardableResult public mutating func see(_ turns: [AgentTurn], at now: Date) -> Bool {
        won.removeAll { now.timeIntervalSince($0.at) >= BidTable.said }; came.removeAll { now.timeIntervalSince($0.at) >= BidTable.push }
        let old = was; was = Dictionary(turns.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); guard let old else { return false }; var new = Set(old.keys) != Set(turns.map(\.id))
        for t in turns {
            if let o = old[t.id] { if o.state == .waiting, t.state == .running { won.append(Win(id: t.id, bid: max(o.bid, t.paid), paid: t.paid, at: now)); new = true } } else { came.append((t.id, now)) }
        }
        if new { count += 1 }; return new
    }
}
