import AppKit
import SwiftUI
import TheGuardCore

// MARK: the right-click menu

enum ActionMenu {
    private final class Row: NSMenuItem {
        let go: @MainActor () -> Void
        init(_ a: PartAction, dark: Bool) {
            go = a.run; super.init(title: a.title, action: #selector(fire), keyEquivalent: ""); target = self; isEnabled = a.on; state = a.ticked ? .on : .off; toolTip = a.tip.isEmpty ? nil : a.tip; representedObject = a.deed.rawValue
            let p = NSMutableParagraphStyle(); p.tabStops = [NSTextTab(textAlignment: .right, location: 215)]
            let c = Finish.black.colors, l = Finish.stone.colors, t = NSMutableAttributedString(string: a.title, attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: p])
            if a.deed.quits, a.on { t.addAttribute(.foregroundColor, value: NSColor(Color(hex: dark ? c.veryHeavy : l.veryHeavy)), range: NSRange(location: 0, length: t.length)) }
            if !a.hint.isEmpty { t.append(NSAttributedString(string: "\t" + a.hint, attributes: [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])) }
            attributedTitle = t
        }
        required init(coder: NSCoder) { fatalError() }
        @objc func fire() { let g = go; MainActor.assumeIsolated { g() } }
    }
    private static let breaks: Set<Deed> = [.ask, .neverPause, .earlier, .snooze, .leave, .oneList, .monitor, .tellEveryTime]
    @MainActor static func make(_ l: [PartAction], dark: Bool, facts: Facts? = nil) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false; m.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if let facts {
            let i = NSMenuItem(), v = NSHostingView(rootView: FactsCard(facts: facts).environment(\.palette, Palette(dark ? .black : .stone)).environment(\.colorScheme, dark ? .dark : .light)); v.frame.size = v.fittingSize
            i.view = v; i.isEnabled = false; i.title = ([facts.title] + facts.lines.map(\.text)).joined(separator: ". "); m.addItem(i); m.addItem(.separator())
        }
        for (i, a) in l.enumerated() { if i > 0, breaks.contains(a.deed) { m.addItem(.separator()) }; m.addItem(Row(a, dark: dark)) }
        return m
    }
}

/// Lets every click through except a right-click, or a click with Control held.
struct RightClick: NSViewRepresentable {
    let dark: Bool, offer: () -> [PartAction]; var facts: () -> Facts? = { nil }; let made: (V) -> Void
    final class V: NSView {
        var offer: () -> [PartAction] = { [] }, facts: () -> Facts? = { nil }, dark = true
        /// Tests set this, so no menu has to appear and wait.
        static var instead: ((NSMenu) -> Void)?
        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent, e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control) else { return nil }
            return super.hitTest(p)
        }
        override func rightMouseDown(with e: NSEvent) { pop(convert(e.locationInWindow, from: nil)) }
        override func mouseDown(with e: NSEvent) { pop(convert(e.locationInWindow, from: nil)) }
        func pop(_ at: NSPoint? = nil) {
            let l = offer(); guard !l.isEmpty else { return }; let m = ActionMenu.make(l, dark: dark, facts: facts())
            if let i = V.instead { i(m) } else { m.popUp(positioning: nil, at: at ?? NSPoint(x: 40, y: bounds.midY), in: self) }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); updateNSView(v, context: context); made(v); return v }
    func updateNSView(_ v: V, context: Context) { v.offer = offer; v.facts = facts; v.dark = dark }
}
private struct Offered: ViewModifier {
    let offer: () -> [PartAction], facts: () -> Facts?, made: (RightClick.V) -> Void
    @Environment(\.palette) private var p
    // SwiftUI hands them to VoiceOver last first, so they're given to it backwards. --check-menu listens to what comes out.
    func body(content: Content) -> some View { content.overlay(RightClick(dark: p.finish.isDark, offer: offer, facts: facts, made: made)).accessibilityActions { ForEach(offer().filter(\.on).reversed()) { a in Button(a.title) { a.run() } } } }
}
extension View {
    /// A right-click, and the same things for VoiceOver.
    func offers(_ l: @escaping () -> [PartAction], facts: @escaping () -> Facts? = { nil }, made: @escaping (RightClick.V) -> Void = { _ in }) -> some View { modifier(Offered(offer: l, facts: facts, made: made)) }
}
