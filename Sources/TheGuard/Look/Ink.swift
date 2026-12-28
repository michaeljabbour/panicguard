import AppKit
import QuartzCore
import SwiftUI

// SwiftUI's Canvas sets up a drawing engine of about 200 MB the moment one appears, however small. Nothing here uses it.
// What stays still is made of shapes, and what moves is made of layers, which macOS draws outside the app.

/// Collects a drawing, with the words Canvas would use.
struct Pen {
    struct Tint { let color: Color; static func color(_ c: Color) -> Tint { Tint(color: c) } }
    struct Piece { let path: Path, color: Color, style: StrokeStyle? }
    private(set) var pieces: [Piece] = []
    mutating func stroke(_ p: Path, with t: Tint, style: StrokeStyle) { pieces.append(Piece(path: p, color: t.color, style: style)) }
    mutating func stroke(_ p: Path, with t: Tint, lineWidth: Double) { stroke(p, with: t, style: StrokeStyle(lineWidth: lineWidth)) }
    mutating func fill(_ p: Path, with t: Tint) { pieces.append(Piece(path: p, color: t.color, style: nil)) }
}

/// A drawing that changes now and then.
struct Sketch: View {
    let draw: (inout Pen, CGSize) -> Void
    init(_ draw: @escaping (inout Pen, CGSize) -> Void) { self.draw = draw }
    var body: some View {
        GeometryReader { g in
            let pieces: [Pen.Piece] = { var p = Pen(); draw(&p, g.size); return p.pieces }()
            ZStack(alignment: .topLeading) {
                ForEach(pieces.indices, id: \.self) { i in let x = pieces[i]
                    if let s = x.style { x.path.stroke(x.color, style: s) } else { x.path.fill(x.color) }
                }
            }
        }
    }
}

/// Lines in motion. Each look is one layer with one path, so a frame is only a few new paths.
final class LineLayers: NSView {
    private struct Look: Hashable { let width: Double, color: Color }
    private struct Shape { var path: CGPath, fill: CGColor? = nil, stroke: CGColor? = nil, width = 0.0, opacity = 1.0 }
    var lines: [LineSpec] = [], model: LineModel?, still = false, movement = true
    private var link: CADisplayLink?, pool: [CAShapeLayer] = [], inks: [Color: CGColor] = [:], shapes: [Shape] = []
    var pace: Double? { didSet { if pace != oldValue { run() } } }        // frames a second, or nil for none

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .never }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); run() }

    private func run() {
        link?.invalidate(); link = nil
        guard let pace, window != nil else { return }
        let fps = Float(min(pace, Double(window?.screen?.maximumFramesPerSecond ?? 60)))
        let l = displayLink(target: Beat(self), selector: #selector(Beat.tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: min(48, fps), maximum: fps, preferred: fps)
        l.add(to: .main, forMode: .common)
        link = l
    }
    /// A display link keeps its target, so it gets one that lets go.
    private final class Beat: NSObject {
        weak var v: LineLayers?; init(_ v: LineLayers) { self.v = v }
        @MainActor @objc func tick(_ l: CADisplayLink) { if let v { v.paint() } else { l.invalidate() } }
    }
    private func ink(_ c: Color) -> CGColor { if let i = inks[c] { return i }; if inks.count > 60 { inks = [:] }; let i = NSColor(c).cgColor; inks[c] = i; return i }

    func paint() {
        guard let model else { return }; let now = Date(), quiet = still || pace == nil
        model.step(to: now, lines, still: quiet)
        // Lines that look the same share one path, so 256 lines take two or three strokes instead of 256.
        var order: [Look] = [], paths: [Look: CGMutablePath] = [:], out: [Shape] = []
        for l in lines { let k = Look(width: l.width, color: l.color); let p = paths[k] ?? { let p = CGMutablePath(); paths[k] = p; order.append(k); return p }(); for s in 0..<max(1, l.strands) { p.addLines(between: model.points(l, at: now, still: still, strand: s)) } }
        for k in order { out.append(Shape(path: paths[k]!, stroke: ink(k.color), width: k.width)) }
        for l in lines {
            if l.bead {
                let f = still || !movement ? 0.2 : 0.5 - 0.48 * cos(now.timeIntervalSinceReferenceDate * 0.35), p = model.points(l, at: now, still: still), q = p[min(p.count - 1, Int(f * Double(p.count - 1)))]
                for (r, c) in [(6.0, l.beadRim), (4, l.beadColor)] where c != .clear { out.append(Shape(path: CGPath(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r), transform: nil), fill: ink(c))) }
            }
            let f = model.felt(l.id); if f > 0.02 {
                let q = model.points(l, at: now, still: true), z = q[Int((l.feltAt * Double(q.count - 1)).rounded())], x = l.from.x + (l.to.x - l.from.x) * l.feltAt, y = z.y - (1 - f) * 16        // on the line, even when it's raised
                out.append(Shape(path: CGPath(roundedRect: CGRect(x: x - l.feltSize.width / 2, y: y - l.feltSize.height / 2, width: l.feltSize.width, height: l.feltSize.height), cornerWidth: 2, cornerHeight: 2, transform: nil), fill: ink(l.feltColor), opacity: min(1, f * 1.4)))
            }
        }
        shapes = out; guard let layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        while pool.count < out.count { let s = CAShapeLayer(); s.lineCap = .round; s.lineJoin = .round; layer.addSublayer(s); pool.append(s) }
        while pool.count > out.count { pool.removeLast().removeFromSuperlayer() }
        let k = window?.backingScaleFactor ?? 2
        for (s, x) in zip(pool, out) { s.contentsScale = k; s.path = x.path; s.fillColor = x.fill; s.strokeColor = x.stroke; s.lineWidth = x.width; s.opacity = Float(x.opacity) }
    }
    /// For pictures, which don't see layers.
    override func draw(_ r: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }; c.setLineCap(.round); c.setLineJoin(.round)
        for x in shapes { c.saveGState(); c.setAlpha(x.opacity); c.addPath(x.path); if let f = x.fill { c.setFillColor(f); c.fillPath() } else if let s = x.stroke { c.setStrokeColor(s); c.setLineWidth(x.width); c.strokePath() }; c.restoreGState() }
    }
}
struct Lined: NSViewRepresentable {
    let lines: [LineSpec], model: LineModel, still: Bool, movement: Bool, pace: Double?
    func makeNSView(context: Context) -> LineLayers { LineLayers(frame: .zero) }
    func updateNSView(_ v: LineLayers, context: Context) {
        let first = v.model == nil, slow = v.pace != nil && pace == nil
        v.lines = lines; v.model = model; v.still = still; v.movement = movement; v.pace = pace
        if first || slow || pace == nil { v.paint() }        // otherwise the next frame does it
    }
}
