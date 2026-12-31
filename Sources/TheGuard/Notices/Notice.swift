import Foundation
import TheGuardCore

/// Something TheGuard said, and when. Earlier today shows these.
struct Event: Codable, Identifiable { var id = UUID(); var date = Date(); var text: String }

struct AgentAsk: Equatable, Sendable {
    var who, verb, app, reason: String
    var exactly: [Int32: UInt64] = [:]        // the processes the person is being asked about, and no others
    var agent: AgentID?
}

/// One thing TheGuard has to say. `Watch.board` decides which one is open.
struct AlertItem: Identifiable {
    enum Kind {
        case critical, paused(PausedApp)
        case filling(String?), safe, ask(AgentAsk), report(String), capture, quit(PausedApp)        // filling: the app that can be paused, if one can. report: the code of what an agent wrote
        case warning, good, crash(PanicReport), privacy(Access), agentPaused(PausedApp), reply(String), update, updated
    }
    fileprivate(set) var id = UUID()
    var at = Date()
    var kind: Kind
    var message: Message
    var iconPath: String?
    var confirming = false
    /// What it's about, when its kind alone doesn't say. Two notices about the same thing are one notice.
    var about: String?

    enum Rank: Int, Comparable { case emergency, question, news; static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue } }
    var rank: Rank {
        switch kind {
        case .critical, .paused: return .emergency
        case .filling, .safe, .ask, .report, .capture, .quit, .agentPaused: return .question        // whatever is paused waits for an answer
        default: return .news
        }
    }
    /// Only while the computer itself is in trouble.
    var urgent: Bool { rank == .emergency }
    /// News leaves by itself. A crash is told once, ever, so it waits to be read.
    var fades: Bool { if case .crash = kind { return false }; return rank == .news }
    /// An agent's request may make no sense later.
    var expires: Bool { switch kind { case .ask, .report: return true; default: return false } }

    var key: String {
        if let about { return about }
        switch kind {
        case .critical: return "critical"; case .paused(let a): return "paused \(a.id)"; case .filling: return Self.memory; case .safe: return "safe"
        case .ask(let r): return "ask \(r.who) \(r.verb) \(r.app)"; case .report(let c): return "report \(c)"; case .capture: return "capture"; case .quit(let a): return "quit \(a.name)"
        case .warning: return "warning \(message.title)"; case .good: return "good \(message.title)"; case .crash: return "crash"; case .privacy(let x): return "privacy \(x.id)"
        case .agentPaused(let a): return "agent \(a.name)"; case .reply(let c): return "reply \(c)"; case .update: return "update"; case .updated: return "updated"
        }
    }
    static let memory = "memory"

    var clip: Sound.Clip {
        switch kind { case .critical, .paused: return .emergency; case .good, .safe: return .allClear; case .agentPaused: return .held; case .ask, .report, .quit: return .question; default: return .news }
    }
    /// The start of a report about this notice. It never names an app: only the person may do that.
    var plainly: String {
        switch kind {
        case .critical: return "The notice that memory is almost gone"
        case .paused: return "The notice that an app was paused"
        case .filling: return "The notice that an app is filling up memory"
        case .safe: return "The notice that an app is safe to resume"
        case .ask: return "The notice that an agent wants to pause or resume an app"
        case .report: return "The notice that an agent wants to report something"
        case .capture: return "The notice that screen recording is stuck"
        case .quit: return "The question before quitting an app"
        case .warning: return "The notice that my Mac is busy, hot or low on memory"
        case .good: return "The notice that things are back to normal"
        case .crash: return "The notice after a crash"
        case .privacy: return "The notice about the camera, microphone, screen or keyboard"
        case .agentPaused: return "The notice that an agent paused an app"
        case .reply: return "The notice about my own report"
        case .update: return "The notice about a new version"
        case .updated: return "The notice that TheGuard was updated"
        }
    }
    func replacing(_ old: AlertItem) -> AlertItem { var a = self; a.id = old.id; return a }
}
