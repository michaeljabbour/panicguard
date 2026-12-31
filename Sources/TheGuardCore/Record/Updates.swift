import Foundation

/// Asks GitHub for the newest version number. It sends nothing about you, and never installs anything.
public enum Updates {
    public static let page = URL(string: "https://github.com/michaeljabbour/theguard/releases/latest")!, home = URL(string: "https://github.com/michaeljabbour/theguard")!
    static let source = URL(string: "https://api.github.com/repos/michaeljabbour/theguard/releases/latest")!
    /// At most once an hour, whatever asks: a start, an opened menu or the timer. The hour is reserved before going online, so failed attempts count.
    public static func due(last: Double, now: Double) -> Bool {
        last <= 0 || last > now || now - last >= 3_600
    }
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func n(_ s: String) -> [Int]? { let p = s.drop { $0 == "v" }.split(separator: ".").map { Int($0) }; return p.isEmpty || p.contains(nil) ? nil : p.map { $0! } }
        guard let x = n(a), let y = n(b) else { return false }
        for i in 0..<max(x.count, y.count) { let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0; if l != r { return l > r } }; return false
    }
    /// The tag, and nothing else. A reply that isn't a plain version number is ignored.
    public static func version(in d: Data) -> String? {
        guard let t = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["tag_name"] as? String, t.count < 20, isNewer(t, than: "0") else { return nil }; return String(t.drop { $0 == "v" })
    }
    public enum Answer: Equatable, Sendable { case newer(String), current, unknown }
    public static func check(_ mine: String) async -> Answer {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.httpAdditionalHeaders = ["User-Agent": "TheGuard", "Accept": "application/vnd.github+json"]; c.httpCookieStorage = nil
        guard let (d, r) = try? await URLSession(configuration: c).data(from: source), let h = r as? HTTPURLResponse else { return .unknown }
        Clock.hear(h.value(forHTTPHeaderField: "Date"))
        if h.statusCode == 404 { return .current }           // nothing has been released yet
        guard h.statusCode == 200, let v = version(in: d) else { return .unknown }
        return isNewer(v, than: mine) ? .newer(v) : .current
    }
}
