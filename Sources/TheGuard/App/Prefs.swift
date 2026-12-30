import Foundation
import TheGuardCore

enum Prefs {
    static let d = UserDefaults.standard
    static func register() {
        d.register(defaults: ["sounds": true, "volume": 0.7, "speak": false, "autoPause": true, "captureCheck": true, "updates": true, "privacy": "first", "protected": [String](),
                             "finish": "system", "movement": true, "lineSound": false, "stringSound": "harp", "voice": "marshall", "grouped": true, "agentsShare": true, "shareAdvice": true, "adjustBids": true, "checkComputer": true, "keepFree": 0, "turnOrder": "bid", "neverBid": [String]()])
    }
    static var sounds: Bool { d.bool(forKey: "sounds") }
    static var volume: Double { d.double(forKey: "volume") }
    static var voice: String { d.string(forKey: "voice") ?? "" }
    static var stringSound: PluckedString.Kind { .pick(d.string(forKey: "stringSound") ?? "") }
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
    static var checkComputer: Bool { d.bool(forKey: "checkComputer") }
    /// Whether the person was asked about connecting the AI tools found here. They are asked once.
    static var toolsOffered: Bool { get { d.bool(forKey: "toolsOffered") } set { d.set(newValue, forKey: "toolsOffered") } }
    static var captureCheck: Bool { d.bool(forKey: "captureCheck") }
    static var protected: [String] {
        get { d.stringArray(forKey: "protected") ?? [] }
        set { d.set(newValue, forKey: "protected") }
    }
}
