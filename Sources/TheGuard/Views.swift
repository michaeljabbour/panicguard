import AppKit
import Combine
import TheGuardCore
import SwiftUI

extension Level {
    var color: Color { switch self { case .calm: return .green; case .warning: return .orange; case .critical: return .red } }
    var symbol: String { switch self { case .calm: return "checkmark.shield.fill"; case .warning: return "exclamationmark.shield.fill"; case .critical: return "exclamationmark.octagon.fill" } }
}

/// Small copies, kept. The originals run to a megapixel each, and were most of what an open menu held in memory.
@MainActor private var icons: [String: NSImage] = [:]
@MainActor func forgetIcons() { icons = [:] }
@MainActor func appIcon(_ path: String?) -> NSImage? {
    guard let path else { return nil }; if let i = icons[path] { return i }
    let big = NSWorkspace.shared.icon(forFile: path), n = 104
    guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return big }
    r.size = NSSize(width: 52, height: 52)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); big.draw(in: NSRect(x: 0, y: 0, width: 52, height: 52)); NSGraphicsContext.restoreGraphicsState()
    let i = NSImage(size: r.size); i.addRepresentation(r); if icons.count > 80 { icons = [:] }; icons[path] = i; return i
}

/// Says whether its window can really be seen. A menu that has closed keeps its views, and SwiftUI never tells them.
struct Seen: NSViewRepresentable {
    let change: (Bool) -> Void
    final class V: NSView {
        var change: ((Bool) -> Void)?, watching: Any?, was: Bool?
        override func viewDidMoveToWindow() {
            if let w = watching { NotificationCenter.default.removeObserver(w) }; watching = nil
            if let window { watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tell() } } }
            tell()
        }
        func tell() { let on = window?.occlusionState.contains(.visible) ?? false; if on != was { was = on; let c = change; DispatchQueue.main.async { c?(on) } } }
        deinit { if let w = watching { NotificationCenter.default.removeObserver(w) } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.change = change; return v }
    func updateNSView(_ v: V, context: Context) { v.change = change }
}

struct PlainButton: ButtonStyle {
    var prominent = false, danger = false
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 13).frame(minHeight: 30)
            .foregroundStyle(prominent ? Color(nsColor: .windowBackgroundColor) : danger ? Color.red : Color.primary)
            .background(prominent ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.primary.opacity(0.09)), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: focused ? 2 : 0))
            .opacity(c.isPressed ? 0.65 : 1).contentShape(Capsule())
    }
}

// MARK: the alert

/// Escape gives the safe answer, on one card at a time.
struct Escape: ViewModifier { let on: Bool; func body(content: Content) -> some View { if on { content.keyboardShortcut(.cancelAction) } else { content } } }

struct AlertCard: View {
    @ObservedObject var watch: Watch
    let item: AlertItem
    var opaque = false
    @State var confirming = false
    @State private var hovering = false
    @State private var left = 14.0
    @Environment(\.accessibilityReduceMotion) private var still

