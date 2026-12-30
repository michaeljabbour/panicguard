import AppKit
import SwiftUI
import TheGuardCore

extension Mark {
    /// Black on clear. The menu bar colours it, light or dark.
    func image(_ drawn: Double = 1) -> NSImage {
        let k = 1.1, s = NSSize(width: Mark.size.width * k, height: Mark.size.height * k)
        let m = NSImage(size: s, flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.scaleBy(x: k, y: k); draw(in: c, drawn: drawn, ink: .black, felt: .black); return true
        }
        m.isTemplate = true; m.accessibilityDescription = "TheGuard, " + says; return m
    }
}

extension BarSigns {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    /// The mark and its signs as one picture, so the menu bar colours all of it alike.
    func image(beside mark: NSImage) -> NSImage {
        guard !signs.isEmpty else { return mark }
        let look = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium), h = max(16, mark.size.height)
        let parts = signs.map { s in (NSImage(systemSymbolName: s.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look), NSAttributedString(string: s.text, attributes: [.font: Self.font, .foregroundColor: NSColor.black])) }
        let wide = parts.reduce(mark.size.width) { $0 + 6 + ($1.0?.size.width ?? 0) + 2 + ceil($1.1.size().width) }
        let m = NSImage(size: NSSize(width: wide, height: h), flipped: false) { _ in
            mark.draw(in: NSRect(x: 0, y: (h - mark.size.height) / 2, width: mark.size.width, height: mark.size.height)); var x = mark.size.width
            for (i, t) in parts { x += 6
                if let i { i.draw(in: NSRect(x: x, y: (h - i.size.height) / 2, width: i.size.width, height: i.size.height)); x += i.size.width }
                x += 2; let s = t.size(); t.draw(at: NSPoint(x: x, y: (h - s.height) / 2)); x += ceil(s.width) }
            return true
        }
        m.isTemplate = true; m.accessibilityDescription = mark.accessibilityDescription; return m
    }
}

/// Keeps the mark in the menu bar right. It draws itself once, when TheGuard starts, and then only changes when something does.
@MainActor final class MarkPainter {
    private weak var button: NSStatusBarButton?
    private var mark = Mark.well, signs = BarSigns(signs: []), began: Date?, timer: Timer?
    init(_ b: NSStatusBarButton?) {
        button = b; guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        began = Date(); let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.paint() } }; RunLoop.main.add(t, forMode: .common); timer = t
    }
    func show(_ s: BarSigns) { signs = s; button?.setAccessibilityValue(s.says); paint() }
    func show(_ m: Mark) { mark = m; button?.setAccessibilityLabel("TheGuard, " + m.says); paint() }
    private func paint() {
        let p = min(1, began.map { Date().timeIntervalSince($0) / 1.3 } ?? 1)
        if p >= 1 { timer?.invalidate(); timer = nil; began = nil }
        button?.image = signs.image(beside: mark.image(p))
    }
}

/// The mark as a picture, drawing itself once when it appears.
struct MarkView: View {
    var mark = Mark.well, draws = false
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var began = Date()
    @State private var done = false
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !draws || still || done || !Lit.shared.on)) { t in
            let f = draws && !still && !done ? t.date.timeIntervalSince(began) / 1.3 : 1
            GeometryReader { g in Image(nsImage: picture(g.size, min(1, max(0, f)))) }
        }.onAppear { began = Date() }.task { try? await Task.sleep(for: .seconds(1.5)); done = true }.accessibilityHidden(true)
    }
    private func picture(_ s: CGSize, _ f: Double) -> NSImage {
        let k = min(s.width / Mark.size.width, s.height / Mark.size.height), ink = NSColor(p.strong).cgColor, felt = NSColor(p.felt).cgColor, mark = mark
        return NSImage(size: s, flipped: true) { _ in guard let g = NSGraphicsContext.current?.cgContext else { return false }; g.scaleBy(x: k, y: k); mark.draw(in: g, drawn: f, ink: ink, felt: felt); return true }
    }
}

/// The app icon: three lines, the middle one held still by felt.
enum AppIcon {
    static func png(_ side: Int = 1024) -> Data? {
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let k = Double(side) / 1024 * 824 / 248, black = Finish.black.colors, tile = CGRect(x: 0, y: 0, width: 248, height: 248)
        func col(_ h: UInt32) -> CGColor { NSColor(Color(hex: h)).cgColor }
        c.translateBy(x: Double(side) * 100 / 1024, y: Double(side) * 924 / 1024); c.scaleBy(x: k, y: -k)
        c.addPath(RoundedRectangle(cornerRadius: 57, style: .continuous).path(in: tile).cgPath); c.clip(); c.setFillColor(col(black.ground)); c.fill(tile)
        c.setStrokeColor(col(black.strong))
        for (y, w) in [(68.0, 3.5), (184, 15)] { c.setLineWidth(w); c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: 248, y: y)); c.strokePath() }
        c.setLineWidth(7); c.move(to: CGPoint(x: -8, y: 131)); c.addLine(to: CGPoint(x: 0, y: 122))
        func curve(_ a: Double, _ b: Double, _ d: Double, _ e: Double, _ x: Double, _ y: Double) { c.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: d, y: e)) }
        curve(20, 100, 38, 100, 56, 122); curve(74, 144, 92, 144, 110, 122); curve(122, 108, 136, 112, 150, 122); c.addLine(to: CGPoint(x: 248, y: 122)); c.strokePath()
        for (r, n, h) in [(CGRect(x: 142, y: 97, width: 58, height: 50), 9.0, black.ground), (CGRect(x: 148, y: 103, width: 46, height: 38), 5, black.felt)] { c.addPath(CGPath(roundedRect: r, cornerWidth: n, cornerHeight: n, transform: nil)); c.setFillColor(col(h)); c.fillPath() }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
