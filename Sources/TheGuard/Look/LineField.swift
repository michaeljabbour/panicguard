import SwiftUI
import TheGuardCore

/// One line to draw. `id` must stay the same from frame to frame, so felt and touch carry on.
struct LineSpec: Identifiable, Equatable {
    let id: String
    var from: CGPoint, to: CGPoint, width: Double, color: Color
    var swing = 0.0                       // Lines.swing(load:)
    var felt = false, feltAt = 0.88, feltColor = Color.clear, feltSize = CGSize(width: 28, height: 11)
    var bead = false, beadColor = Color.clear, beadRim = Color.clear     // the rim shows on a line of the bead's own colour
    var trend: [Double]?, height = 0.0    // 0 to 1 each. The line rises into this chart, `height` points tall
    var strands = 1                       // more than one twists into a cord
    var glides = false, start: CGFloat?   // moves to a new height instead of jumping. A new line sets out from `start`
    var like: Double?, behind = 0.0       // lines of one app move together
}

/// Remembers how each line is moving. Keep one per window in a `@State`.
final class LineModel {
    private var kernel = Lines(300), slots: [String: Int] = [:], free = Array((0..<300).reversed()), last: Date?
    private struct Ease { var felt = 0.0, rise = 0.0, swing = 0.0, lifting = false, y: Double?, chart: [Double]? }
    private var ease: [Int: Ease] = [:]
    private let began = Date()
    private(set) var settling = false, frames = 0
    private var buffer = [Float](repeating: 0, count: Lines.points)
    var resting: Bool { kernel.resting && !settling }

