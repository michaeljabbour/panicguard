import Foundation

/// How turns work, for the person. What agents are told is the same text they get.
public enum AgentGuide {
    public static let told = AgentPrompt.text.components(separatedBy: "\n\n")
    public static let first = ["The memory kept free", "You, and the app in front of you", "The agent you put first", "The highest bid", "The longest wait"]
    public static let short = ["No new claims", "The lowest bidder is asked to use less", "Then the next lowest is asked", "Only when memory is nearly gone, work is paused, and you’re asked"]
}

/// The stretch of time the turns are drawn on. It grows with the work, and stops at eight hours.
public struct TurnAxis: Equatable, Sendable {
    public let minutes: Int
    public init(_ turns: [AgentTurn]) {
        let end = turns.map { t in let (s, l) = (min(86_400, max(0, t.startsIn)), min(86_400, max(0, t.lasts))); return (t.state == .running || t.state == .held ? l : s + l) / 60 }.max() ?? 0
        minutes = [30, 60, 120, 240, 480].first { $0 >= end } ?? 480
    }
    public var marks: [(minute: Int, text: String)] {
        let step = minutes == 30 ? 10 : minutes == 60 ? 20 : minutes == 120 ? 60 : minutes / 4
        return stride(from: 0, to: minutes, by: step).map { m in (m, m == 0 ? "Now" : m < 60 ? "\(m) minutes" : m == 60 ? "1 hour" : "\(m / 60) hours") }
    }
    /// Where a turn starts and ends, from 0 to 1. Never outside, and never so short that it can't be seen.
    public func span(_ t: AgentTurn) -> (from: Double, to: Double) {
        let all = Double(minutes * 60), a = t.state == .waiting ? min(0.94, Double(max(0, t.startsIn)) / all) : 0
        return (a, min(1, max(a + 0.04, a + Double(max(0, t.lasts)) / all)))
    }
}

/// One thing a person can do about a turn. No `act` means let it carry on.
public struct AgentChoice: Equatable, Sendable { public let title: String, act: AgentAct?, enabled: Bool }

