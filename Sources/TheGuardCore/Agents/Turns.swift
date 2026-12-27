import Foundation

// Who goes next. Safety is a budget that no bid can touch; bids only decide the order inside it.

public struct Claim: Equatable, Sendable {
    public var id: UInt32, mb, leastMB, secs, bid, asked: Int, first: Bool, uses: [String]
    public init(id: UInt32, mb: Int, leastMB: Int, secs: Int, bid: Int, asked: Int, first: Bool = false, uses: [String] = []) {
        self.id = id; self.mb = mb; self.leastMB = leastMB; self.secs = secs; self.bid = bid; self.asked = asked; self.first = first; self.uses = uses
    }
}
public struct RunningClaim: Equatable, Sendable { public var claim: Claim, ends: Int; public init(_ c: Claim, ends: Int) { claim = c; self.ends = ends } }
/// `othersMB`: everything agents didn't claim, as measured now.
public struct Room: Equatable, Sendable {
    public var totalMB, floorMB, othersMB: Int
    public init(totalMB: Int, floorMB: Int, othersMB: Int) { self.totalMB = totalMB; self.floorMB = floorMB; self.othersMB = othersMB }
    /// What agents may hold between them. Never goes below zero, and never eats the floor.
    public var forAgents: Int { max(0, totalMB - floorMB - max(0, othersMB)) }
}
public enum TurnAnswer: Equatable, Sendable { case go(mb: Int, price: Int), wait(behind: UInt32?, about: Int), tooBig(mostMB: Int) }

public enum Turns {
    /// What is always kept free: 3 GB, but never under a tenth of the computer's memory or over a fifth.
    public static func keepFree(_ totalMB: Int) -> Int { min(max(3_072, totalMB / 10), totalMB / 5) }
    /// The person's own choice, if it is one of those offered. Anything else is automatic, so nobody can write in a smaller one.
    public static func floor(_ totalMB: Int, percent: Int) -> Int { [10, 15, 20].contains(percent) ? totalMB * percent / 100 : keepFree(totalMB) }
    /// (warn below, safe again above) in percent free. Agents may use everything down to the floor, so warnings start just under it.
    public static func lines(_ totalMB: Int, _ floorMB: Int) -> (warn: Int, safe: Int) { let keep = floorMB * 100 / max(1, totalMB); return (min(15, max(8, keep - 2)), min(20, keep + 2)) }

    /// Waiting counts: one point for every ten seconds, so nobody waits forever. `byBid: false` is first to ask, first to go.
    private static func rank(_ c: Claim, _ now: Int, _ byBid: Bool) -> (Int, Int) { (c.first ? 1 : 0, byBid ? c.bid + max(0, now - c.asked) / 10 : 0) }

    /// One answer for each claim waiting, in the order they were considered.
    public static func decide(_ waiting: [Claim], _ running: [RunningClaim], _ room: Room, _ now: Int, byBid: Bool = true) -> [(id: UInt32, answer: TurnAnswer)] {
        var left = max(0, room.forAgents - running.reduce(0) { $0 + $1.claim.mb })
        var busy = running.flatMap { r in r.claim.uses.map { (tool: $0, id: r.claim.id, ends: r.ends) } }
        var ends = running.map { (at: max($0.ends, now), mb: $0.claim.mb) }
        let line = waiting.sorted { a, b in
            let x = rank(a, now, byBid), y = rank(b, now, byBid)
            if x != y { return x > y }
            return (a.asked, a.id) < (b.asked, b.id)
        }
        var held: (start: Int, spare: Int)?          // when the first one waiting for memory can start, and what will be spare then
        var out: [(id: UInt32, answer: TurnAnswer)] = [], next = 0; out.reserveCapacity(line.count)
        let most = max(0, room.totalMB - room.floorMB)
        for c in line {
            if c.leastMB > most { out.append((c.id, .tooBig(mostMB: most))); continue }
            if let b = c.uses.lazy.compactMap({ u in busy.first { $0.tool == u } }).first { out.append((c.id, .wait(behind: b.id, about: max(0, b.ends - now)))); continue }
            let mb = c.mb <= left ? c.mb : c.leastMB <= left ? left : 0
            // A small job may slip in, but only if it can't make the one ahead wait any longer.
            let harmless = held.map { now + c.secs <= $0.start || mb <= $0.spare } ?? true
            if mb > 0, harmless {
                left -= mb
                if let h = held, now + c.secs > h.start { held!.spare -= mb }
                ends.append((now + c.secs, mb)); busy += c.uses.map { ($0, c.id, now + c.secs) }
                out.append((c.id, .go(mb: mb, price: 0)))
            } else {
                var free = left, start = now; ends.sort { $0 < $1 }
                for e in ends { if free >= c.leastMB { break }; free += e.mb; start = e.at }
                if held == nil { held = (start, max(0, free - min(c.mb, free))) }
                next = max(next, c.bid); out.append((c.id, .wait(behind: nil, about: max(0, start - now))))
            }
        }
        // The winner pays what the best of those left waiting bid, never more than its own. That takes away most of the reason to shout.
        let bids: [UInt32: Int] = line.reduce(into: [:]) { $0[$1.id] = $1.bid }
        for i in out.indices { if case .go(let mb, _) = out[i].answer { out[i].answer = .go(mb: mb, price: byBid ? min(next, bids[out[i].id] ?? 0) : 0) } }
        return out
    }

    /// Memory is short by `shortMB`. Ask the lowest bidders first, and only as many as it takes. Whoever the person put first isn't asked.
    public static func yieldOrder(_ running: [RunningClaim], shortMB: Int) -> [UInt32] {
        var got = 0
        return running.filter { !$0.claim.first }.enumerated().sorted { a, b in let x = a.element.claim, y = b.element.claim; return x.bid != y.bid ? x.bid < y.bid : x.mb != y.mb ? x.mb > y.mb : a.offset < b.offset }.map(\.element)
            .prefix { r in let more = got < shortMB; got += r.claim.mb; return more }.map(\.claim.id)
    }
}
