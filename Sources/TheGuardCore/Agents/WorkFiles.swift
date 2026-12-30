import Darwin
import Foundation

/// A file or folder an agent says it is working on. It is worked out beside the agent that asks, so the app never looks in anyone's folders.
/// The same rules are in `portable/src/files.rs`.
public struct WorkFile: Codable, Equatable, Sendable {
    /// The git worktree it is in, or nothing outside git. `path` is inside that worktree, and empty for all of it.
    public var root, path: String
    public init(root: String, path: String) { self.root = root; self.path = path }

    public static let most = 32, longest = 1_000        // paths, bytes
    /// Two claims meet when one key starts with the other. The slashes keep `src/app` and `src/apple` apart, and Macs rarely tell capitals apart.
    var key: String { root.lowercased() + "\0" + path.lowercased().split(separator: "/").map { $0 + "/" }.joined() }
    var shown: String { path.isEmpty ? "." : path }
    var sound: Bool { root.utf8.count + path.utf8.count <= Self.longest }

    /// What an agent named, and how many of its paths could not be placed. A worktree by itself means all of it.
    public static func find(_ paths: [String], worktree: String?) -> (files: [WorkFile], missed: Int) {
        let base = worktree.flatMap { $0.isEmpty ? nil : $0 }.map(home)
        if paths.isEmpty { guard let base else { return ([], 0) }; if let all = place(base) { return ([all], 0) }; return ([], 1) }
        var files: [WorkFile] = []
        for p in paths.prefix(most).map(home) where !p.isEmpty {
            if let f = place(p.hasPrefix("/") ? p : base.map { $0 + "/" + p } ?? "") { files.append(f) }
        }
        return (files, paths.count - files.count)
    }
    public static func missed(_ n: Int) -> String { "\(n) of your paths couldn't be checked. Give `worktree` as a full path, and no more than \(most) paths." }

    private static func home(_ p: String) -> String { p == "~" || p.hasPrefix("~/") ? NSHomeDirectory() + p.dropFirst() : p }
    private static func place(_ p: String) -> WorkFile? {
        guard p.hasPrefix("/"), p.utf8.count <= longest, !p.contains("\0") else { return nil }
        // One step at a time, so a link is followed before a `..` after it. What isn't there yet is taken as written. src/** is src.
        var all: [String] = []
        for x in p.split(separator: "/").map(String.init) {
            if x.contains("*") { break }; if x == "." { continue }; if x == ".." { _ = all.popLast(); continue }
            all.append(x); if let r = realpath("/" + all.joined(separator: "/"), nil) { all = String(cString: r).split(separator: "/").map(String.init); free(r) }
        }
        for n in stride(from: all.count, to: 0, by: -1) {
            let root = "/" + all[..<n].joined(separator: "/")
            if isWorktree(root) { let f = WorkFile(root: root, path: all[n...].joined(separator: "/")); return f.sound ? f : nil }
        }
        let f = WorkFile(root: "", path: "/" + all.joined(separator: "/")); return f.sound ? f : nil
    }
    /// A clone has a `.git` folder. A linked worktree has a `.git` file, and so does a submodule, which belongs to the worktree around it.
    private static func isWorktree(_ d: String) -> Bool {
        var folder: ObjCBool = false; guard FileManager.default.fileExists(atPath: d + "/.git", isDirectory: &folder) else { return false }
        guard !folder.boolValue, let s = try? String(contentsOfFile: d + "/.git", encoding: .utf8) else { return true }
        // Whichever is last: a worktree can have submodules, and a submodule worktrees.
        guard let m = s.range(of: "/modules/", options: .backwards) else { return true }
        return s.range(of: "/worktrees/", options: .backwards).map { $0.lowerBound > m.lowerBound } ?? false
    }
}
/// Another agent on the same files. `paths` are the asking agent's own, so nobody learns what the other one named.
/// Two agents on the same files, as the person sees it.
public struct SharedFiles: Equatable, Identifiable, Sendable {
    public var id: String { agents.joined(separator: "\0") }
    public var agents: [String], paths: [String]
    public init(agents: [String], paths: [String]) { self.agents = agents; self.paths = paths }
    public var title: String { "\(Words.list(agents)) are working on the same files" }
    public var words: String { paths.prefix(4).map { $0 == "." ? "the whole worktree" : $0 }.joined(separator: ", ") + (paths.count > 4 ? " and \(paths.count - 4) more" : "") }
}
public struct Overlap: Codable, Equatable, Sendable { public var agent: String, paths: [String] }
