import Foundation

/// What the voice says and when, as rules with no sound in them. `Sound` plays what this decides. Windows and Linux have the same rules in `voice.rs`, so a change belongs in both.
///
/// One thing is said at a time, newest truth first. What was just said isn't said again: a repeat is shorter, and after a few the voice rests and leaves it to the sound.
public struct Speaker {
    /// Why the voice would speak.
    public enum Cause: CaseIterable, Sendable {
        /// Nothing could be paused.
        case short
        /// Apps are paused already, and it isn't enough.
        case stillShort
        case appPaused, appsPaused, agentsPaused, hot
        /// The list of what was paused is damaged.
        case unsure
        /// Memory is back, and nothing is paused.
        case clear
        /// Memory is back, and something can be resumed.
        case resume

        public var over: Bool { self == .clear || self == .resume }
        /// The computer is still in danger, and only the person can help.
        var urgent: Bool { self == .short || self == .stillShort }
        var memory: Bool { self != .hot && self != .unsure }
        var rank: Int { switch self { case .short, .stillShort: 5; case .appPaused, .appsPaused, .agentsPaused: 4; case .clear, .resume: 3; case .hot: 2; case .unsure: 1 } }
        /// Causes that would sound like the same thing said twice.
        func like(_ o: Cause) -> Bool { memory == o.memory && rank == o.rank }
        /// Whether it's worth cutting `now` short for this. Even then, the sentence being said is finished.
        public func interrupts(_ now: Cause) -> Bool { memory && rank != now.rank && (over || rank > now.rank) }
        var whole: [Part] {
            switch self {
            case .short: [.memoryFull, .saveWork, .quitApp]
            case .stillShort: [.memoryFull, .notEnough, .saveWork]
            case .appPaused: [.memoryRanLow, .appPaused, .checkScreen]
            case .appsPaused: [.memoryRanLow, .appsPaused, .checkScreen]
            case .agentsPaused: [.memoryRanLow, .agentsPaused, .checkScreen]
            case .hot: [.tooHot, .saveWork, .coolDown]
            case .unsure: [.mayBePaused, .checkScreen]
            case .clear: [.memoryNormal, .carryOn]
            case .resume: [.memoryNormal, .safeToResume]
            }
        }
        /// For the second time in ten minutes.
        var brief: [Part] {
            switch self {
            case .short, .stillShort: [.memoryFull, .saveWork]
            case .appPaused: [.appPaused]
            case .appsPaused: [.appsPaused]
            case .agentsPaused: [.agentsPaused]
            case .hot: [.tooHot]
            case .unsure: []
            case .clear: [.memoryNormal]
            case .resume: [.safeToResume]
            }
        }
        /// Chris has three whole lines and no parts.
        var line: String? { switch self { case .appPaused: "paused"; case .short, .stillShort, .appsPaused, .agentsPaused: "critical"; case .clear, .resume: "clear"; case .hot, .unsure: nil } }
    }
    /// One short sentence, recorded in five phrasings.
    public enum Part: String, CaseIterable, Sendable {
        case memoryFull = "memory-full", memoryRanLow = "memory-ran-low", tooHot = "too-hot", mayBePaused = "may-be-paused", appPaused = "app-paused", appsPaused = "apps-paused", agentsPaused = "agents-paused", notEnough = "not-enough"
        case saveWork = "save-work", quitApp = "quit-app", coolDown = "cool-down", checkScreen = "check-screen", memoryNormal = "memory-normal", safeToResume = "safe-to-resume", carryOn = "carry-on"
        /// "So I paused an app" needs something before it, and "Then quit something" needs an instruction.
        func fits(_ n: Int, after: Part?) -> Bool {
            switch self { case .appPaused, .appsPaused, .agentsPaused, .notEnough: n != 3 || after != nil; case .quitApp, .coolDown: n == 1 || after == .saveWork; default: true }
        }
        var asks: Bool { [.saveWork, .quitApp, .coolDown, .checkScreen].contains(self) }
    }
    public static let phrasings = 5
    /// Seconds: something said again within this is said briefly.
    static let again: TimeInterval = 600
    /// After this many alarms in this long, the voice rests.
    static let many = 3, during: TimeInterval = 1800
    /// While it rests, it still says what only the person can fix, this far apart.
    static let apart: TimeInterval = 300
    /// The same instruction isn't given twice within this.
    static let told: TimeInterval = 60
    /// What waited longer than this is no longer news. The notice is still on the screen.
    static let stale: TimeInterval = 20

    private var waiting: [(cause: Cause, at: TimeInterval)] = [], spoken: [(cause: Cause, at: TimeInterval)] = []
    private var asked: [Part: TimeInterval] = [:], bags: [Part: [Int]] = [:], last: [Part: Int] = [:], alarm = false
    private let roll: (Int) -> Int
    public init(roll: @escaping (Int) -> Int = { Int.random(in: 0..<$0) }) { self.roll = roll }

    /// Something happened. Whatever it makes untrue is forgotten.
    public mutating func ask(_ cause: Cause, _ now: TimeInterval) {
        var c = cause
        if c.memory {
            let was = waiting.first { $0.cause.memory }?.cause
            if let was, was == .appPaused || was == .appsPaused { if c == .appPaused { c = .appsPaused } else if c == .agentsPaused { c = was } }
            waiting.removeAll { $0.cause.memory }
            if c.over, !alarm { return }        // nobody was told it began, so nobody needs to be told it's over
        } else { waiting.removeAll { $0.cause == c } }
        waiting.append((c, now))
    }
    /// The person has answered, or has turned the voice off.
    public mutating func hush() { waiting = [] }
    /// What to say next, as the names of recordings. `lines` is for a voice that has only whole lines.
    public mutating func next(_ now: TimeInterval, lines: Bool = false) -> (cause: Cause, words: [String])? {
        waiting.removeAll { now - $0.at > Self.stale }; spoken.removeAll { now - $0.at >= Self.during }
        while let i = waiting.indices.max(by: { waiting[$0].cause.rank < waiting[$1].cause.rank }) {
            let c = waiting.remove(at: i).cause, w = words(c, now, lines)
            if !w.isEmpty { spoken.append((c, now)); if c.memory { alarm = !c.over }; return (c, w) }
        }
        return nil
    }
    private mutating func words(_ c: Cause, _ now: TimeInterval, _ lines: Bool) -> [String] {
        let since = spoken.filter { $0.cause.like(c) }.map { now - $0.at }.min(), again = since.map { $0 < Self.again } ?? false
        if !c.over, spoken.filter({ !$0.cause.over }).count >= Self.many, !(c.urgent && since.map { $0 >= Self.apart } ?? true) { return [] }
        if lines { guard let l = c.line, !again || c.urgent || c.over else { return [] }; return [l] }
        let parts = (again ? c.brief : c.whole).filter { p in !(p.asks && asked[p].map { now - $0 < Self.told } ?? false) }
        var before: Part?, out: [String] = []
        for p in parts { out.append("\(p.rawValue)-\(pick(p, after: before))"); before = p; if p.asks { asked[p] = now } }
        return out
    }
    /// All five are used before any comes back, and never one twice in a row.
    mutating func pick(_ p: Part, after: Part?) -> Int {
        let was = last[p], good = { (n: Int) in p.fits(n, after: after) && n != was }
        var bag = bags[p] ?? []; if !bag.contains(where: good) { bag = Array(1...Self.phrasings) }
        let fit = bag.filter(good), n = fit.isEmpty ? 1 : fit[roll(fit.count)]
        bag.removeAll { $0 == n }; bags[p] = bag; last[p] = n; return n
    }
}
