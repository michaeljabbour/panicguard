import Foundation

/// Rough shelves for the app list. Mostly what each app tells macOS about itself, with a few put right by hand.
public enum AppGroup: String, CaseIterable, Sendable, Codable {
    case ai, work, web, developer, creative, chat, security, other, system
    public var title: String { switch self { case .ai: return "AI"; case .work: return "Work"; case .web: return "Web"; case .developer: return "Developer"; case .creative: return "Creative"; case .chat: return "Messages and calls"; case .security: return "Security and IT"; case .other: return "Other"; case .system: return "macOS" } }
    public var symbol: String { switch self { case .ai: return "sparkles"; case .work: return "briefcase"; case .web: return "globe"; case .developer: return "hammer"; case .creative: return "paintbrush"; case .chat: return "bubble.left.and.bubble.right"; case .security: return "lock.shield"; case .other: return "square.grid.2x2"; case .system: return "gearshape.2" } }

    static let known: [(AppGroup, [String])] = [
        (.security, ["defender", "moonlock", "intune", "crowdstrike", "falcon", "sentinelone", "jamf", "1password", "bitwarden", "little snitch", "malwarebytes", "cleanmymac", "global secure access", "tailscale", "company portal", "data loss prevention", "dlp", "theguard", "yubico", "okta", "vpn", "zscaler", "nordlayer"]),
        (.web, ["safari", "google chrome", "microsoft edge", "firefox", "brave browser", "arc", "vivaldi", "opera", "orion", "duckduckgo"]),
        (.chat, ["slack", "zoom.us", "microsoft teams", "whatsapp", "messages", "facetime", "discord", "telegram", "signal", "webex", "mail", "microsoft outlook"]),
        (.developer, ["warp", "terminal", "iterm", "iterm2", "ghostty", "xcode", "docker", "orbstack", "node", "python", "python3", "java", "rustc", "cargo", "clang", "swift-frontend", "git", "visual studio code", "ollama"]),
    ]
    public static func of(_ name: String, path: String?, category: String? = nil) -> AppGroup {
        let n = name.lowercased(), base = String(n.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces)
        for (g, l) in known where g == .security ? l.contains(where: { n.contains($0) }) : l.contains(base) { return g }
        if Privacy.isAI(name) { return .ai }
        switch (category ?? path.flatMap(Titles.category))?.replacingOccurrences(of: "public.app-category.", with: "") {
        case "developer-tools"?: return .developer
        case "productivity"?, "business"?, "finance"?, "education"?, "reference"?: return .work
        case "graphics-design"?, "photography"?, "video"?, "music"?, "entertainment"?: return .creative
        case "social-networking"?: return .chat
        default: break
        }
        guard let path else { return .system }
        return Processes.isSystem(path + "/") ? .system : .other
    }
}
