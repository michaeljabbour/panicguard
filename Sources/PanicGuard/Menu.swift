import AppKit
import PanicGuardCore
import SwiftUI

extension Rag {
    var color: Color { switch self { case .green: return .green; case .amber: return .orange; case .red: return .red } }
    /// A different shape each, for anyone who can't tell the colours apart.
    var symbol: String { switch self { case .green: return "circle.fill"; case .amber: return "triangle.fill"; case .red: return "octagon.fill" } }
    var word: String { switch self { case .green: return "light"; case .amber: return "heavy"; case .red: return "very heavy" } }
}
private func rag(_ l: Level) -> Rag { l == .calm ? .green : l == .warning ? .amber : .red }

struct RoundButton: ButtonStyle {
    var on = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 32)
            .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : .primary)
            .background(on ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.primary.opacity(over ? 0.18 : 0.1)), in: Circle())
            .opacity(c.isPressed ? 0.6 : 1).contentShape(Circle()).onHover { over = $0 }
    }
}

struct MenuPanel: View {
    @ObservedObject var watch: Watch
    var openSettings: () -> Void = {}
    var now = Date()
    @State private var more = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
            gauges.padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            list
            Divider()
            footer.padding(.horizontal, 16).padding(.vertical, 11)
        }
        .frame(width: 348)
        .animation(still ? nil : .snappy(duration: 0.2), value: watch.open)
        .onAppear { watch.popoverOpen = true }.onDisappear { watch.popoverOpen = false; watch.open = nil; more = false }
    }

    private var header: some View {
        let h = Words.headline(watch.level, paused: watch.paused.count), r = rag(watch.level)
        return HStack(spacing: 10) {
            Image(systemName: watch.paused.isEmpty ? watch.level.symbol : "pause.circle.fill").font(.system(size: 24)).foregroundStyle(watch.paused.isEmpty ? r.color : .orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(h.title).font(.system(size: 15, weight: .semibold))
                if watch.level != .calm || !watch.paused.isEmpty { Text(h.body).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.accessibilityElement(children: .combine)
        }
    }

    private var gauges: some View {
        let r = watch.reading, heat = min(3, max(0, r.heat))
        return HStack(spacing: 8) {
            Gauge(name: "Memory", value: Double(100 - r.freePercent) / 100, word: "\(100 - r.freePercent)%", rag: r.pressure >= 4 || r.freePercent <= 6 ? .red : r.pressure >= 2 || r.freePercent <= 15 ? .amber : .green)
            Gauge(name: "CPU", value: r.cpu / 100, word: "\(Int(r.cpu))%", rag: r.cpu >= 90 ? .amber : .green)
            Gauge(name: "GPU", value: r.gpu / 100, word: "\(Int(r.gpu))%", rag: r.gpu >= 95 ? .amber : .green)
            Gauge(name: "Heat", value: [0.15, 0.4, 0.75, 1][heat], word: ["OK", "Warm", "Hot", "Too hot"][heat], rag: heat == 3 ? .red : heat == 2 ? .amber : .green)
        }
    }

    private var list: some View {
        // Paused apps first: they are waiting for an answer.
        let sorted = watch.apps.filter(\.paused) + watch.apps.filter { !$0.paused }, shown = Array(sorted.prefix(more ? 14 : 5))
        return VStack(spacing: 0) {
            if shown.isEmpty { Text("Looking…").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80) }
            ForEach(shown) { a in
                AppRow(watch: watch, app: a)
                if a.id != shown.last?.id { Divider().padding(.leading, 60) }
            }
            if sorted.count > 5 {
                Button(more ? "Show Fewer" : "Show More") { more.toggle() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.vertical, 8).frame(maxWidth: .infinity)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Console") { watch.openConsole() }.help("Crash reports and history")
            if let s = watch.snoozedUntil, s > now { Button("Unsnooze") { watch.snoozedUntil = nil } }
            else { Button("Snooze") { watch.snoozedUntil = Date().addingTimeInterval(3600) }.help("No warnings for an hour. Emergencies still get through.") }
            Spacer()
            Button("Settings") { openSettings() }
            Button("Quit") { NSApp.terminate(nil) }.help("Resumes anything that is paused")
        }.buttonStyle(.plain).font(.system(size: 12, weight: .medium))
    }
}

struct Gauge: View {
    let name: String, value: Double, word: String, rag: Rag
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(word).font(.system(size: 14, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                if rag != .green { Image(systemName: rag.symbol).font(.system(size: 8)).foregroundStyle(rag.color) }
            }
            GeometryReader { g in
                Capsule().fill(Color.primary.opacity(0.12)).overlay(alignment: .leading) { Capsule().fill(rag.color).frame(width: max(4, g.size.width * min(1, max(0, value)))) }
            }.frame(height: 4)
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(word + (rag == .green ? "" : ", needs attention"))
    }
}

struct AppRow: View {
    @ObservedObject var watch: Watch
    let app: AppLoad
    private var isOpen: Bool { watch.open == app.name }
    private var line: String {
        if app.paused { return "Paused, holding \(Words.size(UInt64(app.memory_mb) << 20))" }
        var p = [Words.size(UInt64(app.memory_mb) << 20)]
        if app.cpu_percent > 0 { p.append("\(app.cpu_percent)% CPU") }
        if app.gpu_percent > 0 { p.append("\(app.gpu_percent)% GPU") }
        return p.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { watch.look(at: app) } label: {
                    HStack(spacing: 12) {
                        icon
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            HStack(spacing: 4) {
                                Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0))
                            }
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel("\(app.name), \(app.rag.word), \(line)").accessibilityHint(isOpen ? "Hides details" : "Shows details")
                if app.paused || app.can_pause {
                    Button { watch.toggle(app) } label: { Image(systemName: app.paused ? "play.fill" : "pause.fill") }.buttonStyle(RoundButton(on: app.paused))
                        .help(app.paused ? "Resume \(app.name)" : "Pause \(app.name). Nothing is lost.").accessibilityLabel((app.paused ? "Resume " : "Pause ") + app.name)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 32, height: 32).help(app.why_not ?? "").accessibilityLabel("Can't be paused")
                }
            }.padding(.horizontal, 16).padding(.vertical, 9)
            if isOpen { details.padding(.leading, 60).padding(.trailing, 16).padding(.bottom, 12) }
        }
    }

    private var icon: some View {
        Group { if let i = appIcon(app.bundlePath) { Image(nsImage: i).resizable() } else { Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(5).foregroundStyle(.secondary) } }
            .frame(width: 32, height: 32)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: app.paused ? "pause.circle.fill" : app.rag.symbol).font(.system(size: app.paused ? 13 : 9)).foregroundStyle(app.paused ? .orange : app.rag.color)
                    .padding(1.5).background(Color(nsColor: .windowBackgroundColor), in: Circle()).offset(x: 3, y: 3)
            }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(app.rag == .green ? "Light on your Mac." : app.memory_percent >= 25 ? "Using \(app.memory_percent)% of your Mac's memory." : "Working your Mac hard. This isn't dangerous.").font(.system(size: 12))
            if watch.trend.count > 2, let top = watch.trend.max(), top > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    Spark(values: watch.trend).frame(height: 28)
                    Text("Memory over the last hour, highest \(Words.size(UInt64(top) << 20))").font(.system(size: 11)).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            }
            ForEach(watch.appReports.prefix(2), id: \.title) { r in
                Text(r.title + (r.times > 1 ? " \(Words.times(r.times))" : "") + " this week").font(.system(size: 11.5)).foregroundStyle(r.matters ? .primary : .secondary)
            }
            if let w = app.why_not { Text(w).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let p = watch.paused.first(where: { $0.name == app.name }) {
                HStack { if let w = p.askedBy { Text("Paused by \(w == "You" ? "you" : w)").font(.system(size: 11.5)).foregroundStyle(.secondary) }; Spacer(); Button("Quit…") { watch.ask(p) }.buttonStyle(PlainButton()) }
            } else if app.can_pause { Button("Never Pause This App") { watch.protect(app.name, true) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)) }
            else if Prefs.protected.contains(app.name) { Button("Allow Pausing") { watch.protect(app.name, false) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Spark: View {
    let values: [Int]
    var body: some View {
        GeometryReader { g in
            let top = Double(max(1, values.max() ?? 1)), step = g.size.width / Double(max(1, values.count - 1))
            Path { p in for (i, v) in values.enumerated() { let q = CGPoint(x: Double(i) * step, y: g.size.height * (1 - Double(v) / top * 0.94)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }
                .stroke(Color.accentColor, style: .init(lineWidth: 1.5, lineJoin: .round))
        }
    }
}
