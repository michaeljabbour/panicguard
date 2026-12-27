import Foundation

/// The few fields used from GitHub's answer about one issue. Everything in it was written by strangers, so it is only ever shown as text.
public struct GitHubIssue: Equatable, Sendable {
    public var number: Int, title: String, body = "", open = true, reason: String?, labels: [String] = [], milestone: String?
    public var comments = 0, author: Int?
    public init(number: Int, title: String) { self.number = number; self.title = title }

    init?(_ o: [String: Any]) {
        guard let n = o["number"] as? Int, n > 0, let t = o["title"] as? String, o["pull_request"] == nil else { return nil }
        number = n; title = Words.clean(t, 120); body = String((o["body"] as? String ?? "").prefix(20_000)); open = o["state"] as? String != "closed"
        reason = o["state_reason"] as? String; labels = (o["labels"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        milestone = ((o["milestone"] as? [String: Any])?["title"] as? String).map { Words.clean($0, 20) }; comments = o["comments"] as? Int ?? 0; author = (o["user"] as? [String: Any])?["id"] as? Int
    }
    public static func list(_ d: Data) -> [GitHubIssue]? { (try? JSONSerialization.jsonObject(with: d) as? [[String: Any]])?.compactMap(GitHubIssue.init) }
    public static func one(_ d: Data) -> GitHubIssue? { (try? JSONSerialization.jsonObject(with: d) as? [String: Any]).flatMap(GitHubIssue.init) }

    /// Which one carries this code. It has to stand on a line of its own, so text that merely mentions it doesn't count. The first one wins.
    public static func find(_ code: String, _ all: [GitHubIssue]) -> GitHubIssue? {
        all.filter { $0.body.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == code } }.min { $0.number < $1.number }
    }
}

/// What people answered. Comments from bots don't count, and neither does whoever opened it adding to their own report.
public struct GitHubReplies: Equatable, Sendable {
    public var count = 0, latest: String?, latestID: Int?
    public init(count: Int = 0, latest: String? = nil, latestID: Int? = nil) { self.count = count; self.latest = latest; self.latestID = latestID }
    public init?(_ d: Data, author: Int?) {
        guard let all = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        for c in all {
            let u = c["user"] as? [String: Any], maker = ["OWNER", "MEMBER", "COLLABORATOR"].contains(c["author_association"] as? String ?? "")
            guard u?["type"] as? String != "Bot", maker || u?["id"] as? Int != author else { continue }
            count += 1
            if maker, let t = c["body"] as? String, let id = c["id"] as? Int { let s = Words.clean(t, 500); if !s.isEmpty { latest = s; latestID = id } }
        }
    }
}

public enum FeedbackStatus: Codable, Equatable, Sendable {
    /// An agent wrote it and nobody has read it yet. The person said no. The person has yet to send it on GitHub.
    case asked, declined, waiting
    case sent, seen, working, done(version: String?), notPlanned, duplicate, gone

    public init(_ i: GitHubIssue, replies: Int) {
        func has(_ l: String) -> Bool { i.labels.contains { $0.caseInsensitiveCompare(l) == .orderedSame } }
        if i.open { self = has("in progress") ? .working : replies > 0 || has("seen") ? .seen : .sent }
        else { self = i.reason == "not_planned" ? .notPlanned : i.reason == "duplicate" ? .duplicate : .done(version: i.milestone.map { String($0.drop { $0 == "v" }) }) }
    }
    /// For programs.
    public var short: String {
        switch self {
        case .asked: return "asked"; case .declined: return "declined"; case .waiting: return "waiting"; case .sent: return "sent"; case .seen: return "seen"; case .working: return "in_progress"
        case .done: return "done"; case .notPlanned: return "not_planned"; case .duplicate: return "duplicate"; case .gone: return "gone"
        }
    }
    /// For people. `mine` is the version running here.
    public func words(mine: String? = nil) -> String {
        switch self {
        case .asked: return "Waiting for you to read it"
        case .declined: return "You chose not to send it"
        case .waiting: return "Waiting for you to send it on GitHub"
        case .sent: return "Sent"
        case .seen: return "Someone has read it"
        case .working: return "Being worked on"
        case .done(let v?): return "Done, in version \(v)" + (mine.map { !Updates.isNewer(v, than: $0) && Updates.isNewer(v, than: "0") ? ". You have it" : "" } ?? "")
        case .done: return "Done"
        case .notPlanned: return "Not planned. The reason is on GitHub"
        case .duplicate: return "Already reported. The details are on GitHub"
        case .gone: return "It\u{2019}s no longer on GitHub"
        }
    }
    /// The same, for an agent asking about it.
    public var toldToAgents: String {
        switch self { case .asked: return "Waiting for a person to read it"; case .declined: return "The person chose not to send it"; case .waiting: return "Waiting for the person to send it on GitHub"; default: return words() }
    }
    /// How far along its line is drawn.
    public var along: Double {
        switch self { case .asked, .declined, .waiting: return 0; case .sent: return 0.15; case .seen: return 0.33; case .working: return 0.66; default: return 1 }
    }
    public var ended: Bool { switch self { case .done, .notPlanned, .duplicate, .gone: return true; default: return false } }
    public var onGitHub: Bool { switch self { case .asked, .declined, .waiting: return false; default: return true } }
}
