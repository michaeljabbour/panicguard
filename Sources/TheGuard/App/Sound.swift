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
    private var until = 0.0
    /// Something is being played or said, or is about to be. Touched strings stay quiet until it's over.
    var busy: Bool { ProcessInfo.processInfo.systemUptime < until }
    private func claim(_ seconds: TimeInterval) { until = max(until, ProcessInfo.processInfo.systemUptime + seconds); LineSound.hush() }

    init(voice: String = Prefs.voice) {
        for c in Clip.allCases { clips[c] = Self.load(c.rawValue) }
        use(voice)
    }
    /// The app carries them. A build that was never packed into an app finds them in the repository.
    static func file(_ n: String) -> URL? {
        if let u = Bundle.main.url(forResource: n, withExtension: "m4a", subdirectory: "sounds") { return u }
        #if DEBUG
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../sounds/mac/\(n).m4a").standardized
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
        p.volume = Float(Prefs.volume); p.currentTime = 0; p.play(); until = 0; claim(p.duration)
        if let l { say(l, after: max(0, p.duration - 0.15), force: force) }
    }
    private func say(_ l: Line, after wait: TimeInterval, force: Bool) {
        guard force || Self.speaks(on: Prefs.speak, reader: NSWorkspace.shared.isVoiceOverEnabled, language: Locale.preferredLanguages.first), let p = lines[l] else { return }
        p.volume = Float(Prefs.volume); p.currentTime = 0; p.play(atTime: p.deviceCurrentTime + wait); claim(wait + p.duration)
    }
    /// VoiceOver reads the notice already, and the recordings are in English.
    static func speaks(on: Bool, reader: Bool, language: String?) -> Bool { on && !reader && language?.hasPrefix("en") == true }
}

/// A line can sound when it's touched. Off unless someone turns it on, and nothing is made until then.
@MainActor enum LineSound {
    // All player creation, seeking and scheduling stays off the UI thread.
    private final class Voices: @unchecked Sendable {
        private let lane = DispatchQueue(label: "theguard.strings", qos: .userInitiated)
        /// For each note, each way of pulling it, twice over, so one can ring out while the other starts.
        private var players = [[AVAudioPlayer]]()
        private var turn = Array(repeating: 0, count: PluckedString.notes.count), ringing = [Int: AVAudioPlayer]()
        func prepare(_ kind: PluckedString.Kind) {
            lane.async { [weak self] in
                guard let self else { return }
                for hz in PluckedString.notes {
                    let samples = (0..<PluckedString.pulls).map { PluckedString.wav(PluckedString.samples(hz: hz, pull: $0, kind: kind)) }
                    let voices = (samples + samples).compactMap { try? AVAudioPlayer(data: $0) }
                    voices.first?.prepareToPlay()
                    self.players.append(voices)
                }
                Task { @MainActor [weak self] in
                    if let self, strings === self, on { hello() }
                }
            }
        }
        func sound(_ note: Int, force: Double, volume: Float, pan: Float, at time: Double) {
            lane.async { [weak self] in
                guard let self, self.players.indices.contains(note), self.players[note].count == PluckedString.pulls * 2 else { return }
                let delay = time - ProcessInfo.processInfo.systemUptime
                guard delay > -0.09 else { return }
                self.turn[note] = 1 - self.turn[note]
                let player = self.players[note][PluckedString.pull(force: force) + self.turn[note] * PluckedString.pulls]
                // A string has one voice. Touched again, it stops what it was doing.
                if let was = self.ringing[note], was !== player { was.setVolume(0, fadeDuration: 0.07) }
                self.ringing[note] = player
                if player.isPlaying { player.stop() }
                player.setVolume(volume, fadeDuration: 0)
                player.pan = pan
                if player.currentTime > 0 { player.currentTime = 0 }
                if delay <= 0 { player.play() }
                else { player.play(atTime: player.deviceCurrentTime + delay) }
            }
        }
        func hush() { lane.async { [weak self] in self?.ringing.values.forEach { $0.setVolume(0, fadeDuration: 0.25) }; self?.ringing = [:] } }
    }
    private static var strings: Voices?, sweep = StringSweep()
    static var on: Bool { Prefs.d.bool(forKey: "lineSound") }
    static func prepare() {
        guard on else { rest(); return }
        guard strings == nil else { return }
        strings = Voices()
        strings?.prepare(Prefs.stringSound)
    }
    static func rest() { strings = nil; sweep = StringSweep(); greet = false }
    /// Switched on, it plays a few notes, so it's clear what was switched on.
    static func turn(_ o: Bool) { Prefs.d.set(o, forKey: "lineSound"); if o { greet = true; if strings == nil { prepare() } else { hello() } } else { rest() } }
    private static var greet = false
    private static func hello() { guard greet else { return }; greet = false; strum([10, 7, 5, 3].map { .init(id: "\($0)", at: 0.5, force: 0.7, width: 1) }) { Int($0.id) ?? 5 } }
    /// Another kind of string was chosen in Settings, so they hear it.
    static func choose() { rest(); guard on else { return }; greet = true; prepare() }
    /// An alert or a voice is starting, so whatever still rings fades out under it.
    static func hush() { strings?.hush() }
    /// A quick sweep is a strum: one string after another, the way a hand crosses them. The harder the pull, the louder.
    /// `note` says which of `PluckedString.notes` a line plays. Strings never sound over an alert or a voice. They still move.
    static func strum(_ slips: [LineModel.Slip], note: (LineModel.Slip) -> Int) {
        guard !slips.isEmpty, on, !Sound.shared.busy else { return }; guard let strings else { return prepare() }
        let now = ProcessInfo.processInfo.systemUptime
        for s in slips {
            let n = note(s)
            guard let strike = sweep.strike(note: n, force: s.force, now: now) else { continue }
            strings.sound(n, force: s.force, volume: Float(Prefs.volume * strike.gain), pan: Float((s.at - 0.5) * 0.32), at: now + strike.delay)
        }
    }
}
