import Foundation

/// Something a right-click offers. The words here are the table's. A menu may add the app's or the agent's name.
public enum Deed: String, CaseIterable, Sendable {
    case open, openConsole, earlier, feedback, snooze, settings, leave
    case pause, ask, reveal, neverPause, quit
    case openKinds, closeKinds, oneList
    case rank, history, monitor
    case todaysUses, access, tellEveryTime
    case first, less, hold, neverBid
    case goHere, replay, copy, copyReport
    case snoozeHour, console, feedbackAbout
    public var title: String {
        switch self {
        case .open: return "Open"; case .openConsole: return "Console"; case .earlier: return "Earlier today"; case .feedback: return "Send feedback"; case .snooze: return "Snooze"; case .settings: return "Settings"; case .leave, .quit: return "Quit"
        case .pause: return "Pause"; case .ask: return "Ask"; case .reveal: return "Show in Finder"; case .neverPause: return "Never pause"
        case .openKinds: return "Open every kind"; case .closeKinds: return "Close every kind"; case .oneList: return "Show as one list"
        case .rank: return "Rank"; case .history: return "Show its history"; case .monitor: return "Open Activity Monitor"
        case .todaysUses: return "Show today\u{2019}s uses"; case .access: return "Change access"; case .tellEveryTime: return "Tell me every time"
        case .first: return AgentAct.first.title; case .less: return AgentAct.less.title; case .hold: return AgentAct.hold.title; case .neverBid: return AgentAct.neverBid.title
        case .goHere: return "Go to this moment"; case .replay: return "Replay from here"; case .copy: return "Copy"; case .copyReport: return "Copy the report"
        case .snoozeHour: return "Snooze for an hour"; case .console: return "Open the console"; case .feedbackAbout: return "Send feedback about it"
        }
    }
    // The same words with a name or a state in them. The menu, the console and the alerts all take them from here.
    public static func pause(held: Bool) -> String { held ? "Resume" : Deed.pause.title }
    public static func ask(_ agent: String?) -> String { "\(Deed.ask.title) \(agent ?? "an agent") about it" }
    public static func neverPause(kept: Bool) -> String { kept ? "Allow pausing" : Deed.neverPause.title + " it" }
    public static let quitIt = Deed.quit.title + " it\u{2026}"
    /// Always last, in its own colour, and it always asks first.
    public var quits: Bool { self == .quit || self == .leave }
}

public enum Press: String, CaseIterable, Sendable {
    case up = "Up", down = "Down", left = "Left", right = "Right", enter = "Return", space = "Space", one = "1", two = "2", three = "3", tab = "Tab", escape = "Escape", hotKey = "Control Option Command G"
    /// Opens the right-click list of whatever the keyboard is on.
    case more = "Control Return"
}

/// What every part does when someone points, clicks, right-clicks or uses the keyboard. This is the contract, and tests hold the real views to it.
public struct ActionRow: Identifiable, Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable { case mark, line, pauseButton, cord, reading, sense, bundle, turn, record, crash, report, alert }
    public var id: Part { part }
    public let part: Part, name, point, click: String, more: [Deed], keyboard: String, keys: [Press]
    public var rightClick: String { more.map(\.title).joined(separator: ", ") }
}

public enum ActionTable {
    static let app: [Deed] = [.pause, .ask, .reveal, .neverPause, .quit], time: [Deed] = [.goHere, .replay, .ask, .copy]
    public static let rows: [ActionRow] = [
        .init(part: .mark, name: "The mark in the menu bar", point: "Says how the computer is", click: "Opens the menu", more: [.open, .openConsole, .earlier, .feedback, .snooze, .settings, .leave], keyboard: "Control Option Command G", keys: [.hotKey]),
        .init(part: .line, name: "An app\u{2019}s line", point: "Brightens it. Its right-click says how it\u{2019}s doing", click: "Raises it into its last hour", more: app, keyboard: "Up and Down to move, Return to open", keys: [.up, .down, .enter]),
        .init(part: .pauseButton, name: "The pause button", point: "Brightens its app. Its right-click warns that calls and downloads may drop", click: "Pauses, or resumes", more: app, keyboard: "Space", keys: [.space]),
        .init(part: .cord, name: "A cord", point: "Brightens it. Its right-click lists its apps", click: "Parts it into its apps", more: [.openKinds, .closeKinds, .oneList], keyboard: "Return", keys: [.enter]),
        .init(part: .reading, name: "Memory, CPU, GPU", point: "Nothing. Its right-click names who uses most", click: "Ranks the apps by it", more: [.rank, .history, .monitor], keyboard: "1, 2 and 3", keys: [.one, .two, .three]),
        .init(part: .sense, name: "Microphone, camera, screen, keyboard", point: "Nothing. Its right-click names who used it", click: "Shows that name beside it", more: [.todaysUses, .access, .tellEveryTime], keyboard: "Tab, then Return", keys: [.tab, .enter]),
        .init(part: .bundle, name: "A bundle in the console", point: "Explains it, and dims the rest", click: "Follows that app as you move through time", more: app, keyboard: "Tab, then Space to pause", keys: [.tab, .space]),
        .init(part: .turn, name: "An agent\u{2019}s turn", point: "Highlights it", click: "Says why it\u{2019}s running or waiting", more: [.first, .less, .hold, .neverBid], keyboard: "Tab, then Return", keys: [.tab, .enter]),
        .init(part: .record, name: "The time record", point: "Reads out that moment", click: "Goes there. Drag to move through time", more: time, keyboard: "Left and Right", keys: [.left, .right]),
        .init(part: .crash, name: "A crash mark", point: "Says what crashed, and when", click: "Opens its report", more: time, keyboard: "Tab, then Return", keys: [.tab, .enter]),
        .init(part: .report, name: "A report", point: "Highlights it", click: "Shows what happened", more: [.ask, .reveal, .copyReport], keyboard: "Tab, then Return", keys: [.tab, .enter]),
        .init(part: .alert, name: "An alert", point: "Waits for as long as you point at it", click: "Does what the button says", more: [.snoozeHour, .console, .feedbackAbout], keyboard: "Escape gives the safe answer", keys: [.escape]),
    ]
    public static subscript(_ p: ActionRow.Part) -> ActionRow { rows.first { $0.part == p }! }
}
