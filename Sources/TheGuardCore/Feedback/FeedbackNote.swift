import Foundation

// Feedback without an account, a server or a password. The page people send from is GitHub's own. This fills it in,
// finds it again by a short code in the text, and turns GitHub's answer into words. It sends nothing by itself.
// The same rules are in portable/src/feedback.rs.

public enum FeedbackKind: String, Codable, CaseIterable, Sendable {
    case problem, idea, question
    public var title: String { switch self { case .problem: return "Problem"; case .idea: return "Idea"; case .question: return "Question" } }
    public var asks: String { switch self { case .problem: return "What happened?"; case .idea: return "What would help?"; case .question: return "What would you like to know?" } }
    /// As in "Claude wants to report a problem".
    public var wants: String { switch self { case .problem: return "report a problem"; case .idea: return "suggest an idea"; case .question: return "ask a question" } }
}

/// What someone wrote, and what they chose to add to it.
public struct FeedbackNote: Codable, Equatable, Sendable {
    public var kind: FeedbackKind, text: String, system, hour, agent: String?, code: String
    public init(kind: FeedbackKind, text: String, system: String? = nil, hour: String? = nil, agent: String? = nil, code: String) {
        self.kind = kind; self.text = text; self.system = system; self.hour = hour; self.agent = agent; self.code = code
    }

    /// The three boxes on GitHub's form, word for word. The panel shows these, and nothing else is added later.
    public struct Boxes: Equatable, Sendable { public let what, details, code: String }
    public var boxes: Boxes {
        var d: [String] = []
        if let agent { d.append("Written by \(agent) and approved by a person.") }
        if let system { d.append(system) }
        if let hour { d.append("The last hour, without app names:\n\n```\n\(hour.replacingOccurrences(of: "```", with: "'''"))\n```") }
        return Boxes(what: text.trimmingCharacters(in: .whitespacesAndNewlines), details: d.joined(separator: "\n\n"), code: code)
    }

    public var title: String { Self.title(text) }
    /// The first sentence, or as much of it as fits. A full stop inside a number doesn't end a sentence.
    static func title(_ text: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var end = line.endIndex, i = line.startIndex
        while i < line.endIndex {
            let next = line.index(after: i)
            if ".?!".contains(line[i]), next == line.endIndex || line[next].isWhitespace { end = i; break }
            i = next
        }
        let first = line[..<end].trimmingCharacters(in: .whitespaces)
        guard first.count > 70 else { return first }
        let cut = first.prefix(70)
        return (cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut) + "…"
    }

    // MARK: GitHub's page, filled in

    static let page = "https://github.com/michaeljabbour/theguard/issues/new"
    /// GitHub refuses very long addresses.
    static let longest = 6_000

    /// The form sets the label. Asking for one in the address gives anyone outside the project a "not found" page.
    private var raw: String {
        let b = boxes
        return "\(Self.page)?template=\(kind.rawValue).yml&title=\(Self.escape(title))&what=\(Self.escape(b.what))&details=\(Self.escape(b.details))&code=\(b.code)"
    }
    /// What fits. If it's too long, the last hour goes first, then the end of the text, and never the code.
    public var fitted: FeedbackNote {
        var n = self
        if n.raw.utf8.count > Self.longest { n.hour = nil }
        while n.raw.utf8.count > Self.longest {
            let count = n.text.unicodeScalars.count
            guard count > 1 else { break }
            n.text = String(n.text.unicodeScalars.prefix(min(count - 2, count * 9 / 10))) + "…"
        }
        return n
    }
    public var address: URL { URL(string: fitted.raw)! }

    static func escape(_ s: String) -> String {
        var o = ""
        for b in s.utf8 {
            switch b {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x2E, 0x5F, 0x7E: o.unicodeScalars.append(Unicode.Scalar(b))
            default: o += "%" + (b < 16 ? "0" : "") + String(b, radix: 16, uppercase: true)
            }
        }
        return o
    }
}

public enum Feedback {
    /// Eight letters and numbers nobody can mix up when reading them out.
    public static func code(_ seed: UInt64 = .random(in: 0 ... .max)) -> String {
        let a = Array("23456789abcdefghjkmnpqrstuvwxyz"); var s = "tg-", n = seed
        for _ in 0..<8 { s.append(a[Int(n % UInt64(a.count))]); n /= UInt64(a.count) }
        return s
    }

    /// The most an agent may write.
    public static let mostBytes = 4_000
    /// Text from another program, made safe to show: no hidden characters, and never too long. Lines stay lines.
    public static func tidy(_ s: String) -> String {
        let hidden = Set("\u{200B}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}".unicodeScalars)
        var o = "", n = 0
        for c in s.replacingOccurrences(of: "\r\n", with: "\n") {
            let u = c.unicodeScalars; if u.allSatisfy({ hidden.contains($0) || CharacterSet.controlCharacters.contains($0) }) && c != "\n" { if c == "\t" { o += " "; n += 1 }; continue }
            let kept = Character(String(String.UnicodeScalarView(u.filter { !hidden.contains($0) })))
            n += String(kept).utf8.count; if n > mostBytes { break }; o.append(kept)
        }
        return o.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func system(version: String, os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
        "TheGuard \(version), macOS \(os.majorVersion).\(os.minorVersion)\(os.patchVersion > 0 ? ".\(os.patchVersion)" : ""), \(memory >> 30) GB"
    }
    /// The last hour in twelve lines, for every five minutes. Never an app's name, because none is ever read here.
    public static func hour(_ all: [Sample], now: Date = Date()) -> String? {
        let end = Int(now.timeIntervalSince1970), lines = stride(from: 55, through: 0, by: -5).compactMap { m -> String? in
            let from = end - (m + 5) * 60, s = all.filter { $0.e == nil && $0.t > from && $0.t <= from + 300 }; guard !s.isEmpty else { return nil }
            func most(_ v: (Sample) -> Int) -> Int { s.map(v).max()! }
            return "\(m == 0 ? "now" : "\(m) minutes ago"): memory \(most(\.m))%, processor \(most(\.c))%, graphics \(most(\.g))%"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Issues that sound the same. Compared here, on titles already fetched, so nothing typed leaves the computer before it's sent.
    public static func alike(_ text: String, _ all: [GitHubIssue], most: Int = 1) -> [GitHubIssue] {
        let mine = bag(text); guard mine.count >= 2 else { return [] }
        return all.filter(\.open).compactMap { i -> (Int, GitHubIssue)? in
            let t = bag(i.title), n = mine.intersection(t).count
            return n >= 2 && n * 2 >= min(t.count, mine.count) ? (n, i) : nil
        }.sorted { ($1.0, $0.1.number) < ($0.0, $1.1.number) }.prefix(most).map(\.1)
    }
    private static let dull: Set<String> = ["the", "and", "for", "with", "that", "this", "when", "theguard", "app", "doesn", "don", "not", "but", "was", "has", "have", "its", "are", "can", "too", "very"]
    /// The words that carry the meaning, without the endings that hide a match.
    private static func bag(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.utf8.count > 2 && !dull.contains($0) }.map { w in
            guard w.utf8.count > 4 else { return w }; var w = w
            for end in ["s", "ing", "ed"] { while w.hasSuffix(end) { w.removeLast(end.count) } }
            return w
        })
    }
}
