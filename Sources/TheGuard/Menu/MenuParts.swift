import AppKit
import SwiftUI
import TheGuardCore

extension Rag {
    /// A different shape each, for anyone who can't tell the colours apart.
    var symbol: String { switch self { case .green: return "circle.fill"; case .amber: return "triangle.fill"; case .red: return "octagon.fill" } }
    var word: String { switch self { case .green: return "light"; case .amber: return "heavy"; case .red: return "very heavy" } }
}

enum Measure: Hashable, CaseIterable {
    case memory, cpu, gpu
    var title: String { switch self { case .memory: return "Memory"; case .cpu: return "CPU"; case .gpu: return "GPU" } }
    func of(_ a: AppLoad) -> Int { switch self { case .memory: return a.memory_mb; case .cpu: return a.cpu_percent; case .gpu: return a.gpu_percent } }
    func total(_ a: [AppLoad]) -> String { let n = a.reduce(0) { $0 + of($1) }; return self == .memory ? Words.size(UInt64(n) << 20) : "\(min(100, n))%" }
    func word(_ a: AppLoad) -> String { self == .memory ? Words.size(UInt64(a.memory_mb) << 20) : "\(of(a))%" }
}

/// The four senses, drawn with the same round line as everything else. On a 16-point square.
struct SenseMark: Shape {
    let sense: Sense
    func path(in r: CGRect) -> Path {
        var p = Path(); func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Double) { p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: c, height: c)) }
        func line(_ q: CGPoint...) { p.move(to: q[0]); q.dropFirst().forEach { p.addLine(to: $0) } }
        switch sense {
        case .camera: box(1.6, 4.3, 8.6, 7.4, 1); line(at(10.2, 7.2), at(14.2, 4.9), at(14.2, 11.1), at(10.2, 8.8))
        case .screen: box(1.6, 3, 12.8, 8.4, 1); line(at(5.8, 14), at(10.2, 14))
        case .keyboard: box(1.4, 4, 13.2, 8, 1); for x in [4.2, 6.8, 9.3, 11.8] { line(at(x, 6.8), at(x + 0.1, 6.8)) }; line(at(5.6, 9.4), at(10.4, 9.4))
        default: box(5.9, 1.8, 4.2, 7.8, 2.1); p.move(to: at(3.6, 7.3)); p.addArc(center: at(8, 7.3), radius: 4.4, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true); line(at(8, 11.7), at(8, 14.2))
        }
        return p.applying(CGAffineTransform(scaleX: r.width / 16, y: r.height / 16).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)))
    }
}

/// A quiet button. It shows itself when pointed at.
struct SoftButton: ButtonStyle {
    var edge = false, full = false, height = 28.0, inset = 8.0
    @State private var over = false
    @Environment(\.palette) private var p
    func makeBody(configuration c: Configuration) -> some View {
        c.label.lineLimit(1).fixedSize(horizontal: !full, vertical: false).padding(.horizontal, inset).frame(minWidth: 28).frame(maxWidth: full ? .infinity : nil).frame(height: height)
            .background(p.ink.opacity(over ? p.finish.colors.wash : 0), in: RoundedRectangle(cornerRadius: 7))
            .overlay { if edge { RoundedRectangle(cornerRadius: 8).strokeBorder(p.edge) } }.opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// Shows what you point at beside the menu, level with it. It never lies on the menu, so it can't hide what you're reading.
struct Beside: NSViewRepresentable {
    let note: Note?, palette: Palette, from: () -> NSView?
    static let gap = 10.0
    /// On the left, or on the right when there's no room there. Always on the screen. Measured from the bottom, as macOS does.
    static func place(_ size: CGSize, menu: CGRect, row: CGRect, screen: CGRect) -> CGPoint {
        let left = menu.minX - gap - size.width, right = menu.maxX + gap
        return CGPoint(x: left >= screen.minX + 4 || right + size.width > screen.maxX - 4 ? left : right, y: min(max(row.maxY - size.height, screen.minY + 4), screen.maxY - size.height - 4))
    }
    final class V: NSView {
        private var card: NSPanel?
        override func viewWillMove(toWindow w: NSWindow?) { if w == nil { hide() } }
        func hide() { if let c = card { c.parent?.removeChildWindow(c); c.orderOut(nil) }; card = nil }
        func show(_ n: Note, _ p: Palette, _ row: NSView?) {
            guard let w = window, w.isVisible, let c = w.contentView, let row, row.window === w, let s = w.screen else { return hide() }
            let v = NSHostingView(rootView: NoteCard(note: n).fixedSize().environment(\.palette, p).foregroundStyle(p.ink).environment(\.colorScheme, p.finish.isDark ? .dark : .light)), size = v.fittingSize
            let k = card ?? { let k = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true); k.isOpaque = false; k.backgroundColor = .clear; k.hasShadow = true; k.ignoresMouseEvents = true; k.isReleasedWhenClosed = false; k.animationBehavior = .none; k.setAccessibilityElement(false); return k }()
            k.contentView = v
            k.setFrame(CGRect(origin: Beside.place(size, menu: w.convertToScreen(c.convert(c.bounds, to: nil)), row: w.convertToScreen(row.convert(row.bounds, to: nil)), screen: s.visibleFrame), size: size), display: true); k.invalidateShadow()
            if card == nil { card = k; w.addChildWindow(k, ordered: .above) }
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { let n = note, p = palette, f = from; DispatchQueue.main.async { if let n { v.show(n, p, f()) } else { v.hide() } } }
    static func dismantleNSView(_ v: V, coordinator: ()) { v.hide() }
}

/// What an open group lies on: a bar for its name, and a lighter field for its apps. Several open at once stay apart.
struct GroupTray: View {
    @Environment(\.palette) private var p
    var body: some View {
        RoundedRectangle(cornerRadius: 10).fill(p.wash)
            .overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10).fill(p.wash).frame(height: 34) }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.edge))
    }
}

