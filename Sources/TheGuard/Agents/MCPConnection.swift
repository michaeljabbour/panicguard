import Foundation
import TheGuardCore

/// A stdio server holds a marker from handshake completion to EOF. Only a
/// known display name and scope survive parsing. Client names are self-reported.
struct MCPConnection: Equatable {
    let name: String
    let scope: String

    static func client(_ raw: String) -> String {
        switch raw.lowercased() {
        case "codex", "codex-cli", "codex-mcp-client", "codex_cli_rs": return "Codex"
        case "claude-code", "claude code": return "Claude Code"
        case "claude-desktop", "claude desktop": return "Claude Desktop"
        case "amplifier": return "Amplifier"
        case "gemini-cli", "gemini cli": return "Gemini CLI"
        case "qwen-code", "qwen code": return "Qwen Code"
        case "cursor", "cursor-vscode": return "Cursor"
        case "copilot-cli", "copilot cli": return "Copilot CLI"
        case "opencode": return "OpenCode"
        default: return "Unknown client"
        }
    }

    static var directory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("theguard-mcp", isDirectory: true) }

    /// Empty, owner-only files in the user's temporary directory. A process
    /// killed before EOF cannot leave a live session, even if its PID is reused.
    func mark(in folder: URL = directory) -> URL? {
        let pid = getpid(), started = Processes.startTime(pid)
        guard started != 0, Self.client(name) == name, ["Resources", "Full tools"].contains(scope) else { return nil }
        if mkdir(folder.path, 0o700) != 0 && errno != EEXIST { return nil }
        guard Self.privateFolder(folder) else { return nil }
        let url = folder.appendingPathComponent("\(pid).\(started).\(name).\(scope)")
        let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        close(fd)
        return url
    }

    private static func privateFolder(_ folder: URL) -> Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && info.st_uid == getuid() &&
            info.st_mode & S_IFMT == S_IFDIR && info.st_mode & 0o077 == 0
    }

    static func live(in folder: URL = directory) -> [Self] {
        guard privateFolder(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.compactMap { file -> Self? in
            let parts = file.components(separatedBy: ".")
            guard parts.count == 4, let pid = Int32(parts[0]), pid > 0,
                  let start = UInt64(parts[1]), start > 0, client(parts[2]) == parts[2],
                  ["Resources", "Full tools"].contains(parts[3]) else { return nil }
            let current = Processes.startTime(pid)
            guard current == start else {
                if current != 0 || (kill(pid, 0) != 0 && errno == ESRCH) { unlink(folder.appendingPathComponent(file).path) }
                return nil
            }
            return Self(name: parts[2], scope: parts[3])
        }.sorted { ($0.name, $0.scope) < ($1.name, $1.scope) }
    }
}