    func slot(_ id: String) -> Int { if let s = slots[id] { return s }; let s = free.popLast() ?? 0; slots[id] = s; return s }
    func pluck(_ id: String, at: Double, pull: Double = 6) { let s = slot(id); if (ease[s]?.felt ?? 0) < 0.5 { kernel.pluck(s, at: Float(at), pull: Float(pull)) } }
    /// A line the pointer can catch: where it runs, and how thick it is.
    struct Wire { let id: String, from, to: CGPoint, width: Double; init(_ id: String, _ a: CGPoint, _ b: CGPoint, _ w: Double) { self.id = id; from = a; to = b; width = w }; init(_ l: LineSpec) { self.init(l.id, l.from, l.to, l.width) } }
    /// A line that slipped off the pointer: how far along it was, how hard (0 to 1), and how thick it is.
    struct Slip { let id: String, at, force, width: Double }
    private var caught: [String: Double] = [:]
    var holding: Bool { !caught.isEmpty }
    /// The pointer moved from `a` to `b`. A line it crosses catches on it, stretches, and slips off at `reach`. That's when it rings.
    func drag(from a: CGPoint?, to b: CGPoint?, _ wires: [Wire], reach: Double = 6) -> [Slip] {
        guard let b else { for id in caught.keys { if let s = slots[id] { kernel.letGo(s) } }; caught = [:]; return [] }
        var out: [Slip] = []; let here = Set(wires.map(\.id))
        for id in caught.keys where !here.contains(id) { if let s = slots[id] { kernel.letGo(s) }; caught[id] = nil }
        for w in wires {
            let dx = w.to.x - w.from.x, dy = w.to.y - w.from.y, long = max(1, hypot(dx, dy)), was = caught[w.id]
            func side(_ q: CGPoint) -> Double { Double(((q.y - w.from.y) * dx - (q.x - w.from.x) * dy) / long) }
            func along(_ q: CGPoint) -> Double { Double(((q.x - w.from.x) * dx + (q.y - w.from.y) * dy) / (long * long)) }
            let n = side(b), n0 = a.map(side) ?? n, f = along(b)
            guard was != nil || (n0 < 0) != (n < 0) else { continue }
            let s = slot(w.id)
            guard f > 0.01, f < 0.99, (ease[s]?.felt ?? 0) < 0.5 else { if was != nil { kernel.letGo(s); caught[w.id] = nil }; continue }
            if abs(n) <= reach { caught[w.id] = n; kernel.hold(s, at: Float(f), pull: Float(n)); continue }
            let pull = n < 0 ? -reach : reach; caught[w.id] = nil; kernel.letGo(s)
            kernel.pluck(s, at: Float(f), pull: Float(pull * 0.9 - (was ?? 0)))        // what it was already stretched to is still in it
            out.append(Slip(id: w.id, at: f, force: min(1, 0.35 + abs(n - n0) / 45), width: w.width))
        }
        return out
    }
    /// Moves everything on to `now`. With `still`, every change is finished at once.
    func step(to now: Date, _ lines: [LineSpec], still: Bool) {
        let dt = min(0.1, max(0, now.timeIntervalSince(last ?? now))); last = now; frames += 1
        let here = Set(lines.map(\.id)); for (k, s) in slots where !here.contains(k) { slots[k] = nil; ease[s] = nil; kernel.still(s); free.append(s) }
        settling = false
        for l in lines {
            let s = slot(l.id), new = ease[s] == nil; var e = ease[s] ?? Ease()
            let want = (l.felt ? 1.0 : 0, l.trend == nil ? 0.0 : 1, l.felt ? 0 : l.swing)
            if new || still { e = Ease(felt: want.0, rise: new && !still ? 0 : want.1, swing: want.2) } else {
                if want.0 == 0, e.felt > 0.6 { e.lifting = true }
                e.felt += (want.0 - e.felt) * (1 - exp(-dt * 16)); e.rise += (want.1 - e.rise) * (1 - exp(-dt * 10)); e.swing += (want.2 - e.swing) * (1 - exp(-dt * (l.felt ? 9 : 4)))
                if e.lifting, e.felt < 0.45 { e.lifting = false; kernel.pluck(s, at: Float(l.feltAt), pull: 6) }
            }
            if l.felt { kernel.still(s) }
            if l.trend != nil { e.chart = l.trend } else if e.rise == 0 { e.chart = nil }       // kept while the line comes down
            if l.glides { let y = still ? l.from.y : e.y ?? l.start ?? l.from.y; e.y = abs(l.from.y - y) < 0.2 ? l.from.y : y + (l.from.y - y) * (1 - exp(-dt * 13)); if e.y != l.from.y { settling = true } }
            if abs(want.0 - e.felt) > 0.01 || abs(want.1 - e.rise) > 0.01 { settling = true } else { e.felt = want.0; e.rise = want.1 }
            ease[s] = e
        }
        if !still { kernel.step(Float(dt)) }
    }
    func felt(_ id: String) -> Double { slots[id].flatMap { ease[$0]?.felt } ?? 0 }
    /// The points of one line now. With `still` it is straight, or its chart.
    func points(_ l: LineSpec, at now: Date, still: Bool, strand: Int = 0) -> [CGPoint] {
        let s = slot(l.id), e = ease[s] ?? Ease(), t = now.timeIntervalSince(began), n = Lines.points
        kernel.offsets(s, Float(t) + Float(strand) * 0.7, swing: still ? 0 : Float(e.swing), like: l.like.map { Float($0) }, behind: Float(l.behind), &buffer)
        let dx = l.to.x - l.from.x, dy = l.to.y - l.from.y, len = max(1, hypot(dx, dy))
        let count = l.strands > 1 ? 97 : n, amp = l.strands > 1 ? 1.6 + l.width * 0.5 : 0
        let drift = l.glides ? (e.y ?? l.from.y) - l.from.y : 0
        let from = (x: Double(l.from.x), y: Double(l.from.y) + drift), across = Double(dx), down = Double(dy), long = Double(len), chart = e.rise > 0 ? l.trend ?? e.chart : nil
        var out: [CGPoint] = []; out.reserveCapacity(count)
        for i in 0..<count {
            let f = Double(i) / Double(count - 1); var o = Self.between(f, n) { Double(buffer[$0]) }
            if amp > 0 { let turn = f * long / 18, own = Double(strand) * 2 * Double.pi / Double(l.strands), ends = min(1.0, min(f, 1 - f) * 20); o += amp * sin(turn + own) * ends }
            if let v = chart, v.count > 1 { let h = Self.between(f, v.count) { v[$0] }; o = o * (1 - 0.7 * e.rise) - h * l.height * e.rise }
            let x = from.x + across * f - down / long * o, y = from.y + down * f + across / long * o
            out.append(CGPoint(x: x, y: y))
        }
        return out
    }
    /// The value a part of the way along, between the two nearest.
    private static func between(_ f: Double, _ n: Int, _ at: (Int) -> Double) -> Double {
        let x = f * Double(n - 1), a = min(n - 2, Int(x)), mix = x - Double(a)
        return at(a) * (1 - mix) + at(a + 1) * mix
    }
}

private struct Hushed: EnvironmentKey { static let defaultValue = false }
/// Set when TheGuard is leaving: every line goes still.
extension EnvironmentValues { var hushed: Bool { get { self[Hushed.self] } set { self[Hushed.self] = newValue } } }

