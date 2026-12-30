import CoreGraphics
import Foundation

/// One app's use of one thing today.
public struct DayUse: Codable, Equatable, Sendable, Identifiable {
    public var id: String { app + "|" + uses.rawValue }
    public var app: String, uses: Sense, ai: Bool, count: Int, seconds: Int, last: Int
    public init(app: String, uses: Sense, ai: Bool, count: Int, seconds: Int, last: Int) { self.app = app; self.uses = uses; self.ai = ai; self.count = count; self.seconds = seconds; self.last = last }
    public var when: Date { Date(timeIntervalSince1970: Double(last)) }
}

/// One stretch of use, for drawing the day.
public struct Span: Codable, Equatable, Sendable { public var app: String, uses: Sense, from: Int, to: Int }

/// Who used the camera, microphone and screen. The day's list starts afresh at midnight. The stretches stay for a week, as far back as the time record goes.
public struct DayLog: Codable, Equatable, Sendable {
    public private(set) var day = "", items: [DayUse] = [], spans: [Span] = []
    public static let kept = 7 * 86_400, most = 500
    /// Close together counts as one. Each sense has its own limit, so an agent taking screenshots all week can't push out the one time the camera was on.
    private mutating func mark(_ a: Access, _ f: Int, _ t: Int) {
        if let i = spans.lastIndex(where: { $0.app == a.app && $0.uses == a.uses }), f - spans[i].to <= 90 { spans[i].to = max(spans[i].to, t) } else { spans.append(Span(app: a.app, uses: a.uses, from: f, to: t)); if spans.lazy.filter({ $0.uses == a.uses }).count > Self.most, let i = spans.firstIndex(where: { $0.uses == a.uses }) { spans.remove(at: i) } }
    }
    public init() {}
    public static func name(_ d: Date, _ c: Calendar = .current) -> String { let x = c.dateComponents([.year, .month, .day], from: d); return "\(x.year!)-\(x.month!)-\(x.day!)" }
    public mutating func roll(_ now: Date) { let d = Self.name(now); if d != day { day = d; items = []; let old = Int(now.timeIntervalSince1970) - Self.kept; spans.removeAll { $0.to < old } } }
    /// Today as rebuilt from macOS's log. What was kept from the days before stays.
    public mutating func take(_ d: DayLog) { guard items.isEmpty, d.day == day else { return }; items = d.items; spans += d.spans }
    /// When one of them was in use, with what is still going on drawn up to `until`.
    public func stretches(_ s: Sense, now: [Access] = [], until: Date) -> [Span] {
        let end = Int(until.timeIntervalSince1970)
        return spans.filter { $0.uses == s } + now.filter { $0.uses == s }.map { Span(app: $0.app, uses: s, from: $0.since > 0 ? min($0.since, end) : end, to: end) }
    }
    /// Who used it at a moment, give or take a few seconds.
    public func who(_ s: Sense, at t: Date, now: [Access] = [], within: Double = 5, until: Date = Date()) -> [String] {
        let x = t.timeIntervalSince1970; return Array(Set(stretches(s, now: now, until: until).filter { Double($0.from) - within <= x && Double($0.to) + within >= x }.map(\.app))).sorted()
    }
    public mutating func began(_ a: Access, _ now: Date) {
        roll(now); let t = Int(now.timeIntervalSince1970)
        if let i = items.firstIndex(where: { $0.id == a.id }) { items[i].count += 1; items[i].last = t } else { items.append(DayUse(app: a.app, uses: a.uses, ai: a.ai, count: 1, seconds: 0, last: t)) }
        mark(a, t, t)
    }
    public mutating func ended(_ a: Access, _ now: Date) {
        roll(now); let t = Int(now.timeIntervalSince1970)
        if let i = items.firstIndex(where: { $0.id == a.id }) { items[i].seconds += max(0, t - a.since); items[i].last = t }
        else { items.append(DayUse(app: a.app, uses: a.uses, ai: a.ai, count: 1, seconds: max(0, t - a.since), last: t)) }        // it was going at midnight
        mark(a, min(a.since, t), t)
    }
    public func users(_ s: Sense) -> [DayUse] { items.filter { $0.uses == s }.sorted { $0.last > $1.last } }

    /// Rebuilds the day from macOS's own log, for a first start partway through it.
    public static func replay(_ log: String, now: Date = Date(), name: (String) -> String) -> DayLog {
        var d = DayLog(), open: [String: Access] = [:]; let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        d.roll(now)
        for l in log.split(separator: "\n") {
            guard let a = Privacy.parse(String(l)), let t = f.date(from: String(l.prefix(23))), DayLog.name(t) == d.day else { continue }
            var next: [String: Access] = [:]
            for (s, id) in a where s != .location {
                let n = Privacy.isOwnScreenshot(s, id) ? Privacy.ownScreenshot : id == "Unknown" ? "A background program" : name(id)
                let x = open[n + "|" + s.rawValue] ?? Access(app: n, uses: s, ai: Privacy.isAI(n, id), since: Int(t.timeIntervalSince1970)); next[x.id] = x
            }
            for (k, x) in open where next[k] == nil { d.ended(x, t) }; for (k, x) in next where open[k] == nil { d.began(x, t) }
            open = next
        }
        return d
    }
}

/// Programs following the keyboard and mouse in every app. macOS keeps the list and lets anyone read it.
public enum Keyboard {
    public static func followers() -> [Int32] {
        var n: UInt32 = 0; guard CGGetEventTapList(0, nil, &n) == .success, n > 0 else { return [] }
        var t = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n)); guard CGGetEventTapList(n, &t, &n) == .success else { return [] }
        let keys: UInt64 = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
        return Array(Set(t.prefix(Int(n)).filter { $0.enabled && $0.processBeingTapped == 0 && $0.eventsOfInterest & keys != 0 }.map(\.tappingProcess))).sorted()
    }
    /// Named, without parts of macOS or ourselves.
    public static func apps(_ pids: [Int32], path: (Int32) -> String?) -> [Access] {
        var out: [Access] = []
        for p in pids { guard let f = path(p), !Processes.isSystem(f) || f.hasPrefix("/Library/") else { continue }
            let n = Processes.name(f); if n != "TheGuard", !out.contains(where: { $0.app == n }) { out.append(Access(app: n, uses: .keyboard, ai: Privacy.isAI(n), since: 0)) } }
        return out.sorted { $0.app < $1.app }
    }
}
