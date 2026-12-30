import AppKit
import ServiceManagement
import SwiftUI
import TheGuardCore

/// Four short panels. Nothing is saved or switched on until Start.
@MainActor final class Welcome: ObservableObject {
    @Published var step = 0
    @Published var held = false
    @Published var connect = true
    @Published var registerMCP = true
    @Published var choices: FirstRun
    @Published var problem: String?
    private(set) var started = false
    private let store: UserDefaults, setLogin: (Bool) -> Bool
    var close: () -> Void = {}
    let had: Bool                         // was it opening at login already?

    /// `setLogin` asks macOS, and says whether it did as asked. Tests pass their own.
    init(_ store: UserDefaults, upgrading: Bool, login: Bool, setLogin: @escaping (Bool) -> Bool) {
        self.store = store; self.setLogin = setLogin; had = login
        choices = FirstRun(saved: FirstRun.keys.reduce(into: [:]) { $0[$1] = store.object(forKey: $1) }, upgrading: upgrading, login: login)
    }
    func next(dark: Bool) {
        guard step == 3 else { step += 1; held = false; return }
        guard !started else { return close() }
        for (k, v) in choices.writes(dark: dark) { store.set(v, forKey: k) }
        if connect && SessionSetup.available {
            store.set(true, forKey: "sessionHooks")
            SessionSetup.shared.apply(true)
        }
        store.set(true, forKey: "toolsOffered")
        if choices.share && registerMCP && MCPSetup.available { MCPSetup.shared.run(.withRule) }
        started = true
        if choices.login != had, !setLogin(choices.login) { choices.login = had; problem = "macOS didn’t allow that. Try System Settings > General > Login Items."; return }
        close()
    }
    static func macLogin(_ on: Bool) -> Bool { do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { return false }; return (SMAppService.mainApp.status == .enabled) == on }

    static func window(_ m: Welcome) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 316, height: 456), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Welcome to TheGuard"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false
        for b in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        let h = NSHostingView(rootView: WelcomeView(model: m).ignoresSafeArea().finished()); h.sizingOptions = []; w.contentView = h; w.setContentSize(NSSize(width: 316, height: 456)); w.center(); return w
    }
}

struct WelcomeView: View {
    @ObservedObject var model: Welcome
    var draws = true                      // off for pictures
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    @AppStorage("movement") private var movement = true
    @State private var lines = LineModel()
    @State private var last: CGPoint?
    @AccessibilityFocusState private var onTitle: Bool

