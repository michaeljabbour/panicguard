import CoreGraphics
import Foundation

// Arriving, leaving and coming back. The rules are here, where they can be tested; the windows are in the app.

/// The mark: one line waves, meets the felt, and goes still. Each state has its own shape, so colour is never needed.
public enum Mark: String, CaseIterable, Sendable {
    case well, watching, strain, help, paused
    public static func of(_ l: Level, paused: Bool, watched: Bool) -> Mark { paused ? .paused : l == .critical ? .help : l == .warning ? .strain : watched ? .watching : .well }
    public var says: String { switch self { case .well: return "all is well"; case .watching: return "an app is watching or listening"; case .strain: return "under strain"; case .help: return "needs attention now"; case .paused: return "an app is paused" } }

    public static let size = CGSize(width: 20, height: 14)
    private struct Shape { var from, to, tall, half, width: Double, felt: CGRect? = nil, round = 1.0, tail: ClosedRange<Double>? = nil, bead = 0.0 }
    private var shape: Shape {
        let felt = CGRect(x: 10.2, y: 2.6, width: 4, height: 8.8)
        switch self {
        case .well: return Shape(from: 1, to: 9.6, tall: 3.45, half: 4.4, width: 1.6, felt: felt, tail: 15.6...19)
        case .watching: return Shape(from: 1, to: 9.6, tall: 3.45, half: 4.4, width: 1.6, felt: felt, bead: 2)
        case .strain: return Shape(from: 1.5, to: 9.1, tall: 2.9, half: 4.3, width: 2.7, felt: CGRect(x: 10.4, y: 1.6, width: 4, height: 10.8), tail: 16.4...18.6)
        case .help: return Shape(from: 2, to: 18, tall: 4.2, half: 5.35, width: 3.2)
        case .paused: return Shape(from: 1, to: 9.2, tall: 0, half: 4.4, width: 1.6, felt: CGRect(x: 7, y: 2, width: 6, height: 10), round: 1.3, tail: 14.6...19)
        }
    }
    /// Draws into a 20 by 14 space with y pointing down. `drawn` runs from 0 to 1 as it appears: a line, then a wave, then the felt.
    public func draw(in c: CGContext, drawn p: Double = 1, ink: CGColor, felt: CGColor) {
        func part(_ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (p - a) / (b - a))); return x * x * (3 - 2 * x) }
        let s = shape, grown = part(0, 0.35), up = part(0.35, 0.65), down = part(0.65, 1), tall = s.tall == 0 ? 3.45 * (1 - down) : s.tall
        c.saveGState(); defer { c.restoreGState() }
        c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(ink); c.setLineWidth(s.width)
        // Until the felt has landed it is one line from end to end.
        let first = s.from, last = down < 1 ? 20 - s.from : s.to, end = first + (last - first) * grown, edge = s.felt?.minX ?? 20
        for i in 0...80 {
            let x = first + (end - first) * Double(i) / 80, y = 7 - tall * up * (x > edge ? 1 - down : 1) * sin((x - first) / s.half * .pi), q = CGPoint(x: x, y: y)
            if i == 0 { c.move(to: q) } else { c.addLine(to: q) }
        }
        c.strokePath()
        if down == 1, let t = s.tail { c.move(to: CGPoint(x: t.lowerBound, y: 7)); c.addLine(to: CGPoint(x: t.upperBound, y: 7)); c.strokePath() }
        if let f = s.felt, down > 0 { c.setAlpha(down); c.setFillColor(felt); c.addPath(CGPath(roundedRect: f.offsetBy(dx: 0, dy: (down - 1) * 5), cornerWidth: s.round, cornerHeight: s.round, transform: nil)); c.fillPath() }
        if s.bead > 0, down == 1 { c.setFillColor(ink); c.fillEllipse(in: CGRect(x: 17.6 - s.bead, y: 7 - s.bead, width: s.bead * 2, height: s.bead * 2)) }
    }
}