    /// "Safe to resume" is a question while something is still paused, so it stays.
    private var waiting: Bool { if case .good = item.kind { return !watch.paused.isEmpty }; return false }
    private var first: Bool { watch.alerts.first?.id == item.id }
    private var app: PausedApp? { if case .paused(let a) = item.kind { return a }; return nil }
    private var badge: (String, Color) {
        switch item.kind {
        case .paused: return ("pause.fill", .orange)
        case .critical: return ("exclamationmark", .red)
        case .warning: return ("exclamationmark", .orange)
        case .good: return ("checkmark", .green)
        case .crash: return ("arrow.counterclockwise", .indigo)
        case .capture: return ("record.circle", .orange)
        case .update: return ("arrow.down", .blue)
        case .privacy(let a): return (a.uses.symbol, a.uses.color)
        case .ask(let r): return (r.verb == "pause" ? "pause.fill" : "play.fill", .blue)
        }
    }
    private var text: (String, String) {
        guard let a = app else { return (item.message.title, item.message.body) }
        if watch.stubborn.contains(a.id) { return ("\(a.name) hasn't quit yet", "It may be asking you to save. Look for its window before you force it.") }
        if watch.quitting.contains(a.id) { return ("Quitting \(a.name)", "If it asks you to save, go ahead.") }
        if confirming {
            return ("Quit \(a.name)?", a.bundlePath != nil ? "It will wake up and get a chance to save your work." : "It will stop right away. Anything it hasn't saved will be lost.")
        }
        return (item.message.title, item.message.body)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    Text(text.0).font(.system(size: 15, weight: .semibold))
                    Text(text.1).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.78)).lineSpacing(1.5)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                if watch.demo { Text("Example").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
                else if first && !item.fades { Text("⌃⌥⌘G for keyboard").font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1).accessibilityHidden(true) }
                Spacer(minLength: 0); buttons
            }
        }
        .padding(18).frame(width: 390)
        .background { if opaque { RoundedRectangle(cornerRadius: 22).fill(Color(nsColor: .windowBackgroundColor)) } else { RoundedRectangle(cornerRadius: 22).fill(.regularMaterial) } }
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.primary.opacity(0.12)))
        .onAppear { if item.confirming { confirming = true } }
        .onHover { hovering = $0 }
        .task {      // only cards that fade need a clock
            if case .ask = item.kind, !opaque {      // an old request may no longer make sense
                try? await Task.sleep(for: .seconds(120)); if !Task.isCancelled { watch.dismiss(item.id) }
                return
            }
            guard item.fades, !opaque, !waiting else { return }
            while left > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; if !hovering { left -= 1 } }
            watch.dismiss(item.id)
        }
        .animation(still ? nil : .snappy(duration: 0.2), value: confirming)
    }

    private var icon: some View {
        let (symbol, color) = badge
        return Group {
            if let i = appIcon(item.iconPath) {
                Image(nsImage: i).resizable().frame(width: 52, height: 52)
                    .saturation(app == nil ? 1 : 0.15)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: symbol).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(color, in: Circle()).offset(x: 4, y: 3)
                    }
            } else {
                Image(systemName: symbol).font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(color.gradient, in: Circle())
            }
        }.accessibilityHidden(true)
    }

    @ViewBuilder private var buttons: some View {
        if let a = app {
            if watch.stubborn.contains(a.id) {
                Button("Force Quit") { watch.forceQuit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Leave It Open") { watch.quitting.remove(a.id); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
            } else if watch.quitting.contains(a.id) {
                ProgressView().controlSize(.small)
            } else if confirming {
                Button("Quit \(a.name)") { watch.quit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { confirming = false }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
            } else {
                Button("Quit…") { confirming = true }.buttonStyle(PlainButton())
                Button("Resume") { watch.resume(a) }.buttonStyle(PlainButton())
                Button("Keep Paused") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
                    .accessibilityHint("You can resume it later from the menu bar")
            }
        } else if case .crash = item.kind {
            Button("See Details") { watch.dismiss(item.id); watch.openConsole() }.buttonStyle(PlainButton())
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        } else if case .privacy(let a) = item.kind {
            Button("Open Settings") { NSWorkspace.shared.open(a.uses.settings); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        } else if case .ask(let r) = item.kind {
            Button(r.verb == "pause" ? "Pause" : "Resume") { watch.answer(item.id, r, true) }.buttonStyle(PlainButton())
            Button("Don't Allow") { watch.answer(item.id, r, false) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        } else if case .capture = item.kind {
            Button("Not Now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button("Reset") { watch.resetCapture(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .update = item.kind {
            Button("Not Now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button("See What’s New") { NSWorkspace.shared.open(Updates.page); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .warning = item.kind {
            Button("Snooze for an Hour") { watch.snoozedUntil = Date().addingTimeInterval(3600); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        } else if case .good = item.kind, !watch.paused.isEmpty {
            Button("Not Yet") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button(watch.paused.count == 1 ? "Resume \(watch.paused[0].name)" : "Resume All") {
                watch.paused.forEach(watch.resume); watch.dismiss(item.id)
            }.buttonStyle(PlainButton(prominent: true))
        } else {
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        }
    }
}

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
    func focus() { if panel.isVisible { panel.makeKeyAndOrderFront(nil) } else { NSSound.beep() } }
    private func place() {
        guard let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: s.maxX - panel.frame.width, y: s.maxY - panel.frame.height))
        panel.invalidateShadow()
    }
}