    private var words: (String, String, String) { [
        ("TheGuard", "It watches over your Mac and stays out of your way.", "Show me"),
        ("Every line is an app", "Thicker holds more memory. Moving is working. Run your pointer across them.", "Next"),
        ("If one gets out of hand", "TheGuard lays felt on it, and it goes still. Its windows stay as they were, and you decide what happens next.", "Next"),
        ("It lives in your menu bar", "", model.started ? "Done" : "Start")][model.step] }
    private var specs: [LineSpec] {
        func l(_ i: Int, _ y: Double, _ w: Double, _ a: Double, _ c: Color? = nil) -> LineSpec { LineSpec(id: "\(model.step).\(i)", from: CGPoint(x: 24, y: y), to: CGPoint(x: 292, y: y), width: w, color: c ?? p.strong, swing: a) }
        switch model.step {
        case 0: return [l(2, 118, 2, 2.4)]
        case 1: return [l(0, 54, 1, 0.4, p.line), l(1, 84, 2, 2.6), l(2, 114, 1.4, 0.3), l(3, 144, 5, 1), l(4, 170, 1, 3.4)]
        case 2: var m = l(2, 114, 9, 8, model.held ? p.line : p.veryHeavy); m.felt = model.held; m.feltAt = 0.8; m.feltColor = p.felt; m.feltSize = CGSize(width: 46, height: 24); return [l(0, 54, 1, 0.3, p.line), m, l(4, 170, 1, 0.3, p.line)]
        default: return []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group { if model.step == 3 { MarkView(draws: draws).frame(width: 120, height: MCPSetup.available ? 36 : 84).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 14) } else { LineField(lines: specs, model: lines) } }
                .frame(width: 316, height: model.step == 3 ? (MCPSetup.available ? 52 : (SessionSetup.available ? 100 : 146)) : 196).overlay(Pointer { q in if let q { cross(q) } else { LineField.drag(lines, from: last, to: nil, []); last = nil } }.accessibilityHidden(true))
            VStack(alignment: .leading, spacing: 8) {
                Text(words.0).font(.system(size: 25)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.9).accessibilityAddTraits(.isHeader).accessibilityFocused($onTitle)
                if model.step < 3 { Text(words.1).font(.system(size: 14.5)).lineSpacing(3).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) } else { choices }
            }.padding(.horizontal, 24)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text("\(model.step + 1) of 4").font(.system(size: 13)).foregroundStyle(p.quiet); Spacer()
                if model.step == 2 { Button(model.held ? "Let go" : "Hold it") { model.held.toggle() }.buttonStyle(PillButton()) }
                Button(words.2) { model.next(dark: p.finish.isDark) }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
            }.padding(EdgeInsets(top: 0, leading: 24, bottom: 16, trailing: 16))
        }
        .frame(width: 316, height: 456)
        .onChange(of: model.step) { _, _ in onTitle = true; last = nil }
        // The third panel shows a line running wild for a moment, then the felt comes down. After that it's theirs to lift.
        .task(id: model.step) { guard model.step == 2 else { return }; if !still && movement { try? await Task.sleep(for: .seconds(1.4)) }; if !Task.isCancelled { model.held = true } }
    }
    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                Toggle("Open when I log in", isOn: $model.choices.login)
                Toggle("Follow my Mac’s light and dark", isOn: $model.choices.matches)
                Toggle("Pause the biggest app if memory runs out", isOn: $model.choices.autoPause)
                Toggle(model.choices.agents, isOn: $model.choices.share)
                if MCPSetup.available {
                    Toggle("Connect my AI tools, with a rule for Antigravity", isOn: Binding(
                        get: { model.choices.share && model.registerMCP }, set: { model.registerMCP = $0 }
                    )).disabled(!model.choices.share)
                }
                if SessionSetup.available {
                    Toggle("Add local activity hooks to Claude Code and Codex", isOn: $model.connect)
                }
            }.toggleStyle(Knob()).disabled(model.started)
            if let e = model.problem { Text(e).font(.system(size: 13)).foregroundStyle(p.heavy).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
        }
    }
    /// A line is touched when the pointer passes over it, whichever way it came.
    private func cross(_ q: CGPoint) {
        LineField.drag(lines, from: last, to: q, specs.filter { !$0.felt }.map { .init($0) }, sounds: false); last = q
    }
}

/// A switch in the finish's own colours. The knob's side says it, not only the colour.
struct Knob: ToggleStyle {
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 14) {
                c.label.font(.system(size: 14)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0)
                Capsule().fill(c.isOn ? p.ink : p.line).frame(width: 40, height: 24).overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(p.ground).frame(width: 18, height: 18).padding(3) }.animation(still ? nil : .easeOut(duration: 0.2), value: c.isOn)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label }.toggleStyle(.switch) }
    }
}

/// Where the pointer is, even while another app is in front, as it often is during first run.
struct Pointer: NSViewRepresentable {
    let at: (CGPoint?) -> Void
    final class V: NSView {
        var at: (CGPoint?) -> Void = { _ in }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }
        override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
        override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
        override func mouseMoved(with e: NSEvent) { at(convert(e.locationInWindow, from: nil)) }
        override func mouseExited(with e: NSEvent) { at(nil) }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.at = at; return v }
    func updateNSView(_ v: V, context: Context) { v.at = at }
}
