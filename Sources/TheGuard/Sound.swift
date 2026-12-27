import AVFoundation
import TheGuardCore

/// Sounds are rendered once at launch, so nothing has to be loaded when the Mac is struggling.
@MainActor final class Sound {
    static let shared = Sound()
    private let players: [Tone: AVAudioPlayer]
    private let voice = AVSpeechSynthesizer()

    private init() {
        var p: [Tone: AVAudioPlayer] = [:]
        for t in Tone.allCases { if let a = try? AVAudioPlayer(data: t.wav()) { a.prepareToPlay(); p[t] = a } }
        players = p
    }
    func play(_ t: Tone, force: Bool = false) {
        guard force || Prefs.sounds, let p = players[t] else { return }
        p.volume = Float(Prefs.volume); p.currentTime = 0; p.play()
    }
    func say(_ text: String, force: Bool = false) {
        guard force || Prefs.speak else { return }
        let u = AVSpeechUtterance(string: text)
        u.volume = Float(Prefs.volume); u.preUtteranceDelay = 1.6     // after the tone, not over it
        voice.stopSpeaking(at: .immediate); voice.speak(u)
    }
}

enum Prefs {
    static let d = UserDefaults.standard
    static func register() {
        d.register(defaults: ["sounds": true, "volume": 0.7, "speak": false, "autoPause": true, "captureCheck": true, "agentsAct": false, "updates": true, "privacy": "first", "protected": [String]()])
    }
    static var sounds: Bool { d.bool(forKey: "sounds") }
    static var volume: Double { d.double(forKey: "volume") }
    static var speak: Bool { d.bool(forKey: "speak") }
    static var autoPause: Bool { d.bool(forKey: "autoPause") }
    static var privacy: String { d.string(forKey: "privacy") ?? "first" }
    static var updates: Bool { d.bool(forKey: "updates") }
    static var agentsAct: Bool { d.bool(forKey: "agentsAct") }
    static var captureCheck: Bool { d.bool(forKey: "captureCheck") }
    static var protected: [String] {
        get { d.stringArray(forKey: "protected") ?? [] }
        set { d.set(newValue, forKey: "protected") }
    }
}
