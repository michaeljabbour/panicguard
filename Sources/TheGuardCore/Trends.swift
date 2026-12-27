import Foundation

/// Something in the record worth a person's attention, in a sentence.
public struct Trend: Identifiable, Equatable, Sendable {
    public enum Kind: Int, Sendable { case crash, memory, growing, heat, cpu, gpu, calm }
    public var id: String { "\(kind)-\(Int(from.timeIntervalSince1970))-\(app ?? "")" }
    public var kind: Kind, title: String, detail: String, from: Date, to: Date, app: String?

    /// The few that matter most, worst first. An ordinary day gets one line saying so.
    public static func find(_ all: [Sample], crashes: [Date] = [], limit: Int = 4) -> [Trend] {
        let v = all.filter { $0.e == nil }; guard let first = v.first, let last = v.last, v.count > 5 else { return [] }
        func clock(_ d: Date) -> String { d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()) }
        func long(_ a: Date, _ b: Date) -> String { Words.span(max(60, Int(b.timeIntervalSince(a)))) }
        var out: [Trend] = []
        for c in crashes where c >= first.date && c <= last.date.addingTimeInterval(60) {
            let b = v.last { $0.date < c && c.timeIntervalSince($0.date) < 300 }
            out.append(Trend(kind: .crash, title: "Your Mac crashed at \(clock(c))", detail: b.map { $0.m >= 90 || $0.p >= 4 ? "Memory was \($0.used())% used just before." : "Memory was only \($0.used())% used, so running out is unlikely to be why." } ?? "Nothing was recorded just before.", from: c.addingTimeInterval(-300), to: c, app: nil))
        }
        // Stretches where something stayed high. Short dips don't end one.
        func stretches(_ hot: (Sample) -> Bool, atLeast: Double) -> [(Date, Date)] {
            var r: [(Date, Date)] = [], a: Date?, b: Date?
            for s in v { if hot(s) { if let x = b, s.date.timeIntervalSince(x) > 120 { if let q = a { r.append((q, x)) }; a = nil }; a = a ?? s.date; b = s.date } }
            if let q = a, let x = b { r.append((q, x)) }; return r.filter { $0.1.timeIntervalSince($0.0) >= atLeast }
        }
        func biggest(_ t: Date) -> String? { v.last { $0.a != nil && $0.date <= t.addingTimeInterval(60) }?.biggest?.name }
        for (a, b) in stretches({ $0.m >= 85 || $0.p >= 2 }, atLeast: 30).suffix(2) { let w = biggest(b); out.append(Trend(kind: .memory, title: "Memory ran low for \(long(a, b))", detail: "From \(clock(a))." + (w.map { " \($0) was using the most." } ?? ""), from: a, to: b, app: w)) }
        for (a, b) in stretches({ $0.h >= 2 }, atLeast: 60).suffix(1) { out.append(Trend(kind: .heat, title: "Your Mac ran hot for \(long(a, b))", detail: "From \(clock(a)).", from: a, to: b, app: nil)) }
        out += growers(v).prefix(2)
        for (k, n, f) in [(Kind.cpu, "The processor", { (s: Sample) in s.c >= 75 }), (.gpu, "Graphics", { (s: Sample) in s.g >= 85 })] {
            if let (a, b) = stretches(f, atLeast: 300).max(by: { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }) { out.append(Trend(kind: k, title: "\(n) worked hard for \(long(a, b))", detail: "From \(clock(a)). Slow, but not dangerous.", from: a, to: b, app: nil)) }
        }
        if out.isEmpty { let m = v.map { $0.used() }.max()!; out = [Trend(kind: .calm, title: "Nothing unusual", detail: "Memory peaked at \(m)%, and nothing stayed busy for long.", from: first.date, to: last.date, app: nil)] }
        return Array(out.sorted { ($0.kind.rawValue, $1.to) < ($1.kind.rawValue, $0.to) }.prefix(limit))
    }

    /// Apps that keep taking more and don't give it back. A spike isn't growth, so it compares the middle of the start with the middle of the end,
    /// and looks for a steady climb between them. A restart starts the count again.
    static func growers(_ v: [Sample]) -> [Trend] {
        var runs: [[Sample]] = [[]]; for s in v where s.a != nil { if let l = runs.last?.last, s.date.timeIntervalSince(l.date) > 600 { runs.append([]) }; runs[runs.count - 1].append(s) }
        guard let r = runs.last, r.count >= 20, let a = r.first?.date, let b = r.last?.date, b.timeIntervalSince(a) >= 1800 else { return [] }
        func middle(_ x: [Int]) -> Int { x.sorted()[x.count / 2] }
        return Set(r.flatMap { $0.a!.keys }).compactMap { n -> (Trend, Int)? in
            let x = r.compactMap { $0.a![n] }; guard x.count >= r.count * 3 / 4, x.count >= 20 else { return nil }
            let q = x.count / 5, parts = (0..<5).map { middle(Array(x[($0 * q)..<(($0 + 1) * q)])) }, up = zip(parts, parts.dropFirst()).filter { $1 > $0 }.count, gain = parts[4] - parts[0]
            guard up >= 3, parts[4] == parts.max(), gain >= 1024, parts[4] * 10 >= parts[0] * 14 else { return nil }
            let f = { (m: Int) in Words.size(UInt64(m) << 20) }
            return (Trend(kind: .growing, title: "\(n) keeps growing", detail: "From \(f(parts[0])) to \(f(parts[4])) in \(Words.span(Int(b.timeIntervalSince(a)))). Reopening it usually gives the memory back.", from: a, to: b, app: n), gain)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

public extension PanicReport {
    /// The path the crash took through macOS, with the part that changes at every start taken out. Two crashes with the same one are the same fault.
    static func fingerprint(_ text: String) -> String? {
        let t = text.replacingOccurrences(of: "\\n", with: "\n")
        func hex(_ after: String, in s: Substring) -> UInt64? { s.range(of: after).flatMap { UInt64(s[$0.upperBound...].drop { $0 == " " }.dropFirst(2).prefix { $0.isHexDigit }, radix: 16) } }
        guard let slide = hex("Kernel text exec slide:", in: t[...]), let i = t.range(of: "Panicked thread") else { return nil }
        let p = t[i.lowerBound...].split(separator: "\n").dropFirst().prefix(30).compactMap { hex("lr:", in: $0) }.filter { $0 > 0xffff_0000_0000_0000 }.map { String($0 &- slide, radix: 16) }
        return p.count >= 5 ? p.joined(separator: ",") : nil
    }
    /// What several crashes have in common, if anything can be said.
    static func compare(_ prints: [String?]) -> String? {
        let p = prints.compactMap { $0 }; guard p.count >= 2 else { return nil }
        return Set(p).count == 1 ? (p.count == 2 ? "Both crashes" : "All \(p.count) crashes") + " took exactly the same path through macOS, so it's one problem happening again, not several." : Set(p).count == p.count ? "These crashes took different paths through macOS, so they may be separate problems." : "Some of these crashes took the same path through macOS, so at least one problem is repeating."
    }
}

/// Asks GitHub for the newest version number. It sends nothing about you, and never installs anything.
public enum Updates {
    public static let page = URL(string: "https://github.com/michaeljabbour/theguard/releases/latest")!, home = URL(string: "https://github.com/michaeljabbour/theguard")!
    static let source = URL(string: "https://api.github.com/repos/michaeljabbour/theguard/releases/latest")!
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
        if h.statusCode == 404 { return .current }           // nothing has been released yet
        guard h.statusCode == 200, let v = version(in: d) else { return .unknown }
        return isNewer(v, than: mine) ? .newer(v) : .current
    }
}
