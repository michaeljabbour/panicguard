import Foundation

/// Something that can watch or listen.
public enum Sense: String, Codable, Sendable, CaseIterable {
    case camera, microphone, screen, location, keyboard
    init?(tag: Substring) {
        switch tag { case "cam": self = .camera; case "mic": self = .microphone; case "scr": self = .screen; case "loc": self = .location; default: return nil }
    }
}

/// An app using one of them right now.
public struct Access: Codable, Equatable, Sendable, Identifiable {
    public var id: String { app + "|" + uses.rawValue }
    public var app: String, uses: Sense, ai: Bool, since: Int
    public init(app: String, uses: Sense, ai: Bool, since: Int) { self.app = app; self.uses = uses; self.ai = ai; self.since = since }
}

/// Uses close together, told as one. An agent can take hundreds of screenshots in a few minutes.
public struct Visit: Equatable, Sendable {
    public var access: Access, count = 1, seconds = 0, last: Date
    public init(_ a: Access, at: Date) { access = a; last = at }
}

public struct Visits: Sendable {
    public private(set) var open: [String: Visit] = [:]
    public init() {}
    public mutating func began(_ a: Access, _ now: Date) { if open[a.id] == nil { open[a.id] = Visit(a, at: now) } else { open[a.id]!.count += 1; open[a.id]!.last = now } }
    public mutating func ended(_ a: Access, _ now: Date) { open[a.id]?.seconds += max(0, Int(now.timeIntervalSince1970) - a.since); open[a.id]?.last = now }
    /// Visits that have been over for a minute and are ready to be written down.
    public mutating func finished(_ now: Date, active: Set<String>) -> [Visit] {
        let d = open.filter { !active.contains($0.key) && now.timeIntervalSince($0.value.last) > 60 }; for k in d.keys { open[k] = nil }
        return d.values.sorted { $0.last < $1.last }
    }
}

public extension Privacy {
    /// Names for what macOS reported. For the screen it sometimes says only "Unknown", and the capture service tells us separately who connected.
    /// Those names are kept in order while the same number are watching. If one of several leaves, there's no telling which, so none is named.
    static func resolve(_ a: [(Sense, String)], capturer: String?, learned: inout [String], name: (String) -> String) -> [(Sense, String, String)] {
        let n = a.filter { $0.0 == .screen && $0.1 == "Unknown" }.count
        if let capturer, n > 0, learned.last != capturer { learned = Array((learned + [capturer]).suffix(n)) } else if n < learned.count { learned = [] }
        var names = learned[...]
        return a.map { s, id in
            if isOwnScreenshot(s, id) { return (s, ownScreenshot, id) }
            guard id == "Unknown" else { return (s, name(id), id) }
            return (s, s == .screen ? names.popFirst() ?? "A background program" : "A background program", id)
        }
    }
}

