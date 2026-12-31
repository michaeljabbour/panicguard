import Foundation

// What the agents view shows and what a person can do there. The engine fills it in; the views only read it.

/// Do nothing, write it down, ask it to use less, let it start nothing new.
public enum Step: String, Codable, Comparable, Sendable, CaseIterable {
    case fine, note, less, hold
    private var n: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: Step, b: Step) -> Bool { a.n < b.n }
}
public struct RubricCase: Codable, Equatable, Sendable {
    public var `is`: Double?, then: Step                 // null means it couldn't be measured
    public init(is x: Double?, then: Step) { self.is = x; self.then = then }
    public func encode(to e: Encoder) throws { var c = e.container(keyedBy: CodingKeys.self); try c.encode(self.is, forKey: .is); try c.encode(then, forKey: .then) }
}
public struct RubricSignal: Codable, Equatable, Identifiable, Sendable {
    public var id, asks, measure: String, note, less, hold: Double, points: Int, cases: [RubricCase]
}
public struct Rubric: Codable, Equatable, Sendable { public var version: Int, show_at_most: Int, signals: [RubricSignal] }
/// How a rubric does on the record.
public struct Trial: Equatable, Sendable { public var caught = 0, missed = 0, falseAlarms = 0; public init(caught: Int = 0, missed: Int = 0, falseAlarms: Int = 0) { self.caught = caught; self.missed = missed; self.falseAlarms = falseAlarms } }

public struct AgentTurn: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case running, waiting, held }
    public var id: UInt32, agent, why: String, mb: Int, state: State
    public var startsIn = 0, lasts = 0                   // seconds from now, and for how long
    public var bid = 0, behind: String?, tools: [String] = [], first = false, mayBid = true
    public var load: Double?                             // measured now, percent of the processor or graphics, whichever is more. Nil draws a gentle line
    public var paid = 0, waited = 0, seat: UInt64 = 0    // points it paid for its turn, seconds it has been waiting for one, and whose it is
    public var because = ""                              // one or two sentences: why it is running or waiting
    public init(id: UInt32, agent: String, why: String, mb: Int, state: State, startsIn: Int = 0, lasts: Int = 0, bid: Int = 0, behind: String? = nil, because: String = "") {
        self.id = id; self.agent = agent; self.why = why; self.mb = mb; self.state = state; self.startsIn = startsIn; self.lasts = lasts; self.bid = bid; self.behind = behind; self.because = because
    }
}
public struct AgentDecision: Codable, Identifiable, Equatable, Sendable { public var id = UUID(), date: Date, text: String; public init(date: Date = Date(), text: String) { self.date = date; self.text = text } }
/// Something TheGuard measured, in words, with what the agent said beside it.
public struct SignalNote: Identifiable, Equatable, Sendable {
    public var id, agent, signal, title, outcome: String, step: Step, date: Date
    public var measured: Double?, claimedMB: Int?, usedMB: Int?, says: String?, worth: Bool?
    public init(id: String, agent: String, signal: String, title: String, outcome: String, step: Step, date: Date, measured: Double? = nil, claimedMB: Int? = nil, usedMB: Int? = nil, says: String? = nil) {
        self.id = id; self.agent = agent; self.signal = signal; self.title = title; self.outcome = outcome; self.step = step; self.date = date
        self.measured = measured; self.claimedMB = claimedMB; self.usedMB = usedMB; self.says = says
    }
}
public struct AgentsState: Equatable, Sendable {
    public var sharing = true, roomMB = 0, keptFreeMB = 0
    public var turns: [AgentTurn] = [], decisions: [AgentDecision] = [], signals: [SignalNote] = [], more = 0, settled = 0      // `more`: signals not shown. `settled`: small ones today
    public var byBid = true, seats: [AgentSeat] = []    // whether bids count, and who is there, in the order they came
    public var overlaps: [SharedFiles] = []             // agents on the same files now
    public var rubric: Rubric?, week = Trial()
    public init() {}
}
/// Choosing `neverBid` again takes it back.
public enum AgentAct: String, CaseIterable, Sendable { case first, less, hold, neverBid
    public var title: String { switch self { case .first: return "Put it first"; case .less: return "Ask it to use less"; case .hold: return "Hold it"; case .neverBid: return "Never let it bid" } }
}