/// What first run shows before Start, and what Start writes. Nothing is written before that.
public struct FirstRun: Equatable, Sendable {
    public var login, autoPause, matches, share: Bool
    /// "never", "ask" or "tell": what agents may do after Start. A choice made earlier stays.
    public let pausing: String
    private let had: [Bool]

    /// `saved` holds only what is in the settings now. Someone upgrading sees what they already have.
    public init(saved: [String: Any], upgrading: Bool, login now: Bool) {
        login = now || !upgrading; autoPause = saved["autoPause"] as? Bool ?? true; share = saved["agentsShare"] as? Bool ?? true
        matches = (saved["finish"] as? String ?? "system") == "system"
        pausing = saved["agentsPause"] as? String ?? (saved["agentsAct"] as? Bool).map { $0 ? "tell" : "ask" } ?? "tell"
        had = [autoPause, share, matches]
    }
    public static let keys = ["autoPause", "agentsShare", "finish", "agentsPause", "agentsAct"]
    /// Only what was changed, so nothing else a person chose is touched. Opening at login is asked of macOS, not saved here.
    public func writes(dark: Bool) -> [String: Any] {
        var w: [String: Any] = ["welcomed": true]
        if autoPause != had[0] { w["autoPause"] = autoPause }
        if share != had[1] { w["agentsShare"] = share }
        if !share, pausing == "tell" { w["agentsPause"] = "ask" }        // that line also said they may pause apps
        if matches != had[2] { w["finish"] = matches ? "system" : dark ? "black" : "stone" }
        return w
    }
    public var agents: String { switch pausing {
        case "never": return "Let AI agents take turns. They can’t pause apps"
        case "ask": return "Let AI agents take turns. Ask me before they pause an app"
        default: return "Let AI agents take turns and pause apps. Tell me each time" } }

    public enum Showing: Equatable, Sendable { case now, whenAsked, never }
    /// Once. At login nothing opens, so then it waits until the person clicks the mark.
    public static func when(welcomed: Bool, seen: Bool, atLogin: Bool) -> Showing { welcomed || seen ? .never : atLogin ? .whenAsked : .now }
}

public enum Leave: Equatable, Sendable {
    case ask, farewell, go
    /// Only a person in front of TheGuard is ever asked. A signal, a logout, a shutdown or another program never waits.
    public static func how(held: Int, person: Bool, answered: Bool, menuOpen: Bool, still: Bool) -> Leave {
        !person || answered ? .go : held > 0 ? .ask : menuOpen && !still ? .farewell : .go
    }
}

public enum NewVersion {
    /// One card for each version, when nothing else is going on, and never just after starting.
    public static func tell(_ v: String, told: String?, upFor s: TimeInterval, quiet: Bool) -> Bool { v != told && s >= 600 && quiet }
    /// Whether this is the first start of a newer version. `ran` is the one that ran last, which versions before 0.6.3 didn't write down. Someone new has updated nothing.
    public static func updated(ran: String?, mine: String, known: Bool) -> Bool { ran.map { Updates.isNewer(mine, than: $0) } ?? known }
}

extension Words {
    public static func leaving(_ held: [String]) -> Message { Message("Quit TheGuard?", "\(list(held)) will start running again. After that, nothing holds an app back if memory runs out.") }
    public static func back(_ held: [String]) -> Message {
        Message("\(list(held)) \(held.count == 1 ? "is" : "are") running again", "TheGuard closed unexpectedly while it was holding \(held.count == 1 ? held[0] : "them"). It let go as soon as it opened again.")
    }
    public static func newer(_ v: String, mine: String) -> Message { Message("Version \(v) is available", "You have \(mine). TheGuard never installs anything by itself.") }
    public static func updated(_ mine: String) -> Message { Message("TheGuard is now version \(mine)", "The update is in, and it's watching again.") }
}
