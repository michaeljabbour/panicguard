import Foundation

/// Where TheGuard keeps everything. Tests and drills point it somewhere else, so they never touch the person's own.
public enum Place {
    public static let folder: URL = {
        if let p = ProcessInfo.processInfo.environment["THEGUARD_FOLDER"], p.hasPrefix("/") { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TheGuard")
    }()
    /// For checks only: a test copy, in a folder of its own, may act at once instead of asking through its first ten minutes.
    /// `THEGUARD_KNOWS_USE=1` counts only beside `THEGUARD_FOLDER`, so a copy on the person's own records always asks.
    public static func knowsUse(_ env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        env["THEGUARD_KNOWS_USE"] == "1" && env["THEGUARD_FOLDER"]?.hasPrefix("/") == true
    }
}
