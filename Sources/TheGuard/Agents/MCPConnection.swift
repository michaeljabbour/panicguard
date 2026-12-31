import Foundation
import TheGuardCore

/// A stdio server holds a marker from handshake completion to EOF. Only a
/// known display name and scope survive parsing. Client names are self-reported.
struct MCPConnection: Equatable {
    let name: String
    let scope: String
    var phase = "Connected"

    static func client(_ raw: String) -> String {
        switch raw.lowercased() {
        case "codex", "codex-cli", "codex-mcp-client", "codex_cli_rs": return "Codex"
        case "claude-code", "claude code": return "Claude Code"
        case "claude-desktop", "claude desktop": return "Claude Desktop"
        case "amplifier": return "Amplifier"
        case "antigravity", "antigravity ide", "antigravity-ide", "antigravity-cli", "google antigravity", "agy": return "Antigravity"
        case "gemini-cli", "gemini cli", "gemini-cli-mcp-client": return "Gemini CLI"
        case "qwen-code", "qwen code": return "Qwen Code"
        case "cursor", "cursor-vscode": return "Cursor"
        case "copilot-cli", "copilot cli": return "Copilot CLI"
        case "opencode": return "OpenCode"
        case let s where s.hasPrefix("qwen-cli-mcp-client"): return "Qwen Code"      // it adds the name it gave the server
        default: return "Unknown client"
        }
    }

    static var directory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("theguard-mcp", isDirectory: true) }

    /// Owner-only markers contain at most the last renewal time. A process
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

    /// Writes down that a client has loaded TheGuard's tools: when, and which copy it reached. Only this makes "connected" true; an entry in a settings file doesn't.
    static func saw(_ client: String, program: String? = Bundle.main.executablePath, in folder: URL = Place.folder.appendingPathComponent("seen", isDirectory: true)) {
        guard client != "Unknown client", Self.client(client) == client, let program,
              let note = try? JSONSerialization.data(withJSONObject: ["at": Int(Date().timeIntervalSince1970), "program": program] as [String: Any]) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? note.write(to: folder.appendingPathComponent(client + ".json"), options: .atomic)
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
            var connection = Self(name: parts[2], scope: parts[3])
            let url = folder.appendingPathComponent(file)
            if let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
               info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 20) <= 12,
               let value = try? String(contentsOf: url, encoding: .utf8), let stamp = Int(value) {
                let now = Int(Date().timeIntervalSince1970)
                connection.phase = (now-89...now).contains(stamp) ? "Coordinating" : "Participating"
            }
            return connection
        }.sorted { ($0.name, $0.scope) < ($1.name, $1.scope) }
    }
}

/// Evidence belongs to this stdio process alone. Keep no arguments or reasons.
struct MCPActivity {
    var participating = false
    var renewed = [UInt32: Int]()

    mutating func observe(_ response: String, renewing: Bool, marker: URL, now: Int) {
        struct Envelope: Decodable {
            struct Result: Decodable {
                struct Item: Decodable { let text: String }
                let content: [Item]
            }
            let result: Result
        }
        guard let text = (try? JSONDecoder().decode(Envelope.self, from: Data(response.utf8)))?.result.content.first?.text,
              let reply = try? JSONDecoder().decode(TurnReply.self, from: Data(text.utf8)),
              let id = reply.claim else { return }
        renewed = renewed.filter { $0.value == 0 || $0.value > now - 90 }
        switch reply.answer {
        case "go", "wait", "use_less":
            participating = true
            if renewed.count < 256 || renewed[id] != nil { renewed[id] = renewing ? now : 0 }
        case "released", "stop": renewed[id] = nil
        default: return
        }
        guard participating else { return }
        let stamp = renewed.values.max() ?? 0
        try? Data(String(stamp).utf8).write(to: marker, options: .atomic)
    }
}