struct NoteCard: View {
    let note: Note
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(note.lines, id: \.text) { l in HStack(spacing: 10) { Glimpse(note: l.sign).frame(width: 34, height: 14); Text(l.text).lineLimit(1) }.frame(height: 20) }
            Text(note.hint).font(.system(size: 12)).foregroundStyle(p.quiet).lineLimit(1).padding(.top, 3).frame(height: 21)
        }.font(.system(size: 12.5)).padding(.horizontal, 12).padding(.vertical, 9.5).frame(maxWidth: .infinity, alignment: .leading)
            .background(p.card, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.edge)).allowsHitTesting(false).accessibilityHidden(true)      // VoiceOver already heard it from the row
    }
}

/// A small drawing of what a line can look like, for the key and the notes.
struct Glimpse: View {
    enum Spot { case short, thick, wave, heavy, veryHeavy, felt, bead, twist }
    var spot: Spot?, note: Note.Sign?
    init(spot: Spot) { self.spot = spot }
    init(note: Note.Sign) { self.note = note }
    @Environment(\.palette) private var p
    var body: some View {
        Canvas { c, s in
            let m = s.height / 2
            func flat(_ y: Double, _ w: Double, _ k: Color, inset: Double = 1) { var q = Path(); q.move(to: .init(x: inset + w / 2, y: y)); q.addLine(to: .init(x: s.width - inset - w / 2, y: y)); c.stroke(q, with: .color(k), style: .init(lineWidth: w, lineCap: .round)) }
            func wave(_ a: Double, _ turns: Double, _ w: Double = 1.4, shift: Double = 0) { var q = Path(); for i in 0...48 { let f = Double(i) / 48, z = CGPoint(x: 1 + (s.width - 2) * f, y: m - a * sin(f * turns * 2 * .pi + shift)); if i == 0 { q.move(to: z) } else { q.addLine(to: z) } }; c.stroke(q, with: .color(p.ink), style: .init(lineWidth: w, lineCap: .round)) }
            func felt() { c.fill(Path(roundedRect: CGRect(x: s.width / 2 - 5, y: m - 5.5, width: 10, height: 11), cornerRadius: 2.5), with: .color(p.felt)) }
            func bead(_ r: Double) { c.fill(Path(ellipseIn: CGRect(x: s.width / 2 - r, y: m - r, width: 2 * r, height: 2 * r)), with: .color(p.ink)) }
            switch spot {
            case .short: flat(2.5, 1, p.ink); flat(7, 4, p.ink)
            case .thick: flat(3, 1, p.ink); flat(11, 6, p.ink)
            case .wave: wave(m - 1.4, s.width > 40 ? 1.8 : 1.5, 1.3)
            case .heavy: flat(m, 4, p.heavy)
            case .veryHeavy: flat(m, 7, p.veryHeavy)
            case .felt: flat(m, 1.4, p.quiet); felt()
            case .bead: flat(m, 1.4, p.ink); bead(4)
            case .twist: wave(3, 1.6); wave(3, 1.6, shift: .pi)
            case nil: switch note {
                case .thick(let w): flat(m, w, p.ink)
                case .wave(let a): wave(a, 1.5)
                case .felt: flat(m, 1.4, p.quiet); felt()
                case .bead: flat(m, 1.2, p.ink); bead(3.5)
                default: flat(m, 1.4, p.ink) }
            }
        }.accessibilityHidden(true)
    }
}

struct KeyPage: View {
    static let all: [(Glimpse.Spot, String)] = [(.thick, "Thicker holds more memory"), (.wave, "Moving is working"), (.heavy, "Heavy"), (.veryHeavy, "Very heavy"), (.felt, "Felt means paused"), (.bead, "A bead is watching or listening"), (.twist, "A twist is several apps of one kind")]
    var body: some View { VStack(alignment: .leading, spacing: 9) { ForEach(Self.all, id: \.1) { x in HStack(spacing: 14) { Glimpse(spot: x.0).frame(width: 58, height: 16); Text(x.1).font(.system(size: 12.5)) }.accessibilityElement(children: .combine) } } }
}

/// An app's own icon, or a plain gear for things that have none.
struct AppPicture: View {
    let path: String?, size: Double
    var body: some View { Group { if let i = appIcon(path) { Image(nsImage: i).resizable() } else { Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(2).foregroundStyle(.secondary) } }.frame(width: size, height: size).accessibilityHidden(true) }
}

/// Gives the popover, arrow and all, the menu's own colour.
struct Ground: NSViewRepresentable {
    let color: NSColor, dark: Bool
    final class V: NSView {
        let sheet = NSView(); var color = NSColor.clear, dark = true
        override func viewDidMoveToWindow() { lay() }
        func lay() {
            guard let c = window?.contentView, let f = c.superview, "\(type(of: f))".contains("Popover") else { return }
            if sheet.superview !== f { sheet.wantsLayer = true; sheet.frame = f.bounds; sheet.autoresizingMask = [.width, .height]; f.addSubview(sheet, positioned: .below, relativeTo: c) }
            sheet.layer?.backgroundColor = color.cgColor; window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.color = color; v.dark = dark; v.lay() }
}

struct AITag: View { var body: some View { Text("AI").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1).background(Color.primary.opacity(0.13), in: Capsule()).fixedSize().accessibilityLabel("AI app") } }
