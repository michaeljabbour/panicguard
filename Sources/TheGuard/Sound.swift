import AppKit
import AVFoundation
import TheGuardCore

/// Everything TheGuard says or plays is a recording, read into memory at launch, so nothing has to be loaded when the Mac is struggling.
/// The system's speech engine is never used: without a voice someone downloaded by hand, it sounds like a robot.
@MainActor final class Sound {
    enum Clip: String, CaseIterable { case news, question, held, released, emergency, allClear = "all-clear" }
    enum Line: String, CaseIterable { case paused, critical, clear }
    /// In the order Settings shows them. The first is used until someone chooses.
    static let voices = ["marshall", "kimberly", "chris"]
    static let shared = Sound()
    private(set) var clips: [Clip: AVAudioPlayer] = [:], lines: [Line: AVAudioPlayer] = [:]

    init(voice: String = Prefs.voice) {
        for c in Clip.allCases { clips[c] = Self.load(c.rawValue) }
        use(voice)
    }
    /// The app carries them. A build that was never packed into an app finds them in the repository.
    static func file(_ n: String) -> URL? {
        if let u = Bundle.main.url(forResource: n, withExtension: "m4a", subdirectory: "sounds") { return u }
        #if DEBUG
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../sounds/mac/\(n).m4a").standardized
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
        #else
        return nil
        #endif
    }
    private static func load(_ n: String) -> AVAudioPlayer? {
        guard let u = file(n), let d = try? Data(contentsOf: u), let p = try? AVAudioPlayer(data: d) else { return nil }
        p.prepareToPlay(); return p
    }
    /// Only the chosen voice is kept in memory.
    func use(_ voice: String) {
        lines.values.forEach { $0.stop() }; lines = [:]
        let v = Self.voices.contains(voice) ? voice : Self.voices[0]
        for l in Line.allCases { lines[l] = Self.load(v + "-" + l.rawValue) }
    }
    /// Someone chose a voice in Settings, so they hear it, whatever the switches say.
    func hear(_ voice: String) { use(voice); say(.paused, after: 0, force: true) }
    /// The words follow the sound, never over it. A missing recording is silence, not a robot.
    func play(_ c: Clip, saying l: Line? = nil, force: Bool = false) {
        guard force || Prefs.sounds, let p = clips[c] else { if let l { say(l, after: 0, force: force) }; return }
        clips.values.forEach { if $0 !== p { $0.stop() } }; lines.values.forEach { $0.stop() }
        p.volume = Float(Prefs.volume); p.currentTime = 0; p.play()
        if let l { say(l, after: max(0, p.duration - 0.15), force: force) }
    }
    private func say(_ l: Line, after wait: TimeInterval, force: Bool) {
        guard force || Self.speaks(on: Prefs.speak, reader: NSWorkspace.shared.isVoiceOverEnabled, language: Locale.preferredLanguages.first), let p = lines[l] else { return }
        p.volume = Float(Prefs.volume); p.currentTime = 0; p.play(atTime: p.deviceCurrentTime + wait)
    }
    /// VoiceOver reads the notice already, and the recordings are in English.
    static func speaks(on: Bool, reader: Bool, language: String?) -> Bool { on && !reader && language?.hasPrefix("en") == true }
}

/// A line can sound when it's touched. Off unless someone turns it on, and nothing is made until then.
@MainActor enum LineSound {
    private struct Voice { let player: AVAudioPlayer; var since = Date.distantPast }
    private static var strings: [Int: [Voice]] = [:], making = false, played: [Int: Date] = [:]
    static var on: Bool { Prefs.d.bool(forKey: "lineSound") }
    /// Three takes of each note, made away from the main thread. With three, a note can ring on while it's played again.
    static func prepare() {
        guard on, strings.isEmpty, !making else { return }; making = true
        Task.detached(priority: .userInitiated) {
            let made = PluckedString.notes.map { hz in (0..<3).map { PluckedString.wav(PluckedString.samples(hz: hz, take: $0)) } }
            await MainActor.run {
                for (i, takes) in made.enumerated() { strings[i] = takes.compactMap { d in (try? AVAudioPlayer(data: d)).map { $0.prepareToPlay(); return Voice(player: $0) } } }
                making = false
            }
        }
    }
    /// A quick sweep is a strum: one string after another, the way a hand crosses them. The harder the pull, the louder.
    static func strum(_ slips: [LineModel.Slip]) {
        guard on, !slips.isEmpty else { return }; guard !strings.isEmpty else { return prepare() }
        let now = Date()
        for (k, s) in slips.prefix(6).enumerated() {
            let n = PluckedString.note(width: s.width); guard now.timeIntervalSince(played[n] ?? .distantPast) > 0.07, var v = strings[n], let i = v.indices.min(by: { v[$0].since < v[$1].since }) else { continue }
            played[n] = now; v[i].since = now; strings[n] = v; let p = v[i].player
            p.volume = Float(Prefs.volume * 0.5 * s.force); p.pan = Float((s.at - 0.5) * 0.6); p.currentTime = 0
            if k == 0 { p.play() } else { p.play(atTime: p.deviceCurrentTime + Double(k) * 0.022) }
        }
    }
}

enum Prefs {
    static let d = UserDefaults.standard
    static func register() {
        d.register(defaults: ["sounds": true, "volume": 0.7, "speak": false, "autoPause": true, "captureCheck": true, "updates": true, "privacy": "first", "protected": [String](),
                             "finish": "system", "movement": true, "lineSound": false, "voice": "marshall", "grouped": true, "agentsShare": true, "keepFree": 0, "turnOrder": "bid", "neverBid": [String]()])
    }
    static var sounds: Bool { d.bool(forKey: "sounds") }
    static var volume: Double { d.double(forKey: "volume") }
    static var voice: String { d.string(forKey: "voice") ?? "" }
    static var speak: Bool { d.bool(forKey: "speak") }
    static var autoPause: Bool { d.bool(forKey: "autoPause") }
    static var privacy: String { d.string(forKey: "privacy") ?? "first" }
    static var updates: Bool { d.bool(forKey: "updates") }
    static var agentsAct: Bool { agentsPause == "tell" }
    /// "never", "ask" or "tell". Someone who chose before keeps their choice. Everyone else is asked first until they have seen the first-run page, which says what agents may do.
    static var agentsPause: String {
        get { d.string(forKey: "agentsPause") ?? ((d.object(forKey: "agentsAct") as? Bool).map { $0 ? "tell" : "ask" } ?? (welcomed ? "tell" : "ask")) }
        set { d.set(newValue, forKey: "agentsPause") }
    }
    static var welcomed: Bool { get { d.bool(forKey: "welcomed") } set { d.set(newValue, forKey: "welcomed") } }
    static var agentsShare: Bool { d.bool(forKey: "agentsShare") }
    static var keepFree: Int { d.integer(forKey: "keepFree") }           // percent; 0 is automatic
    static var turnOrder: String { d.string(forKey: "turnOrder") ?? "bid" }
    static var neverBid: [String] { get { d.stringArray(forKey: "neverBid") ?? [] } set { d.set(newValue, forKey: "neverBid") } }
    static var captureCheck: Bool { d.bool(forKey: "captureCheck") }
    static var protected: [String] {
        get { d.stringArray(forKey: "protected") ?? [] }
        set { d.set(newValue, forKey: "protected") }
    }
}
