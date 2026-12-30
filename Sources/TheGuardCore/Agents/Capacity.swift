import Foundation

/// Different windows in one billing pool overlap. Never sum them or add up sessions.
public struct Allowance: Codable, Identifiable, Equatable, Sendable {
    public static let providers = ["Claude","Codex","Antigravity","Gemini","Copilot"]
    public let provider, slot, bucket: String
    public let seen, minutes: Int
    public let remaining: Double?
    public let reset: Int?
    public let amount, spent: Double?
    public let history: [[Double]]
    public var id: String { "\(provider)/\(slot)/\(bucket)/\(minutes)" }
    public var window: String {
        switch minutes {
        case 300: return "5 hours"
        case 1440: return "Daily"
        case 10080: return "Weekly"
        case 0: return bucket == "credits" ? "Monthly" : "Current"
        default: return "\(minutes) min"
        }
    }

    /// Names the account and the group of models only when they aren't the usual ones.
    public var owner: String {
        ([provider] + (slot == "default" ? [] : [slot]) + (bucket == provider.lowercased() || bucket == "default" ? [] : [bucket.replacingOccurrences(of: "_", with: " ")])).joined(separator: " · ")
    }

    public func current(_ now: Int) -> Bool {
        (now-3600...now+60).contains(seen) && (reset ?? Int.max) > now
    }

    /// Require three monotone observations spanning at least twenty minutes, within one reset.
    public func depletion(_ now: Int) -> Int? {
        guard current(now), let reset, let remaining, remaining > 0, history.count >= 2 else { return nil }
        var last = Double(seen), value = remaining
        for point in history {
            guard point.count == 2, point[0] < last, point[0] >= Double(seen-86400),
                  (value...100).contains(point[1]) else { return nil }
            last = point[0]; value = point[1]
        }
        let duration = Double(seen) - last
        guard value - remaining >= 2, duration >= 1200 else { return nil }
        let projected = seen + Int(remaining * duration / (value - remaining))
        return projected < reset ? projected : nil
    }

    public static func read(_ folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".theguard-health")) -> [Self] {
        let file = folder.appendingPathComponent("budgets.json")
        guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false,
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? .max) <= 262144,
              let data = try? Data(contentsOf: file), let rows = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        var ids = Set<String>()
        return rows.prefix(96).filter { row in
            providers.contains(row.provider) && ["default","personal","work"].contains(row.slot) &&
            row.bucket.range(of: "^[a-z0-9_-]{1,64}$", options: .regularExpression) != nil &&
            (0...525600).contains(row.minutes) && (0...4102444800).contains(row.seen) &&
            (0...4102444800).contains(row.reset ?? 0) && (0...100).contains(row.remaining ?? 0) &&
            (0...1e12).contains(row.amount ?? 0) && (0...1e12).contains(row.spent ?? 0) &&
            row.history.count <= 24 && ids.insert(row.id).inserted
        }.sorted { $0.id < $1.id }
    }
}

extension PlanLimit {
    /// Nil for one that only counts credits, which has no end to measure against.
    public init?(_ a: Allowance) {
        guard let left = a.remaining else { return nil }
        self.init(source: a.owner, minutes: a.minutes, used: 100 - left, resets: a.reset, seen: a.seen, runsOut: a.depletion(a.seen))
    }
}

public struct Capacity: Sendable {
    public var rows: [Allowance]
    public var reserve: Int
    public var alternatives: [String]
    public init(_ rows: [Allowance], reserve: Int = 10, alternatives: [String] = []) {
        self.rows = rows; self.reserve = min(50, max(0, reserve)); self.alternatives = alternatives
    }

    public struct Advice: Codable, Equatable, Sendable {
        public var status: String
        public var suggested_bid: Int
        public var reset: Int?
        public var consider: String?
    }

    public func advice(provider: String, slot: String, bucket: String?, bid: Int, now: Int) -> Advice {
        let bid = min(100, max(0, bid))
        let matches = rows.filter { $0.provider == provider && $0.slot == slot && $0.current(now) &&
            (bucket == nil || $0.bucket == bucket || $0.bucket == "spend") }
        // A provider may meter unrelated model groups. Require a choice when ambiguous.
        if bucket == nil && Set(matches.filter { $0.bucket != "spend" }.map(\.bucket)).count > 1 {
            return Advice(status: "choose_bucket", suggested_bid: bid)
        }
        if let bucket, !matches.contains(where: { $0.bucket == bucket }) {
            return Advice(status: "unknown", suggested_bid: bid)
        }
        let low = matches.filter { $0.remaining != nil }.min { $0.remaining! < $1.remaining! }
        guard let low, let left = low.remaining else { return Advice(status: "unknown", suggested_bid: bid) }
        let risk = matches.contains { $0.depletion(now) != nil }
        let status = left == 0 ? "defer" : left <= Double(reserve) ? "conserve" : risk ? "forecast_risk" : "available"
        var result = Advice(status: status, suggested_bid: left == 0 ? 0 : status == "available" ? bid : bid/2, reset: low.reset)
        if status != "available" {
            result.consider = alternatives.first { name in
                guard name != provider, Allowance.providers.contains(name) else { return false }
                let other = Capacity(rows, reserve: reserve)
                return other.advice(provider: name, slot: slot, bucket: nil, bid: 0, now: now).status == "available"
            }
        }
        return result
    }
}
