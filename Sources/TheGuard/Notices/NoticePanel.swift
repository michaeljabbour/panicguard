import AppKit
import Combine
import SwiftUI
import TheGuardCore

/// Borderless windows normally refuse the keyboard. This one accepts it when asked, so nobody needs a mouse.
final class CardWindow: NSPanel { override var canBecomeKey: Bool { true } }

/// Floats above everything, on every desktop, and never takes the keyboard from what you are typing in.
@MainActor final class AlertPanel {
    private let panel = CardWindow(contentRect: .init(x: 0, y: 0, width: 422, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var watching: AnyCancellable?, sizing: Any?, outside: Any?

    init(_ watch: Watch, invisible: Bool = false) {
        if invisible { panel.alphaValue = 0; panel.ignoresMouseEvents = true }     // tests shouldn't look like alarms
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.becomesKeyOnlyIfNeeded = true; panel.hidesOnDeactivate = false; panel.title = "TheGuard"
        let host = NSHostingController(rootView: AlertStack(watch: watch))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host      // built now, so showing it later needs almost no memory
        sizing = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() } }
        watching = Publishers.CombineLatest(watch.$alerts.map(\.isEmpty), watch.$earlier).removeDuplicates { $0 == $1 }.receive(on: DispatchQueue.main).sink { [weak self, weak watch] none, earlier in
            guard let self else { return }
            if none, !earlier { self.panel.orderOut(nil) } else { self.place(); self.panel.orderFrontRegardless() }
            // Someone who asks for Earlier today wants it now, so Escape should close it. A click anywhere else does too.
            if earlier, self.outside == nil {
                if !invisible { self.panel.makeKeyAndOrderFront(nil) }
                self.outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in MainActor.assumeIsolated { watch?.earlier = false } }
            } else if !earlier, let o = self.outside { NSEvent.removeMonitor(o); self.outside = nil }
        }
    }
    var showing: Bool { panel.isVisible }
    func focus() { if panel.isVisible { panel.makeKeyAndOrderFront(nil) } else { NSSound.beep() } }
    private func place() {
        guard let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: s.maxX - panel.frame.width, y: s.maxY - panel.frame.height))
        panel.invalidateShadow()
    }
}
