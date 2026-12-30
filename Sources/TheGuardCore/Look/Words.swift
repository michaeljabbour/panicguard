import Foundation

public struct Message: Equatable, Sendable {
    public var title: String
    public var body: String
    public init(_ title: String, _ body: String) {
        self.title = title; self.body = body
    }
}

/// Everything TheGuard says. One place, so the voice stays the same:
/// name the app first, say what happened, say what was done, say what to do. No jargon, no blame, no alarm.
public enum Words {
    public static func size(_ b: UInt64) -> String {
        let g = Double(b) / 1_073_741_824
        return g >= 9.95 ? "\(Int(g.rounded())) GB" : g >= 0.95 ? String(format: "%.1f GB", g) : "\(max(1, Int(g * 1024))) MB"
    }
    public static func cores(_ cpu: Double) -> String {
        let c = cpu / 100
        return c >= 1.5 ? "\(Int(c.rounded())) processor cores" : c >= 0.95 ? "1 processor core" : "part of a processor core"
    }
    public static func duration(_ s: Int) -> String {
        s < 20 ? "a few seconds" : s < 50 ? "about \(Int((Double(s) / 10).rounded()) * 10) seconds" : s < 90 ? "about a minute" : "about \(Int((Double(s) / 60).rounded())) minutes"
    }

    public static func headline(_ level: Level, paused: Int, busy: Bool = false, needs: Int = 0) -> Message {
        if level == .critical { return Message("Your Mac needs help now", paused > 0 ? "Pausing wasn't enough. Save your work and quit something." : "Save your work and quit the app at the top of the list.") }
        if paused > 0 { return Message(paused == 1 ? "One app is paused" : "\(paused) apps are paused", "Resume or quit below when you're ready.") }
        switch level {
        // Nothing is wrong with the computer, but someone is still waiting. "Fine" on its own would hide that.
        case .calm where needs > 0: return Message(AgentNeed.title(needs), "Your Mac is \(busy ? "busy" : "fine"), but work is waiting for you.")
        case .calm where busy: return Message("Your Mac is busy", "It may feel slow, but it isn't in danger.")
        case .calm: return Message("Your Mac is fine", "Nothing needs your attention.")
        case .warning: return Message("Your Mac is under strain", "It should keep working. See what's using it below.")
        case .critical: return Message("Your Mac needs help now", "Save your work and quit the app at the top of the list.")
        }
    }

    public static func paused(_ a: PausedApp) -> Message {
        let by = a.startedBy.map { ", started by \($0)," } ?? ""
        return Message("\(a.name) is paused",
            "Your Mac was almost out of memory, and \(a.name)\(by) was using \(size(a.memory)). Pausing stops it taking more. Its windows stay as they were, but calls and downloads may drop.")
    }
    public static func asks(_ who: String, _ verb: String, _ app: String, reason: String) -> Message {
        let why = reason.isEmpty ? "It didn't say why." : "It says: \u{201C}\(reason)\u{201D}"
        return Message("\(who) wants to \(verb) \(app)", why + (verb == "pause" ? " Its calls and downloads may drop while it's paused." : ""))
    }
    public static func criticalNotPaused(_ top: Usage?, automatic: Bool) -> Message {
        let who = top.map { "\($0.name) is using the most, \(size($0.memory)). " } ?? ""
        return Message("Your Mac is almost out of memory",
            who + (automatic ? "I couldn't safely pause anything, so save your work and quit something now." : "Save your work and quit something now."))
    }
    public static func blame(_ n: String, inside: String? = nil) -> Message { Message("Your Mac is almost out of memory", "\(n) is the cause, and pausing it isn't safe. \(inside.map { $0 + " " } ?? "")Save your work, then quit it or what it's running.") }
    public static let recordLost = Message("Something may still be paused", "TheGuard's record of paused apps was damaged. If an app isn't responding, force quit it and open it again.")
    public static func low(_ top: Usage?, inside: String? = nil) -> Message {
        guard let t = top else { return Message("Memory is getting low", "Quit an app you aren't using.") }
        return Message("\(t.name) is using a lot of memory", "It has \(size(t.memory)), and your Mac is running low. \(inside.map { $0 + " " } ?? "")Quit it if you don't need it.")
    }
    public static func runningOut(_ grower: Usage?, seconds: Int, inside: String? = nil) -> Message {
        guard let g = grower else { return Message("Memory is filling up fast", "At this rate it runs out in \(duration(seconds)). Save your work.") }
        return Message("\(g.name) is filling up memory fast", "At this rate it runs out in \(duration(seconds)). \(inside.map { $0 + " " } ?? "")Save your work, then stop what \(g.name) is doing.")
    }
    /// Text from another program, made safe to show: one line, short, and unable to close its own quotation marks or reverse the text around it.
    public static func clean(_ s: String, _ limit: Int = 140) -> String {
        let bad = Set("\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}".unicodeScalars)
        let u = s.unicodeScalars.filter { !bad.contains($0) }.map { x -> Character in "\u{201C}\u{201D}\"".unicodeScalars.contains(x) ? "'" : CharacterSet.controlCharacters.contains(x) || CharacterSet.newlines.contains(x) ? " " : Character(x) }
        return String(u.prefix(limit)).trimmingCharacters(in: .whitespaces)
    }
    public static let recovered = Message("Memory is back to normal", "You can carry on.")
    public static func recovered(_ a: [PausedApp]) -> Message {
        a.isEmpty ? recovered : Message("It's safe to resume \(list(a.map(\.name)))", "Your Mac has enough memory again.")
    }
    public static func cpu(_ top: Usage?) -> Message {
        guard let t = top else { return Message("Your Mac has been working flat out", "Things may feel slow for a while.") }
        return Message("\(t.name) is keeping your Mac busy", "It's using \(cores(t.cpu)), so things may feel slow. This isn't dangerous.")
    }
    public static func gpu(_ name: String?) -> Message {
        Message("\(name ?? "Something") is using all of your graphics power", "Animations may stutter. This isn't dangerous.")
    }
    public static func hot(critical: Bool, _ top: Usage?) -> Message {
        let who = top.map { " \($0.name) is working it hardest." } ?? ""
        return critical ? Message("Your Mac is too hot", "It may shut itself down to cool off. Save your work and give it some air.\(who)")
                        : Message("Your Mac is running hot", "It has slowed itself down to cool off.\(who)")
    }
    public static func crashed(_ r: PanicReport, before: Sample? = nil) -> Message {
        let t = r.date.formatted(date: Calendar.current.isDateInToday(r.date) ? .omitted : .abbreviated, time: .shortened)
        let who = r.process.map { " It happened while \($0) was running, which doesn't mean \($0) is at fault." } ?? ""
        let lead = before.map { s -> String in
            guard s.p >= 4 || s.m >= 90 else { return r.date.timeIntervalSince(s.date) < 180 ? " Memory was fine just before, so running out is unlikely to be the cause." : "" }
            return " Memory was " + (s.m >= 94 || s.p >= 4 ? "almost gone" : "low") + " just before" + (s.biggest.map { ", and \($0.name) was using the most." } ?? ".")
        } ?? ""
        return Message("Your Mac crashed and restarted", "macOS itself failed at \(t).\(lead)\(who)")
    }
    public static let captureStuck = Message("Screen recording is stuck",
        "macOS is still recording the screen for an app that has quit. Resetting fixes it, but stops any recording or screen share in progress.")

    public static func list(_ n: [String]) -> String {
        n.count < 2 ? n.first ?? "" : n.dropLast().joined(separator: ", ") + " and " + n.last!
    }
}
