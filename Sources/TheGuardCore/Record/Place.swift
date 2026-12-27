import Foundation

/// Where TheGuard keeps everything. Tests and drills point it somewhere else, so they never touch the person's own.
public enum Place {
    public static let folder: URL = {
        if let p = ProcessInfo.processInfo.environment["THEGUARD_FOLDER"], p.hasPrefix("/") { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TheGuard")
    }()
}
