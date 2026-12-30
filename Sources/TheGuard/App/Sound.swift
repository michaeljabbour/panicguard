import AppKit
import AVFoundation
import TheGuardCore

/// Everything TheGuard says or plays is a recording, read into memory at launch, so nothing has to be loaded when the Mac is struggling.
/// The system's speech engine is never used: without a voice someone downloaded by hand, it sounds like a robot.
///
/// This is the one place anything is heard from. First the sound, then the words, one sentence at a time. While it speaks, what else happens waits, or is let go. `Speaker` decides what is said.
@MainActor final class Sound {
    enum Clip: String, CaseIterable { case news, question, held, released, emergency, allClear = "all-clear" }
    /// In the order Settings shows them. The first is used until someone chooses.
    static let voices = ["marshall", "kimberly", "chris"]
    /// The one voice that has whole lines instead of parts.
    static let whole = ["chris": ["paused", "critical", "clear"]]
    static func names(_ voice: String) -> [String] { whole[voice] ?? Speaker.Part.allCases.flatMap { p in (1...Speaker.phrasings).map { "\(p.rawValue)-\($0)" } } }
    /// What someone hears when they choose a voice.
    static func sample(_ voice: String) -> [String] { whole[voice] != nil ? ["paused"] : ["memory-ran-low-1", "app-paused-1", "check-screen-1"] }
    static let shared = Sound()
    /// A breath between two sentences.
    static let breath = 0.22
    /// Trouble often comes in twos. Without a sound to wait for, this long passes before the first word.
    static let gather = 0.8
    private(set) var clips: [Clip: AVAudioPlayer] = [:], lines: [String: Data] = [:], voice = ""
    /// Someone is using the camera or microphone, so they may be talking to other people. Or the screen is off, and nobody is there.
    var hushed: () -> Bool = { false }

    private enum Doing { case nothing, gathering, sound(Clip), saying(Speaker.Cause), sample }
    private var doing = Doing.nothing, words: [AVAudioPlayer] = [], said: AVAudioPlayer?, after: Clip?, next: DispatchWorkItem?, speaker = Speaker()
    /// True from the first sound to the last word, and in the breaths between.
    var busy: Bool { if case .nothing = doing { return false }; return true }

    init(voice: String = Prefs.voice) {
        for c in Clip.allCases { clips[c] = Self.file(c.rawValue).flatMap { try? Data(contentsOf: $0) }.flatMap(Self.player) }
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
    private static func player(_ d: Data) -> AVAudioPlayer? { guard let p = try? AVAudioPlayer(data: d) else { return nil }; p.prepareToPlay(); return p }
    /// Only the chosen voice is kept in memory.
    func use(_ v: String) {
        voice = Self.voices.contains(v) ? v : Self.voices[0]; lines = [:]
        for n in Self.names(voice) { lines[n] = Self.file(voice + "-" + n).flatMap { try? Data(contentsOf: $0) } }
    }
    /// Someone chose a voice in Settings, so they hear it, whatever the switches say.
    func hear(_ v: String) { quiet(); use(v); words = players(Self.sample(voice)); doing = .sample; word() }
    /// Stops at once: the person turned the voice off or chose another.
    func quiet() { next?.cancel(); next = nil; said?.stop(); said = nil; clips.values.forEach { $0.stop() }; words = []; after = nil; speaker.hush(); doing = .nothing }

    /// A sound, and why the voice might add to it. Whether it does is up to `Speaker`.
    func play(_ c: Clip, saying why: Speaker.Cause? = nil, force: Bool = false) {
        if let why, speaking { speaker.ask(why, Self.now) }
        let on = force || Prefs.sounds
        switch doing {
        case .saying(let now):
            // The sentence is always finished. Only what matters more ends the rest.
            if let why { if why.interrupts(now) { words = []; if on { after = c } } } else if on, c != .news, after == nil { after = c }
        case .sound(let now) where !force && now == .emergency && ![.emergency, .allClear].contains(c): break
        case .sound(let now) where !force && now == c && [.emergency, .allClear].contains(c): break        // twice at once is once
        default: if on { sound(c) } else if !busy, why != nil { doing = .gathering; wait(Self.gather) { $0.talk() } }
        }
    }
    /// The sound of what the person just did. The voice ends its sentence and says no more about it.
    func answered(_ c: Clip) {
        speaker.hush(); words = []
        if case .saying = doing { if Prefs.sounds { after = c } } else if Prefs.sounds { sound(c) }
    }
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var speaking: Bool { Self.speaks(on: Prefs.speak, reader: NSWorkspace.shared.isVoiceOverEnabled, language: Locale.preferredLanguages.first) && !hushed() }
    private func sound(_ c: Clip) {
        clips.values.forEach { $0.stop() }; said?.stop(); said = nil; words = []; after = nil
        guard let p = clips[c] else { return talk() }
        doing = .sound(c); p.volume = Float(Prefs.volume); p.currentTime = 0; p.play(); wait(max(0, p.duration - 0.15)) { $0.talk() }
    }
    private func talk() {
        if let c = after { return sound(c) }
        if !speaking { speaker.hush() }
        while let (why, names) = speaker.next(Self.now, lines: Self.whole[voice] != nil) {
            let p = players(names); guard p.count == names.count else { continue }        // half a sentence helps nobody, and a missing recording is silence, not a robot
            words = p; doing = .saying(why); return word()
        }
        doing = .nothing
    }
    private func word() {
        guard !words.isEmpty else { said = nil; return talk() }
        let p = words.removeFirst(); said = p; p.volume = Float(Prefs.volume); p.play(); wait(p.duration + Self.breath) { $0.word() }
    }
    private func players(_ n: [String]) -> [AVAudioPlayer] { n.compactMap { lines[$0].flatMap(Self.player) } }
    private func wait(_ t: TimeInterval, _ then: @escaping @MainActor (Sound) -> Void) {
        next?.cancel(); let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { then(self) } } }
        next = w; DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: w)
    }
    /// VoiceOver reads the notice already, and the recordings are in English.
    static func speaks(on: Bool, reader: Bool, language: String?) -> Bool { on && !reader && language?.hasPrefix("en") == true }
}