/// All the lines in one Canvas. It asks for frames only while something should move and someone can see it.
struct LineField: View {
    let lines: [LineSpec]
    let model: LineModel
    var visible = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("movement") private var movement = true
    @Environment(\.hushed) private var hushed
    @ObservedObject private var lit = Lit.shared
    @State private var awake = 0          // raised by a touch, so a resting field starts drawing again
    private struct Look: Hashable { let width: Double, color: Color }

    var body: some View {
        // "When touched" holds the lines still until someone points at them. Reduce Motion holds them always, and so does leaving.
        let still = reduce, movement = movement && !hushed, lines = movement ? self.lines : self.lines.map { var l = $0; l.swing = 0; if hushed { l.bead = false }; return l }
        // A touched line moves fast enough to need twice the frames, for the few seconds it rings.
        let pace: Double = awake > 0 && self.lines.count < 60 ? 0.0166 : 0.0333
        let moving: Bool = visible && lit.on && !still && (awake > 0 || movement && lines.contains { $0.swing > 0.2 && !$0.felt || $0.bead })
        TimelineView(.animation(minimumInterval: pace, paused: !moving)) { frame in
            Canvas(opaque: false, rendersAsynchronously: false) { c, _ in
                let now = still || !moving ? Date() : frame.date
                model.step(to: now, lines, still: still || !moving)
                // Lines that look the same share one path, so 256 lines take two or three strokes instead of 256.
                var paths: [Look: Path] = [:]
                for l in lines { for s in 0..<max(1, l.strands) { paths[Look(width: l.width, color: l.color), default: Path()].addLines(model.points(l, at: now, still: still, strand: s)) } }
                for (k, p) in paths { c.stroke(p, with: .color(k.color), style: StrokeStyle(lineWidth: k.width, lineCap: .round, lineJoin: .round)) }
                for l in lines {
                    if l.bead { let f = still || !movement ? 0.2 : 0.5 - 0.48 * cos(now.timeIntervalSinceReferenceDate * 0.35), p = model.points(l, at: now, still: still), q = p[min(p.count - 1, Int(f * Double(p.count - 1)))]; c.fill(Path(ellipseIn: CGRect(x: q.x - 6, y: q.y - 6, width: 12, height: 12)), with: .color(l.beadRim)); c.fill(Path(ellipseIn: CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8)), with: .color(l.beadColor)) }
                    let f = model.felt(l.id); if f > 0.02 {
                        let q = model.points(l, at: now, still: true), z = q[Int((l.feltAt * Double(q.count - 1)).rounded())], x = l.from.x + (l.to.x - l.from.x) * l.feltAt, y = z.y - (1 - f) * 16        // on the line, even when it's raised
                        c.opacity = min(1, f * 1.4); c.fill(Path(roundedRect: CGRect(x: x - l.feltSize.width / 2, y: y - l.feltSize.height / 2, width: l.feltSize.width, height: l.feltSize.height), cornerRadius: 2), with: .color(l.feltColor)); c.opacity = 1
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)        // the row beside each line already says it in words
        // A change of felt or height needs a moment of frames even when nothing swings.
        .onChange(of: lines.map { [$0.id, "\($0.felt)", "\($0.trend != nil)"] }) { _, _ in rouse(1.5) }
        .onChange(of: hushed) { _, _ in rouse(1) }
        .onChange(of: lines.map { $0.glides ? $0.from.y : 0 }) { _, _ in rouse(0.6) }
        .onReceive(NotificationCenter.default.publisher(for: Self.touched, object: model)) { _ in rouse(4.5) }
    }
    static let touched = Notification.Name("theguard.line.touched")
    /// Call this, not the model, when the pointer crosses a line.
    static func touch(_ m: LineModel, _ id: String, at: Double, pull: Double = 6) { m.pluck(id, at: at, pull: pull); NotificationCenter.default.post(name: touched, object: m) }
    /// The pointer moved over a field. Lines catch on it and slip off, and each one that slips can sound.
    @discardableResult static func drag(_ m: LineModel, from a: CGPoint?, to b: CGPoint?, _ wires: [LineModel.Wire], reach: Double = 6, sounds: Bool = true) -> [LineModel.Slip] {
        let had = m.holding, out = m.drag(from: a, to: b, wires, reach: reach)
        if had || m.holding || !out.isEmpty { NotificationCenter.default.post(name: touched, object: m, userInfo: ["slips": out.count]) }
        if sounds { LineSound.strum(out) }; return out
    }
    private func rouse(_ s: Double) { guard !reduce else { return }; awake += 1; DispatchQueue.main.asyncAfter(deadline: .now() + s) { awake = max(0, awake - 1) } }
}