public enum Privacy {
    /// macOS decides which app is responsible and says so in its log. We only read what it says, so there's no permission to grant
    /// and no guessing. Example: Active activity attributions changed to ["mic:com.example.app", "loc:System Services"]
    public static func parse(_ line: String) -> [(sense: Sense, id: String)]? {
        guard let r = line.range(of: "Active activity attributions changed to [") else { return nil }
        guard let end = line[r.upperBound...].lastIndex(of: "]") else { return nil }
        return line[r.upperBound..<end].components(separatedBy: "\", \"").compactMap { raw in
            let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"\\ ")), p = s.split(separator: ":", maxSplits: 1)
            guard p.count == 2, let k = Sense(tag: p[0]) else { return nil }
            return k == .location && p[1] == "System Services" ? nil : (k, String(p[1]))      // macOS checks its own location all day
        }
    }
    /// The Mac's own screenshot keys and toolbar. Expected, so never an alert, but still written down: something else could press the keys.
    public static func isOwnScreenshot(_ s: Sense, _ id: String) -> Bool { s == .screen && ["com.apple.systemuiserver", "com.apple.screencaptureui"].contains(id) }
    public static let ownScreenshot = "Mac screenshot"

    /// Only the real system programs count. Any program can write to the log under any label, but it can't change where it runs from.
    public static let filter = "(processImagePath == \"/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter\" AND subsystem == \"com.apple.controlcenter\" AND category == \"sensor-indicators\" AND eventMessage BEGINSWITH \"Active activity\") OR (processImagePath == \"/usr/libexec/replayd\" AND (eventMessage CONTAINS \"accepted client connection\" OR eventMessage ENDSWITH \"\(stuck)\"))"
    /// Only the announcements, for reading back over the day.
    public static let activity = "processImagePath == \"/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter\" AND category == \"sensor-indicators\" AND eventMessage BEGINSWITH \"Active activity\""
    /// What the capture service says, a hundred times a second, when it's sending frames to an app that has gone.
    public static let stuck = "Client terminated the queue"
    /// The same, once that's been reported, so the flood isn't delivered to us as well.
    public static let filterWithoutStuck = filter.replacingOccurrences(of: " OR eventMessage ENDSWITH \"\(stuck)\"", with: "")

    /// The program that just connected to the screen capture service, for when macOS doesn't name one.
    public static func capturePid(_ line: String) -> Int32? {
        guard let r = line.range(of: "accepted client connection PID: ") else { return nil }
        return Int32(line[r.upperBound...].prefix { $0.isNumber })
    }

    /// Apps built around an AI model. A best effort: additions are welcome, and an app missing here is still shown, just without the label.
    static let models = ["claude", "anthropic", "chatgpt", "openai", "codex", "skydive", "gemini", "antigravity", "copilot", "cursor", "windsurf", "perplexity", "comet", "grok",
                         "wispr", "superwhisper", "macwhisper", "enconvo", "raycast", "ollama", "lm studio", "lmstudio", "granola", "otter", "fireflies", "tandemclick", "shadowcursor",
                         "meta.endo", "muse", "amplifier", "poke", "limitless", "rewind", "screenpipe", "opencode", "qwen", "goose", "aider", "deepseek", "mistral", "manus", "highlight"]
    public static func isAI(_ name: String, _ id: String = "") -> Bool {
        let words = Set((name + " " + id).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)), all = (name + " " + id).lowercased()
        return models.contains { m in
            if m.contains(" ") || m.contains(".") { return all.contains(m) }
            return words.contains(m) || (m.count > 5 && words.contains { $0.hasPrefix(m) })      // whole words, so "Museum" isn't Muse
        }
    }
}

public extension Words {
    static func doing(_ s: Sense) -> String { switch s { case .camera: return "using your camera"; case .microphone: return "listening to your microphone"; case .screen: return "looking at your screen"; case .location: return "using your location"; case .keyboard: return "following your keyboard and mouse" } }
    static func access(_ a: Access, first: Bool) -> Message {
        Message("\(a.app) is \(doing(a.uses))", (a.ai ? "It's an AI app. " : "") + (first ? "This is the first time TheGuard has seen it do this. " : "") + "If you didn't expect it, check its access in System Settings.")
    }
    static func used(_ v: Visit) -> String {
        let a = v.access, seconds = v.seconds
        if a.app == Privacy.ownScreenshot { return v.count == 1 ? "A Mac screenshot was taken" : "\(v.count) Mac screenshots were taken" }
        if v.count > 1, a.uses != .microphone { return "\(a.app) \(a.uses == .screen ? "looked at your screen" : "used your \(a.uses.rawValue)") \(times(v.count))" }
        let what = ["camera": "used your camera", "microphone": "listened", "screen": "looked at your screen", "location": "used your location", "keyboard": "followed your keyboard"][a.uses.rawValue]!
        return "\(a.app) \(what) for \(seconds < 2 ? "a moment" : span(seconds))"
    }
}
