import AppKit
import Combine
import TheGuardCore
import SwiftUI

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

/// The buttons on cards. The prominent one is always the safe choice.
struct PlainButton: ButtonStyle {
    var prominent = false, danger = false
    @Environment(\.isFocused) private var focused
    @Environment(\.palette) private var p
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: prominent ? .semibold : .medium)).lineLimit(1).padding(.horizontal, 14).frame(minWidth: 28).frame(height: 32)
            .foregroundStyle(prominent ? p.ground : danger ? p.veryHeavy : p.ink).background(prominent ? p.ink : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.edge, lineWidth: prominent ? 0 : 1))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(p.ink, lineWidth: focused ? 2 : 0).padding(-3))
            .opacity(c.isPressed ? 0.65 : 1).contentShape(Rectangle())
    }
}

// MARK: the alert

/// Escape gives the safe answer, on one card at a time.
struct Escape: ViewModifier { let on: Bool; func body(content: Content) -> some View { if on { content.keyboardShortcut(.cancelAction) } else { content } } }

struct AlertCard: View {
    @ObservedObject var watch: Watch
    let item: AlertItem
    var opaque = false                    // a picture: no clocks
    @State var confirming = false
    @State private var hovering = false
    @State private var left = 14.0
    @State private var lines = LineModel()
    @State private var lively = true
    @Environment(\.accessibilityReduceMotion) private var still

