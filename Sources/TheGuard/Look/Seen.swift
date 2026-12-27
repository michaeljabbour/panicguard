import AppKit
import SwiftUI

/// Whether anyone can be looking at the screen at all. macOS goes on calling windows visible behind the lock screen, and lines that move there only use power.
@MainActor final class Lit: ObservableObject {
    static let shared = Lit(), changed = Notification.Name("theguard.lit")
    @Published private(set) var on = true
    private var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false, asleep = false, away = false, watching: [NSObjectProtocol] = []
    init() {
        func hear(_ c: NotificationCenter, _ n: Notification.Name, _ f: @escaping @MainActor (Lit) -> Void) { watching.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { f(self); self.settle() } } }) }
        let w = NSWorkspace.shared.notificationCenter, d = DistributedNotificationCenter.default()
        hear(d, .init("com.apple.screenIsLocked")) { $0.locked = true }; hear(d, .init("com.apple.screenIsUnlocked")) { $0.locked = false; $0.asleep = false }
        hear(w, NSWorkspace.screensDidSleepNotification) { $0.asleep = true }; hear(w, NSWorkspace.screensDidWakeNotification) { $0.asleep = false }
        hear(w, NSWorkspace.sessionDidResignActiveNotification) { $0.away = true }; hear(w, NSWorkspace.sessionDidBecomeActiveNotification) { $0.away = false }
        on = !locked
    }
    private func settle() { let o = !(locked || asleep || away); if o != on { on = o; NotificationCenter.default.post(name: Self.changed, object: nil) } }
}

/// Says whether its window can really be seen. A menu that has closed keeps its views, and SwiftUI never tells them.
struct Seen: NSViewRepresentable {
    let change: (Bool) -> Void
    final class V: NSView {
        var change: ((Bool) -> Void)?, watching: Any?, lit: Any?, was: Bool?
        override func viewDidMoveToWindow() {
            if let w = watching { NotificationCenter.default.removeObserver(w) }; watching = nil
            if let window { watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tell() } } }
            if lit == nil { lit = NotificationCenter.default.addObserver(forName: Lit.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tell() } } }
            tell()
        }
        func tell() { let on = Lit.shared.on && window?.occlusionState.contains(.visible) == true; if on != was { was = on; let c = change; DispatchQueue.main.async { c?(on) } } }
        deinit { for w in [watching, lit] { if let w { NotificationCenter.default.removeObserver(w) } } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.change = change; return v }
    func updateNSView(_ v: V, context: Context) { v.change = change }
}
