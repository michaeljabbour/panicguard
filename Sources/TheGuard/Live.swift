import AppKit
import SwiftUI
import TheGuardCore

/// Activity Monitor, for everyone else: what's filling the Mac, how hard it's working, and who is watching.
struct LiveView: View {
    @ObservedObject var watch: Watch
    @Environment(\.accessibilityReduceMotion) private var still
    private let tints: [Color] = [.blue, .purple, .pink, .orange, .yellow, .mint, .cyan]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) { ForEach([Sense.camera, .microphone, .screen, .keyboard], id: \.self) { lamp($0) } }
            memory
            HStack(spacing: 16) { flow("CPU", .teal) { $0.cpu }; flow("GPU", .indigo) { $0.gpu } }
            HStack {
                Spacer()
                Button("Open Activity Monitor") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) }
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Seen { watch.liveOpen = $0 })
    }

    private func lamp(_ s: Sense) -> some View {
        let who = watch.access.filter { $0.uses == s }, on = !who.isEmpty
        return HStack(spacing: 10) {
            Image(systemName: s.symbol).font(.system(size: 15)).foregroundStyle(on ? s.color : .secondary).frame(width: 24).modifier(Breathe(on: on && s != .keyboard))
            VStack(alignment: .leading, spacing: 1) {
                Text(s == .keyboard ? "Keyboard and mouse" : s.rawValue.capitalized).font(.system(size: 13, weight: .medium))
                Text(on ? who.map(\.app).joined(separator: ", ") : s != .keyboard && !watch.privacyWorks ? "Can't tell on this account" : watch.today.users(s).first.map { "\($0.app), \(when($0.when))" } ?? (s == .keyboard ? "Nobody" : "Not used today")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(12).frame(maxWidth: .infinity).background((on ? s.color : .primary).opacity(on ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .animation(still ? nil : .easeInOut(duration: 0.4), value: on).accessibilityElement(children: .combine)
    }

    /// One bar is all of the memory. Each piece is an app, at its true size.
    private var memory: some View {
        let used = 100 - watch.reading.freePercent, top = Array(watch.apps.sorted { $0.memory_mb > $1.memory_mb }.prefix(5)), sum = top.reduce(0) { $0 + $1.memory_mb }
        // Compressed and swapped memory can add up to more than the Mac has, so the bar is as long as the larger of the two.
        let total = Double(max(1, watch.totalMB, sum)), other = max(0, Double(used) / 100 * total - Double(sum))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("What's filling memory").font(.system(size: 13, weight: .medium)); Spacer()
                Text("\(used)% of \(Words.size(UInt64(watch.totalMB) << 20))").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().modifier(Rolling())
            }
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { i, a in
                        let w = g.size.width * Double(a.memory_mb) / total
                        RoundedRectangle(cornerRadius: 5).fill(tints[i % tints.count].gradient).frame(width: max(2, w - 2))
                            .overlay { if w <= 40, w > 14 { Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }; if w > 40, let i = appIcon(a.bundlePath) { Image(nsImage: i).resizable().frame(width: 26, height: 26) } }.help("\(a.name), \(Words.size(UInt64(a.memory_mb) << 20))")
                    }
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.28)).frame(width: max(0, g.size.width * other / total - 2)).help("Everything else")
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }.frame(height: 54)
            HStack(spacing: 14) {
                ForEach(Array(top.enumerated()), id: \.element.id) { i, a in
                    HStack(spacing: 5) { Text("\(i + 1)").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white).frame(width: 14, height: 14).background(tints[i % tints.count], in: Circle()); Text(a.name).lineLimit(1); Text(Words.size(UInt64(a.memory_mb) << 20)).foregroundStyle(.secondary).monospacedDigit().fixedSize() }
                }
            }.font(.system(size: 11.5))
        }.animation(still ? nil : .spring(duration: 0.7), value: watch.apps).accessibilityElement(children: .combine)
    }

    /// The last minute, sliding left. It moves between readings so the eye can follow it.
    private func flow(_ n: String, _ c: Color, _ v: @escaping (Reading) -> Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(n).font(.system(size: 13, weight: .medium)); Spacer(); Text("\(Int(watch.recent.last.map(v) ?? 0))%").font(.system(size: 13, weight: .semibold)).monospacedDigit().modifier(Rolling()) }
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !watch.liveOpen || watch.recent.count < 2)) { t in
                Canvas { x, size in
                    let r = watch.recent; guard r.count > 1 else { return }
                    let now = still ? r.last!.time : min(t.date.addingTimeInterval(-1.2), r.last!.time.addingTimeInterval(1))
                    let pts = r.map { CGPoint(x: size.width * (1 - now.timeIntervalSince($0.time) / 60), y: size.height * (1 - min(100, v($0)) / 100 * 0.92) - 2) }
                    var line = Path(); line.move(to: pts[0])
                    for i in 1..<pts.count {      // Catmull-Rom, so the slope carries through each reading
                        let a = pts[i - 1], b = pts[i], z = pts[max(0, i - 2)], d = pts[min(pts.count - 1, i + 1)]
                        line.addCurve(to: b, control1: .init(x: a.x + (b.x - z.x) / 6, y: a.y + (b.y - z.y) / 6), control2: .init(x: b.x - (d.x - a.x) / 6, y: b.y - (d.y - a.y) / 6))
                    }
                    var fill = line; fill.addLine(to: .init(x: pts.last!.x, y: size.height)); fill.addLine(to: .init(x: pts[0].x, y: size.height)); fill.closeSubpath()
                    x.fill(fill, with: .linearGradient(Gradient(colors: [c.opacity(0.35), c.opacity(0.03)]), startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
                    x.stroke(line, with: .color(c), style: .init(lineWidth: 2, lineCap: .round))
                    x.fill(Path(ellipseIn: CGRect(x: min(size.width - 4, pts.last!.x) - 3.5, y: pts.last!.y - 3.5, width: 7, height: 7)), with: .color(c))
                }
            }.frame(minHeight: 90).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)).clipShape(RoundedRectangle(cornerRadius: 10))
        }.accessibilityElement(children: .ignore).accessibilityLabel(n).accessibilityValue("\(Int(watch.recent.last.map(v) ?? 0)) percent")
    }
}

