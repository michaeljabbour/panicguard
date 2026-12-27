import AppKit
import SwiftUI
import TheGuardCore

/// Listens to macOS announce who is using the camera, microphone and screen. Costs almost nothing: it sleeps until something changes.
final class PrivacyWatch: @unchecked Sendable {
    private var p: Process?, stopped = false, tries = 0
    private let changed: @Sendable ([(Sense, String)], Int32?) -> Void, working: @Sendable (Bool) -> Void
    private var rest = Data(), capture: (pid: Int32, at: Date)?
    private static let filter = "(subsystem == \"com.apple.controlcenter\" AND category == \"sensor-indicators\" AND eventMessage BEGINSWITH \"Active activity\") OR (process == \"replayd\" AND eventMessage CONTAINS \"accepted client connection\")"

    init(changed: @escaping @Sendable ([(Sense, String)], Int32?) -> Void, working: @escaping @Sendable (Bool) -> Void) { self.changed = changed; self.working = working }

    func start() {
        // What was already going on before we arrived.
        DispatchQueue.global(qos: .utility).async { [self] in
            let s = Processes.run("/usr/bin/log", ["show", "--last", "15m", "--style", "compact", "--predicate", Self.filter])
            if let l = s.split(separator: "\n").last(where: { $0.contains("Active activity") }), let a = Privacy.parse(String(l)) { changed(a, nil) }
        }
        listen()
    }
    private func listen() {
        let p = Process(), o = Pipe(); self.p = p
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log"); p.arguments = ["stream", "--style", "compact", "--predicate", Self.filter]
        p.standardOutput = o; p.standardError = FileHandle.nullDevice
        o.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else { self?.take(d) }
        }
        p.terminationHandler = { [weak self] _ in
            guard let self, !self.stopped else { return }
            self.working(false); self.tries += 1      // not an administrator, or macOS restarted its log
            DispatchQueue.global().asyncAfter(deadline: .now() + min(600, 5 * pow(2, Double(self.tries)))) { if !self.stopped { self.listen() } }
        }
        do { try p.run(); working(true) } catch { working(false) }
    }
    private func take(_ d: Data) {
        rest.append(d); if rest.count > 1 << 20 { rest.removeAll() }
        while let i = rest.firstIndex(of: 10) {
            let l = String(decoding: rest[rest.startIndex..<i], as: UTF8.self); rest.removeSubrange(rest.startIndex...i)
            if let pid = Privacy.capturePid(l) { capture = (pid, Date()) }
            else if let a = Privacy.parse(l) { changed(a, capture.flatMap { Date().timeIntervalSince($0.at) < 10 ? $0.pid : nil }) }
        }
    }
    func stop() { stopped = true; p?.terminate() }
}

extension Sense {
    var symbol: String { switch self { case .camera: return "video.fill"; case .microphone: return "mic.fill"; case .screen: return "rectangle.inset.filled.on.rectangle"; case .location: return "location.fill" } }
    var color: Color { switch self { case .camera: return .green; case .microphone: return .orange; case .screen: return .purple; case .location: return .blue } }
    var settings: URL {
        let k = ["camera": "Privacy_Camera", "microphone": "Privacy_Microphone", "screen": "Privacy_ScreenCapture", "location": "Privacy_LocationServices"][rawValue]!
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?" + k)!
    }
}
