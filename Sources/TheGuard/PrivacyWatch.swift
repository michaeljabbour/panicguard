import AppKit
import SwiftUI
import TheGuardCore

/// Listens to macOS announce who is using the camera, microphone and screen. Costs almost nothing: it sleeps until something changes.
final class PrivacyWatch: @unchecked Sendable {
    private var p: Process?, stopped = false, tries = 0, heard = false, live = false
    private let lock = NSLock()
    private var swapping = false
    private let changed: @Sendable ([(Sense, String)], Int32?) -> Void, working: @Sendable (Bool) -> Void
    private var rest = Data(), capture: (pid: Int32, at: Date)?

    private let stuck: @Sendable () -> Void
    private var flood: (n: Int, from: Date) = (0, .distantPast), told = false, last: String?

    init(changed: @escaping @Sendable ([(Sense, String)], Int32?) -> Void, stuck: @escaping @Sendable () -> Void, working: @escaping @Sendable (Bool) -> Void) { self.changed = changed; self.stuck = stuck; self.working = working }

    func start() {
        // What was already going on before we arrived.
        DispatchQueue.global(qos: .utility).async { [self] in
            for back in ["15m", "12h"] {      // something may have been running for a long time
                let s = Processes.run("/usr/bin/log", ["show", "--last", back, "--style", "compact", "--predicate", Privacy.activity])
                if let l = s.split(separator: "\n").last(where: { $0.contains("Active activity") }), let a = Privacy.parse(String(l)) { 
                    lock.lock(); let late = live; lock.unlock()
                    if !late { changed(a, nil) }; return      // anything heard live is newer than this
                }
            }
        }
        listen()
    }
    private func listen() {
        let p = Process(), o = Pipe(); self.p = p
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log"); p.arguments = ["stream", "--style", "compact", "--predicate", told ? Privacy.filterWithoutStuck : Privacy.filter]
        p.standardOutput = o; p.standardError = FileHandle.nullDevice
        o.fileHandleForReading.readabilityHandler = { [weak self] h in
            // Its first words are proof that macOS is letting us listen. Until then we don't claim to know.
            let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else { if self?.heard == false { self?.heard = true; self?.working(true) }; self?.take(d) }
        }
        p.terminationHandler = { [weak self] _ in
            guard let self, !self.stopped else { return }
            if self.swapping { self.swapping = false; self.listen(); return }
            self.heard = false; self.working(false); self.tries += 1      // not an administrator, or macOS restarted its log
            DispatchQueue.global().asyncAfter(deadline: .now() + min(600, 5 * pow(2, Double(self.tries)))) { if !self.stopped { self.listen() } }
        }
        do { try p.run() } catch { working(false) }
    }
    private func take(_ d: Data) {
        rest.append(d); if rest.count > 1 << 20 { rest.removeAll() }
        while let i = rest.firstIndex(of: 10) {
            let l = String(decoding: rest[rest.startIndex..<i], as: UTF8.self); rest.removeSubrange(rest.startIndex...i)
            if l.hasSuffix(Privacy.stuck) {       // a few are normal when an app quits; a flood that lasts is not
                if Date().timeIntervalSince(flood.from) > 10 { flood = (0, Date()) }; flood.n += 1
                if flood.n > 300, !told { told = true; stuck(); swapping = true; p?.terminate() }        // said once, then stop listening for it
            } else if let pid = Privacy.capturePid(l) { capture = (pid, Date()) }
            else if let a = Privacy.parse(l) {
                lock.lock(); live = true; lock.unlock()
                let key = a.map { $0.sense.rawValue + $0.id }.sorted().joined(); if key == last { continue }; last = key      // macOS repeats itself every time it checks its own location
                changed(a, capture.flatMap { Date().timeIntervalSince($0.at) < 10 ? $0.pid : nil })
            }
        }
    }
    func stop() { stopped = true; p?.terminate() }
}

extension Sense {
    var symbol: String { switch self { case .camera: return "video.fill"; case .microphone: return "mic.fill"; case .screen: return "rectangle.inset.filled.on.rectangle"; case .location: return "location.fill"; case .keyboard: return "keyboard.fill" } }
    var color: Color { switch self { case .camera: return .green; case .microphone: return .orange; case .screen: return .purple; case .location: return .blue; case .keyboard: return .teal } }
    var settings: URL {
        let k = ["camera": "Privacy_Camera", "microphone": "Privacy_Microphone", "screen": "Privacy_ScreenCapture", "location": "Privacy_LocationServices", "keyboard": "Privacy_Accessibility"][rawValue]!
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?" + k)!
    }
}