    /// "Safe to resume" is a question while something is still paused, so it stays.
    private var waiting: Bool { if case .good = item.kind { return !watch.paused.isEmpty }; return false }
    private var first: Bool { watch.alerts.first?.id == item.id }
    private var app: PausedApp? { if case .paused(let a) = item.kind { return a }; return nil }
    private var leaving: PausedApp? { if case .quit(let a) = item.kind { return a }; return nil }
    /// Only while the computer itself is in trouble.
    private var urgent: Bool { switch item.kind { case .paused, .critical: return true; default: return false } }
    private var text: (String, String) {
        if let a = leaving {
            return watch.stubborn.contains(a.id) ? ("\(a.name) hasn't quit yet", "It may be asking you to save. Look for its window.") : watch.quitting.contains(a.id) ? ("Quitting \(a.name)", "If it asks you to save, go ahead.") : (item.message.title, item.message.body)
        }
        guard let a = app else { return (item.message.title, item.message.body) }
        if watch.stubborn.contains(a.id) { return ("\(a.name) hasn't quit yet", "It may be asking you to save. Look for its window before you force it.") }
        if watch.quitting.contains(a.id) { return ("Quitting \(a.name)", "If it asks you to save, go ahead.") }
        if confirming {
            return ("Quit \(a.name)?", a.bundlePath != nil ? "It will wake up and get a chance to save your work." : "It will stop right away. Anything it hasn't saved will be lost.")
        }
        return (item.message.title, item.message.body)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                if let i = appIcon(item.iconPath) { Image(nsImage: i).resizable().frame(width: 32, height: 32).padding(.top, 2).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(text.0).font(.system(size: 16, weight: .medium))
                    Quiet(text: text.1)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine).accessibilityActions { ForEach(Offers.alert(watch).reversed()) { a in Button(a.title) { a.run() } } }
            }.padding(.horizontal, 20).padding(.top, 18)
            CardLine(item: item, model: lines, paused: !watch.paused.isEmpty, moving: lively && !opaque).frame(height: 42)
            HStack(spacing: 8) {
                Quiet(text: watch.demo ? "Example" : first && !item.fades ? "\u{2303}\u{2325}\u{2318}G" : "", size: 11.5).help("Moves the keyboard to this card").accessibilityHidden(true)
                Spacer(minLength: 0); buttons
            }.padding(.leading, 20).padding(.trailing, 16).padding(.bottom, 16)
        }
        .frame(width: 390).finished(critical: urgent).clipShape(RoundedRectangle(cornerRadius: 14))
        .offers { Offers.alert(watch) }
        .onAppear { if item.confirming { confirming = true } }
        .onHover { hovering = $0 }
        .task { try? await Task.sleep(for: .seconds(12)); lively = false }      // a card left open shouldn't go on drawing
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

    @ViewBuilder private var buttons: some View {
        if let a = leaving {
            if watch.stubborn.contains(a.id) { ok }
            else if watch.quitting.contains(a.id) { ProgressView().controlSize(.small) }
            else {
                Button("Quit \(a.name)") { watch.quitPolitely(item.id, a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
            }
        } else if let a = app {
            if watch.stubborn.contains(a.id) {
                Button("Force quit") { watch.forceQuit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Leave it open") { watch.quitting.remove(a.id); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
            } else if watch.quitting.contains(a.id) {
                ProgressView().controlSize(.small)
            } else if confirming {
                Button("Quit \(a.name)") { watch.quit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { confirming = false }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
            } else {
                Button("Quit it\u{2026}") { confirming = true }.buttonStyle(PlainButton())
                Button("Resume") { watch.resume(a) }.buttonStyle(PlainButton())
                Button("Keep paused") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
                    .accessibilityHint("You can resume it later from the menu bar")
            }
        } else if case .agentPaused(let a) = item.kind {
            Button("Resume") { watch.dismiss(item.id); watch.resume(a) }.buttonStyle(PlainButton())
            ok
        } else if case .crash = item.kind {
            Button("See details") { watch.dismiss(item.id); watch.openReports() }.buttonStyle(PlainButton())
            ok
        } else if case .privacy(let a) = item.kind {
            Button("Check access") { NSWorkspace.shared.open(a.uses.settings); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            ok
        } else if case .ask(let r) = item.kind {
            Button(r.verb == "pause" ? "Pause" : "Resume") { watch.answer(item.id, r, true) }.buttonStyle(PlainButton())
            Button("Don\u{2019}t allow") { watch.answer(item.id, r, false) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first))
        } else if case .capture = item.kind {
            Button("Not now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button("Reset") { watch.resetCapture(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .update = item.kind {
            Button("Not now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button("See what’s new") { NSWorkspace.shared.open(Updates.page); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .warning = item.kind {
            Button("Snooze for an hour") { watch.snooze(true); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            ok
        } else if case .good = item.kind, !watch.paused.isEmpty {
            Button("Not yet") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).modifier(Escape(on: first))
            Button(watch.paused.count == 1 ? "Resume" : "Resume all") {
                watch.paused.forEach(watch.resume); watch.dismiss(item.id)
            }.buttonStyle(PlainButton(prominent: true)).accessibilityLabel(watch.paused.count == 1 ? "Resume \(watch.paused[0].name)" : "Resume all")
        } else { ok }
    }
    private var ok: some View { Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).modifier(Escape(on: first)) }
}
private struct Quiet: View {
    let text: String; var size = 13.5
    @Environment(\.palette) private var p
    var body: some View { Text(text).font(.system(size: size)).foregroundStyle(p.quiet).lineSpacing(2) }
}
/// The card's one line says what kind of news it is: held by felt, still running, watched, or broken by a crash.
private struct CardLine: View {
    let item: AlertItem, model: LineModel, paused: Bool, moving: Bool
    @Environment(\.palette) private var p
    var body: some View { LineField(lines: specs, model: model, visible: moving) }
    private var specs: [LineSpec] {
        func l(_ w: Double, _ swing: Double, _ c: Color, felt: Bool = false, bead: Bool = false, _ a: Double = 20, _ b: Double = 370, drop: Double = 0) -> LineSpec {
            LineSpec(id: "\(a)", from: CGPoint(x: a, y: a > 20 ? 21 + drop : 21), to: CGPoint(x: b, y: a > 20 ? 21 : 21 + drop), width: w, color: c, swing: swing, felt: felt, feltAt: 0.86, feltColor: p.felt, feltSize: CGSize(width: 36, height: 15), bead: bead, beadColor: p.ink)
        }
        switch item.kind {
        case .paused: return [l(7, 3.6, p.veryHeavy, felt: true)]
        case .critical: return [l(7, 3.6, p.veryHeavy)]
        case .warning: return [l(5, 2.6, p.heavy)]
        case .good: return [l(5, 2.4, p.strong, felt: paused)]
        case .agentPaused: return [l(4, 2.6, p.strong, felt: true)]
        case .ask: return [l(4, 2.6, p.strong)]
        case .privacy, .capture: return [l(1.6, 1.4, p.strong, bead: true)]
        case .crash: return [l(1.6, 0, p.strong, 20, 180, drop: 9), l(1.6, 0, p.strong, 214, 370, drop: -9)]
        default: return [l(1.2, 0.8, p.strong)]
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
    var showing: Bool { panel.isVisible }
    func focus() { if panel.isVisible { panel.makeKeyAndOrderFront(nil) } else { NSSound.beep() } }
    private func place() {
        guard let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: s.maxX - panel.frame.width, y: s.maxY - panel.frame.height))
        panel.invalidateShadow()
    }
}