/// A slow, soft pulse for something that is happening right now. Still when Reduce Motion is on. The system draws it, so it costs us nothing.
struct Breathe: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View { content.symbolEffect(.pulse, options: .repeating, isActive: on && !still) }
}

/// Digits roll to their new value, unless Reduce Motion is on.
struct Rolling: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View { if still { content } else { content.contentTransition(.numericText()) } }
}

struct Ring: View {
    let name: String, symbol: String, value: Double, word: String, rag: Rag, tip: String
    var picked = false
    var pick: (() -> Void)?
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { pick?() } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.13), lineWidth: 3)
                    Circle().trim(from: 0, to: max(0.02, min(1, value))).stroke(rag.color, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(rag == .green ? Color.secondary : rag.color)
                }.frame(width: 25, height: 25)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text(word).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                        if rag != .green { Image(systemName: rag.symbol).font(.system(size: 6.5)).foregroundStyle(rag.color) }
                    }
                    Text(name).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }.padding(.horizontal, 4).padding(.vertical, 4).contentShape(Rectangle())
            .background(Color.primary.opacity(picked ? 0.11 : over && pick != nil ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { over = $0 }.help(tip)
        .animation(still ? nil : .easeOut(duration: 0.3), value: (value * 20).rounded())      // only for a change worth seeing
        .accessibilityLabel(name).accessibilityValue(word + (rag == .green ? "" : ", needs attention")).accessibilityHint(pick == nil ? "" : "Ranks apps by \(name)").accessibilityAddTraits(picked ? .isSelected : [])
    }
}
