import Foundation
import CryptoKit
import Security

/// Pin both the repository and the exact release the person chose.
public struct MacRelease: Sendable {
    let url: URL, digest: String, size: Int
    public enum Failure: String, LocalizedError {
        case missing = "The release has no matching Mac download with a checksum."
        case integrity = "The download failed verification. Your app was left in place."
        case location = "Move TheGuard to a writable Applications folder first."
        case signing = "The new app failed Apple's checks or has a different publisher."
        case install = "The update couldn't be prepared. Check available space and permissions."
        public var errorDescription: String? { rawValue }
    }
    init(_ data: Data, version: String, mine: String) throws {
        let name = "TheGuard-\(version).dmg"
        guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              Updates.isNewer(version, than: mine),
              let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              reply["tag_name"] as? String == "v" + version,
              reply["draft"] as? Bool == false, reply["prerelease"] as? Bool == false,
              let assets = reply["assets"] as? [[String: Any]],
              let asset = assets.first(where: { $0["name"] as? String == name }),
              let hash = asset["digest"] as? String, hash.count == 71, hash.hasPrefix("sha256:"),
              let bytes = asset["size"] as? Int, (1...268435456).contains(bytes)
        else { throw Failure.missing }
        digest = hash; size = bytes
        url = Updates.home.appendingPathComponent("releases/download/v\(version)/\(name)")
    }
    func verify(_ data: Data) throws {
        guard data.count == size, "sha256:" + SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else { throw Failure.integrity }
    }
    static func team(_ app: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] as? String
    }
    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure.install }
    }
    // Slow connections can keep making progress well past three minutes.
    // The request timer restarts as bytes arrive. Keep a separate total bound.
    static func transferConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 20 * 60
        config.httpAdditionalHeaders = ["User-Agent": "TheGuard"]
        return config
    }
    final class Transfer: NSObject, URLSessionTaskDelegate {
        let size: Int64
        let report: @Sendable (Int) -> Void
        init(size: Int, report: @escaping @Sendable (Int) -> Void) {
            self.size = Int64(size)
            self.report = report
        }
        func percent(_ written: Int64) -> Int {
            Int(min(size, max(0, written)) * 100 / size)
        }
        // Async downloads own the file and don't deliver didWriteData callbacks.
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            Task { [weak task] in
                var last = 0
                while let task, task.state != .completed, task.state != .canceling {
                    let current = percent(task.countOfBytesReceived)
                    if current > last && current < 100 {
                        last = current
                        report(current)
                    }
                    try await Task.sleep(for: .milliseconds(400))
                }
            }
        }
    }
    public static func prepare(version: String, mine: String, app: URL,
                               progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> URL {
        let fm = FileManager.default, parent = app.deletingLastPathComponent()
        guard app.pathExtension == "app", fm.isWritableFile(atPath: parent.path),
              app.resolvingSymlinksInPath().path == app.path else { throw Failure.location }
        let session = URLSession(configuration: transferConfiguration())
        defer { session.invalidateAndCancel() }
        let (json, response) = try await session.data(from: Updates.source)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.missing }
        let asset = try MacRelease(json, version: version, mine: mine)
        let transfer = Transfer(size: asset.size, report: progress)
        let (file, download) = try await session.download(from: asset.url, delegate: transfer)
        guard (download as? HTTPURLResponse)?.statusCode == 200, download.url?.scheme == "https" else { throw Failure.integrity }
        progress(100)
        try asset.verify(Data(contentsOf: file, options: .mappedIfSafe))
        let stage = parent.appendingPathComponent(".theguard-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var ready = false
        defer { if !ready { try? fm.removeItem(at: stage) } }
        let disk = stage.appendingPathComponent("disk"), candidate = stage.appendingPathComponent("TheGuard.app")
        let image = stage.appendingPathComponent("update.dmg")
        try fm.copyItem(at: file, to: image)
        defer { try? fm.removeItem(at: image) }
        try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", disk.path, image.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", disk.path]) }
        try run("/usr/bin/ditto", [disk.appendingPathComponent("TheGuard.app").path, candidate.path])
        guard candidate.resolvingSymlinksInPath().path == candidate.path,
              let bundle = Bundle(url: candidate), bundle.bundleIdentifier == "io.github.michaeljabbour.theguard",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              team(candidate) == (team(app) ?? "K74P73BUKF")
        else { throw Failure.signing }
        do {
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
            try run("/usr/sbin/spctl", ["--assess", "--type", "execute", candidate.path])
        } catch { throw Failure.signing }
        ready = true
        return candidate
    }

    /// Exchange on one volume. Keep the previous bundle until Launch Services accepts the replacement.
    public static func replace(_ app: URL, with candidate: URL) throws {
        _ = try exchange(app, candidate, waitingFor: getpid(), launcher: "/usr/bin/open")
    }
    static func exchange(_ app: URL, _ candidate: URL, waitingFor pid: Int32, launcher: String) throws -> Process {
        guard renamex_np(candidate.path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.install }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", """
        while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.25; done
        if "$5" "$2"; then
          /bin/rm -rf "$3"
          /bin/rmdir "$4"
        else
          /bin/mv "$2" "$4/failed.app" && /bin/mv "$3" "$2" && "$5" "$2"
        fi
        """, "theguard", String(pid), app.path, candidate.path, candidate.deletingLastPathComponent().path, launcher]
        do { try p.run(); return p } catch { _ = renamex_np(candidate.path, app.path, UInt32(RENAME_SWAP)); throw error }
    }
}