/// A line can sound when it's touched. Off unless someone turns it on, and nothing is made until then.
@MainActor enum LineSound {
    // All player creation, seeking and scheduling stays off the UI thread.
    private final class Voices: @unchecked Sendable {
        private let lane = DispatchQueue(label: "theguard.strings", qos: .userInitiated)
        private var players = [[AVAudioPlayer]]()
        private var index = Array(repeating: 0, count: PluckedString.notes.count)
        func prepare() {
            lane.async { [weak self] in
                guard let self else { return }
                for hz in PluckedString.notes {
                    let samples = (0..<3).map { PluckedString.wav(PluckedString.samples(hz: hz, take: $0)) }
                    let voices = (samples + samples).compactMap { try? AVAudioPlayer(data: $0) }
                    voices.first?.prepareToPlay()
                    self.players.append(voices)
                }
                Task { @MainActor [weak self] in
                    if let self, strings === self, on { hello() }
                }
            }
        }
        func sound(_ note: Int, volume: Float, pan: Float, at time: Double) {
            lane.async { [weak self] in
                guard let self, !self.players[note].isEmpty else { return }
                let delay = time - ProcessInfo.processInfo.systemUptime
                guard delay > -0.09 else { return }
                let voices = self.players[note], i = self.index[note]
                let player = voices[i]
                self.index[note] = (i + 1) % voices.count
                player.volume = volume
                player.pan = pan
                if player.currentTime > 0 { player.currentTime = 0 }
                if delay <= 0 { player.play() }
                else { player.play(atTime: player.deviceCurrentTime + delay) }
            }
        }
    }
    private static var strings: Voices?, sweep = StringSweep()
    static var on: Bool { Prefs.d.bool(forKey: "lineSound") }
    static func prepare() {
        guard on else { rest(); return }
        guard strings == nil else { return }
        strings = Voices()
        strings?.prepare()
    }
    static func rest() { strings = nil; sweep = StringSweep(); greet = false }
    /// Switched on, it plays one note, so it's clear what was switched on.
    static func turn(_ o: Bool) { Prefs.d.set(o, forKey: "lineSound"); if o { greet = true; if strings == nil { prepare() } else { hello() } } else { rest() } }
    private static var greet = false
    private static func hello() { guard greet else { return }; greet = false; strum([.init(id: "", at: 0.5, force: 0.8, width: 2.5)]) }
    /// A quick sweep is a strum: one string after another, the way a hand crosses them. The harder the pull, the louder.
    static func strum(_ slips: [LineModel.Slip]) {
        guard !slips.isEmpty, on else { return }; guard let strings else { return prepare() }
        let now = ProcessInfo.processInfo.systemUptime
        for s in slips {
            let n = PluckedString.note(width: s.width)
            guard let strike = sweep.strike(note: n, force: s.force, now: now) else { continue }
            strings.sound(n, volume: Float(Prefs.volume * strike.gain), pan: Float((s.at - 0.5) * 0.32), at: now + strike.delay)
        }
    }
}
