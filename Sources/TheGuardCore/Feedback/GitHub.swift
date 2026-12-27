import Foundation

/// Reads the project's public issues, without an account. It says nothing about the person, and never sends anything they wrote.
public struct GitHub: Sendable {
    /// An answer's status and what was in it. Nil when there was no answer. Tests put their own in place of it.
    public typealias Fetch = @Sendable (URL) async -> (Int, Data)?
    let fetch: Fetch
    public init(fetch: @escaping Fetch = GitHub.live) { self.fetch = fetch }

    static let api = "https://api.github.com/repos/michaeljabbour/theguard/issues"
    public static func page(_ n: Int) -> URL { URL(string: "https://github.com/michaeljabbour/theguard/issues/\(n)")! }
    /// The only pages Feedback may open.
    public static func mayOpen(_ u: URL) -> Bool { u.scheme == "https" && u.host == "github.com" && u.path.hasPrefix("/michaeljabbour/theguard/issues/") }

    public static let live: Fetch = { u in
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 40; c.httpCookieStorage = nil; c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "TheGuard", "Accept": "application/vnd.github+json"]
        let s = URLSession(configuration: c); defer { s.finishTasksAndInvalidate() }
        guard let (d, r) = try? await s.data(from: u), let h = r as? HTTPURLResponse, d.count < 12 << 20 else { return nil }
        return (h.statusCode, d)
    }

    /// The newest hundred, open and closed: enough to find a new report by its code, and to notice one that sounds the same.
    public func issues() async -> [GitHubIssue]? { await get("?state=all&per_page=100&sort=created").flatMap { GitHubIssue.list($0.1) } }
    public enum One: Sendable { case issue(GitHubIssue), gone, unknown }
    public func issue(_ n: Int) async -> One {
        guard let (code, d) = await fetch(URL(string: "\(Self.api)/\(n)")!) else { return .unknown }
        return code == 404 || code == 410 ? .gone : code == 200 ? GitHubIssue.one(d).map(One.issue) ?? .unknown : .unknown
    }
    public func replies(_ i: GitHubIssue) async -> GitHubReplies? {
        guard i.comments > 0 else { return GitHubReplies() }
        // Oldest first, so the last page has the newest.
        return await get("/\(i.number)/comments?per_page=100&page=\((i.comments - 1) / 100 + 1)").flatMap { GitHubReplies($0.1, author: i.author) }
    }
    private func get(_ s: String) async -> (Int, Data)? { let a = await fetch(URL(string: Self.api + s)!); return a?.0 == 200 ? a : nil }
}
