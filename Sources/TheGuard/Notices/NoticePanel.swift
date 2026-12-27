import AppKit
import Combine
import SwiftUI
import TheGuardCore

struct AlertStack: View {
    @ObservedObject var watch: Watch
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 10) {
            ForEach(watch.alerts) { AlertCard(watch: watch, item: $0).transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }
        }
        .padding(16).fixedSize()
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: watch.alerts.map(\.id))
    }
}

/// Borderless windows normally refuse the keyboard. This one accepts it when asked, so nobody needs a mouse.
final class CardWindow: NSPanel { override var canBecomeKey: Bool { true } }

/// Floats above everything, on every desktop, and never takes the keyboard from what you are typing in.
@MainActor final class AlertPanel {
    private let panel = CardWindow(contentRect: .init(x: 0, y: 0, width: 422, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var watching: AnyCancellable?, sizing: Any?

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
        watching = watch.$alerts.receive(on: DispatchQueue.main).sink { [weak self] a in
            guard let self else { return }
            if a.isEmpty { self.panel.orderOut(nil) } else { self.place(); self.panel.orderFrontRegardless() }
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
