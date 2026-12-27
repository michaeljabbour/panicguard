import Foundation

/// The five grounds. Four can be chosen; ember appears only when the computer needs help now.
public enum Finish: String, CaseIterable, Sendable, Codable {
    case black, stone, navy, rust, ember
    public static let choices: [Finish] = [.black, .stone, .navy, .rust]
    /// What the settings hold: "system", or a finish by name. Ember is never a choice.
    public static func pick(_ setting: String, dark: Bool, critical: Bool = false) -> Finish {
        critical ? .ember : Finish(rawValue: setting).flatMap { $0 == .ember ? nil : $0 } ?? (dark ? .black : .stone)
    }
    public struct Colors: Equatable, Sendable { public let ground, deep, card, ink, quiet, line, strong, heavy, veryHeavy, felt: UInt32; public let wash, edge: Double }     // wash and edge are ink at that opacity
    public var colors: Colors {
        switch self {
        case .black: return Colors(ground: 0x1B1C1E, deep: 0x141516, card: 0x2D2F32, ink: 0xEDEDEB, quiet: 0xA4A6A9, line: 0x6C6F73, strong: 0xC9CBCD, heavy: 0xD9B270, veryHeavy: 0xE0907A, felt: 0x93B5A3, wash: 0.08, edge: 0.15)
        case .stone: return Colors(ground: 0xEDEEEC, deep: 0xE2E3E1, card: 0xFBFBFA, ink: 0x1B1C1E, quiet: 0x585B5F, line: 0x9DA0A3, strong: 0x44474B, heavy: 0x80590B, veryHeavy: 0xA9432A, felt: 0x5F8C78, wash: 0.06, edge: 0.17)
        case .navy: return Colors(ground: 0x222F4B, deep: 0x1B263E, card: 0x33425F, ink: 0xEEF0F4, quiet: 0xAAB5CA, line: 0x6E7E9E, strong: 0xCDD5E3, heavy: 0xDDB877, veryHeavy: 0xEA9C86, felt: 0x9CC0AE, wash: 0.09, edge: 0.17)
        case .rust: return Colors(ground: 0x994826, deep: 0x863D1F, card: 0x7C381C, ink: 0xFFF6F1, quiet: 0xF6D8CA, line: 0xD08C6E, strong: 0xFBE3D8, heavy: 0xFFD48A, veryHeavy: 0xFFFFFF, felt: 0xC4DDD0, wash: 0.11, edge: 0.24)
        case .ember: return Colors(ground: 0x3A231C, deep: 0x2F1B15, card: 0x523529, ink: 0xFBF0EB, quiet: 0xD6B6A9, line: 0x8F6A5C, strong: 0xE6CFC6, heavy: 0xE9BE79, veryHeavy: 0xF2A48C, felt: 0x93B5A3, wash: 0.09, edge: 0.18)
        }
    }
    public var isDark: Bool { self != .stone }
    /// WCAG contrast between two colours, 1 to 21.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ c: UInt32) -> Double {
            let p = [16, 8, 0].map { (s: UInt32) -> Double in let x = Double((c >> s) & 0xFF) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
        }
        let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