/// The words in the agents view.
public enum AgentWords {
    /// Text an agent wrote or could have chosen: one line, short, and unable to spill out of its row.
    public static func plain(_ s: String, _ limit: Int = 140) -> String {
        var run = 0, out = String.UnicodeScalarView()
        for u in Words.clean(String(s.unicodeScalars.prefix(limit * 4)), limit * 4).unicodeScalars {
            let mark = [.nonspacingMark, .enclosingMark].contains(u.properties.generalCategory); run = mark ? run + 1 : 0
            if run <= 2, !(u == " " && out.last == " ") { out.append(u) }
        }
        let c = String(out).trimmingCharacters(in: .whitespaces); return c.count <= limit ? c : c.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
    public static func name(_ s: String) -> String { let n = plain(s, 32); return n.isEmpty ? "An agent" : n }
    /// Text in another direction stays in its own place, and our sentences read left to right even when a name in front doesn't.
    public static func isolated(_ s: String) -> String { "\u{2068}\(s)\u{2069}" }
    public static func ours(_ s: String) -> String { "\u{200E}" + s }
    /// Its own words, kept apart from ours whichever way they are written.
    public static func says(_ s: String?) -> String { let t = plain(s ?? ""); return t.isEmpty ? "It says: nothing about it." : "It says: “\(isolated(t))”" }
    public static func size(_ mb: Int) -> String {
        let g = Double(max(0, mb)) / 1024
        return g < 0.95 ? "\(max(0, mb)) MB" : g >= 9.95 || abs(g - g.rounded()) < 0.05 ? "\(Int(g.rounded())) GB" : String(format: "%.1f GB", g)
    }
    public static func about(_ secs: Int) -> String {
        if secs < 45 { return "less than a minute" }; let m = Int((Double(secs) / 60).rounded())
        if m < 90 { return m == 1 ? "about a minute" : "about \(m) minutes" }
        let h = Int((Double(m) / 60).rounded()); return h > 24 ? "more than a day" : "about \(h) hours"
    }
    public static func count(_ n: Int) -> String { n > 0 && n < 10 ? ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"][n - 1] : "\(n)" }

    // MARK: turns

    public static func room(_ s: AgentsState) -> String { !s.sharing ? "Agents aren’t sharing" : s.roomMB < 256 ? "No room for more right now" : "Room for \(size(s.roomMB)) more" }
    public static func kept(_ s: AgentsState) -> String { !s.sharing ? "They can’t see what’s busy or wait their turn." : s.keptFreeMB > 0 ? "\(size(s.keptFreeMB)) is always kept free. No bid can touch it." : "Some memory is always kept free. No bid can touch it." }
    /// The second line of a row.
    public static func doing(_ t: AgentTurn) -> String {
        switch t.state {
        case .held: return "On hold"
        case .running: let w = plain(t.why); return w.isEmpty ? "Working" : w
        case .waiting: return (t.startsIn > 0 ? "Starts in " + about(t.startsIn) : "Waiting for room") + (t.behind.map { ", after " + name($0) } ?? "")
        }
    }
    /// Why it is running or waiting. The engine knows best; this fills in when it says nothing.
    public static func because(_ t: AgentTurn) -> String {
        let b = plain(t.because, 280); if !b.isEmpty { return b }
        switch t.state {
        case .held: return "Its work is on hold until you let it carry on."
        case .running: return t.lasts > 0 ? "There was room for it. It has \(about(t.lasts)) left." : "There was room for it. It should be nearly done."
        case .waiting: return "It needs \(size(t.mb)). " + (t.startsIn > 0 ? "It starts in \(about(t.startsIn))" : "It starts when there is room") + (t.behind.map { ", when \(name($0)) finishes." } ?? ".")
        }
    }
    /// What it is for, and any tool it has or needs to itself.
    public static func about(_ t: AgentTurn) -> String {
        let w = plain(t.why), u = Words.list(t.tools.prefix(3).map { plain($0, 40) }.filter { !$0.isEmpty })
        return [w.isEmpty ? "It didn’t say what for." : "It says: “\(isolated(w))”", u.isEmpty ? "" : (t.state == .waiting ? "Needs " : "Has ") + u + " to itself."].filter { !$0.isEmpty }.joined(separator: " ")
    }
    public static func bid(_ t: AgentTurn) -> (String, String) { t.first ? ("First", "your choice") : !t.mayBid ? ("No bid", "your choice") : ("\(min(999, max(0, t.bid)))", t.bid == 1 ? "point" : "points") }
    public static func spoken(_ t: AgentTurn) -> String {
        let b = bid(t); return "\(name(t.agent)), \(t.state == .running ? "running" : t.state == .waiting ? "waiting" : "on hold"). \(t.state == .held ? "" : doing(t) + ". ")\(size(t.mb)). \(b.0) \(b.1)."
    }
    public static func choices(_ t: AgentTurn) -> [AgentChoice] {
        [AgentChoice(title: t.first ? "Don’t put it first" : AgentAct.first.title, act: .first, enabled: true),
         AgentChoice(title: AgentAct.less.title, act: .less, enabled: t.state == .running),
         t.state == .held ? AgentChoice(title: "Let it carry on", act: nil, enabled: true) : AgentChoice(title: AgentAct.hold.title, act: .hold, enabled: true),
         AgentChoice(title: t.mayBid ? AgentAct.neverBid.title : "Let it bid again", act: .neverBid, enabled: true)]
    }

    // MARK: signals

    /// How a signal is drawn: its shape, and a few words under each end.
    public enum Shape: Equatable, Sendable { case over, unclaimed, helper, late, again(Int), pieces(Int), undone, changed, unseen, plain }
    public static func picture(_ s: SignalNote) -> (shape: Shape, left: String, right: String) {
        let used = s.usedMB.map(size), n = s.measured.map { $0.isFinite ? Int(min(9_999, max(0, $0))) : 0 } ?? 0, who = name(s.agent)
        if s.measured == nil, s.usedMB == nil, s.signal != "rules" { return (.unseen, who, "Couldn’t be measured") }
        let gb = used ?? size(Int(min(1e6, max(0, s.measured.flatMap { $0.isFinite ? $0 : nil } ?? 0)) * 1024))
        switch s.signal {
        case "over": return (.over, s.claimedMB.map { "Claimed " + size($0) } ?? "Claimed", used.map { "Used " + $0 } ?? "Used \(number(min(9_999, max(0, s.measured.flatMap { $0.isFinite ? $0 : nil } ?? 0)))) times that")
        case "unclaimed": return (.unclaimed, "Claimed nothing", "Used " + gb)
        case "loose": return (.helper, who, "Helper, " + gb)
        case "late": return (.late, "Last answer", n < 120 ? "\(n) seconds ago" : "\(n / 60) minutes ago")
        case "retries": return (.again(min(12, max(1, n))), "Told no", "Asked \(n) more \(n == 1 ? "time" : "times")")
        case "pieces": return (.pieces(min(24, max(2, n))), "One job", "\(n) pieces")
        case "undone": return (.undone, "You resumed it", n > 1 ? "Paused again, \(n) times" : "Paused again")
        case "rules": return (.changed, "TheGuard’s own files", "Changed")
        default: return (.plain, who, used.map { "Used " + $0 } ?? "")
        }
    }
    /// At most three, on hold first. Whatever is left out is added to the count.
    public static func shown(_ s: AgentsState) -> (signals: [SignalNote], more: Int) {
        let most = min(3, max(1, s.rubric?.show_at_most ?? 3)), v = s.signals.enumerated().sorted { ($1.element.step, $0.offset) < ($0.element.step, $1.offset) }.map(\.element)
        return (Array(v.prefix(most)), max(0, s.more) + max(0, v.count - most))
    }
    public static func lookAt(_ n: Int) -> String { n == 0 ? "Nothing to look at" : n == 1 ? "One thing to look at" : "\(count(n)) things to look at" }
    public static func rest(more: Int, settled: Int) -> String {
        [more == 0 ? "" : more == 1 ? "One more isn’t shown." : "\(count(more)) more aren’t shown.", settled == 0 ? "" : settled == 1 ? "One smaller thing today settled itself." : "\(count(settled)) smaller things today settled themselves."].filter { !$0.isEmpty }.joined(separator: " ")
    }
    public static func answered(_ n: Int) -> String { n == 1 ? "Your answer is kept, and the next change to the rubric is tried against it." : "Your answers are kept, and the next change to the rubric is tried against them." }

    // MARK: the rubric

    public enum Limit: String, CaseIterable, Sendable { case note, less, hold
        public var title: String { self == .note ? "Write it down" : self == .less ? "Ask for less" : "Nothing new" }
        public var path: WritableKeyPath<RubricSignal, Double> { self == .note ? \.note : self == .less ? \.less : \.hold }
    }
    static func number(_ x: Double) -> String { let r = (x * 100).rounded() / 100; return r == r.rounded() && abs(r) < 1e9 ? "\(Int(r))" : String(format: "%.2f", r).replacingOccurrences(of: "0+$", with: "", options: .regularExpression) }
    public static func limit(_ s: RubricSignal, _ x: Double) -> String { number(x) + (s.measure == "used_over_claimed" ? "×" : s.measure.hasSuffix("_gb") ? " GB" : s.measure.hasSuffix("_secs") ? " s" : "") }
    public static func editing(_ s: RubricSignal, _ l: Limit) -> String { plain(s.asks).trimmingCharacters(in: CharacterSet(charactersIn: "?")) + ": " + (l == .hold ? "start nothing new" : l.title.lowercased()) + " at " + limit(s, s[keyPath: l.path]) }
    /// How far a limit can move, and by how much at a time. It always reaches the value it has.
    public static func range(_ s: RubricSignal, _ l: Limit) -> (from: Double, to: Double, step: Double) {
        let r: (Double, Double, Double) = ["over": (1, 3, 0.05), "unclaimed": (0, 16, 0.5), "loose": (0, 8, 0.1), "late": (30, 120, 5), "retries": (1, 20, 1), "pieces": (2, 40, 1), "undone": (1, 5, 1), "rules": (1, 2, 1)][s.id] ?? (0, max(1, s.hold * 2), max(1, s.hold * 2) / 40)
        let x = s[keyPath: l.path]; return (min(r.0, x), max(r.1, x), r.2)
    }
    /// `x` moved to the nearest stop.
    public static func snap(_ x: Double, _ r: (from: Double, to: Double, step: Double)) -> Double { let v = min(r.to, max(r.from, r.from + ((x - r.from) / r.step).rounded() * r.step)); return (v * 1000).rounded() / 1000 }

    public struct Verdict: Equatable, Sendable { public let text: String, same: Bool, refused: Bool }
    private static func times(_ n: Int) -> String { n == 1 ? "once" : "\(n) times" }
    /// How a change would have done, before it is used. The engine has the last word when the person asks to use it.
    public static func verdict(old: Rubric, new: Rubric, week: Trial, trial: Trial) -> Verdict {
        func no(_ s: String) -> Verdict { Verdict(text: "Refused. " + s, same: false, refused: true) }
        let mattered = week.caught + week.missed
        if old.signals == new.signals {
            if mattered + week.falseAlarms == 0 { return Verdict(text: "Nothing this week to try a change on yet.", same: true, refused: false) }
            return Verdict(text: "This week it caught " + (mattered == 0 ? "nothing that mattered" : week.missed == 0 ? (mattered == 1 ? "the one that mattered" : "all \(mattered) that mattered") : "\(week.caught) of \(mattered) that mattered") + ", and spoke up \(times(week.falseAlarms)) for nothing.", same: true, refused: false)
        }
        if new.signals.contains(where: { !($0.note <= $0.less && $0.less <= $0.hold) }) { return no("Each limit has to be at least the one before it.") }
        if trial.missed > week.missed { return no("This week it would have missed \(trial.missed - week.missed) that mattered.") }
        for s in new.signals { for c in s.cases { let now = step(s, c.is); if now != c.then { let x = c.is.map { limit(s, $0) } ?? "A missing reading"; return no("\(x) should \(does(c.then)), and now it would \(does(now)).") } } }
        let fewer = week.falseAlarms - trial.falseAlarms
        if fewer < 0, trial.caught <= week.caught { return no("It would speak up \(times(-fewer)) more for nothing, and catch nothing new.") }
        let more = trial.caught - week.caught
        return Verdict(text: "Passed. " + (more > 0 ? "It catches \(more) more that mattered" : trial.caught == 0 ? "It does as well as before" : trial.missed == 0 ? "It still catches all \(trial.caught)" : "It still catches \(trial.caught)") + (fewer > 0 ? ", with \(fewer) fewer false alarm\(fewer == 1 ? "" : "s") a week." : fewer < 0 ? ", with \(-fewer) more false alarm\(fewer == -1 ? "" : "s") a week." : "."), same: false, refused: false)
    }
    private static func step(_ s: RubricSignal, _ x: Double?) -> Step { guard let x, x.isFinite else { return .less }; return x >= s.hold ? .hold : x >= s.less ? .less : x >= s.note ? .note : .fine }
    private static func does(_ s: Step) -> String { switch s { case .fine: return "count as fine"; case .note: return "only be written down"; case .less: return "mean asking for less"; case .hold: return "mean it starts nothing new" } }
    public static func refusal(_ why: [String]) -> String { let r = why.prefix(3).map { plain($0, 160) }.filter { !$0.isEmpty }.joined(separator: " "); return r.hasPrefix("Refused") ? r : "Refused. " + r }
}
