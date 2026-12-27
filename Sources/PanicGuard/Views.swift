import AppKit
import Combine
import PanicGuardCore
import SwiftUI

extension Level {
    var color: Color { switch self { case .calm: return .green; case .warning: return .orange; case .critical: return .red } }
    var symbol: String { switch self { case .calm: return "checkmark.shield.fill"; case .warning: return "exclamationmark.shield.fill"; case .critical: return "exclamationmark.octagon.fill" } }
}

@MainActor func appIcon(_ path: String?) -> NSImage? { path.map { NSWorkspace.shared.icon(forFile: $0) } }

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
    private var app: PausedApp? { if case .paused(let a) = item.kind { return a }; return nil }
    private var badge: (String, Color) {
        switch item.kind {
        case .paused: return ("pause.fill", .orange)
        case .critical: return ("exclamationmark", .red)
        case .warning: return ("exclamationmark", .orange)
        case .good: return ("checkmark", .green)
        case .crash: return ("arrow.counterclockwise", .indigo)
        case .capture: return ("record.circle", .orange)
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
                Spacer(minLength: 0); buttons
            }
        }
        .padding(18).frame(width: 390)
        .background { if opaque { RoundedRectangle(cornerRadius: 22).fill(Color(nsColor: .windowBackgroundColor)) } else { RoundedRectangle(cornerRadius: 22).fill(.regularMaterial) } }
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.primary.opacity(0.12)))
        .onAppear { if item.confirming { confirming = true } }
        .onHover { hovering = $0 }
        .task {      // only cards that fade need a clock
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
                Button("Leave It Open") { watch.quitting.remove(a.id); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
            } else if watch.quitting.contains(a.id) {
                ProgressView().controlSize(.small)
            } else if confirming {
                Button("Quit \(a.name)") { watch.quit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { confirming = false }.buttonStyle(PlainButton(prominent: true))
            } else {
                Button("Quit…") { confirming = true }.buttonStyle(PlainButton())
                Button("Resume") { watch.resume(a) }.buttonStyle(PlainButton())
                Button("Keep Paused") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
                    .accessibilityHint("You can resume it later from the menu bar")
            }
        } else if case .crash = item.kind {
            Button("See Details") { watch.dismiss(item.id); watch.openConsole() }.buttonStyle(PlainButton())
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .capture = item.kind {
            Button("Not Now") { watch.dismiss(item.id) }.buttonStyle(PlainButton())
            Button("Reset") { watch.resetCapture(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .warning = item.kind {
            Button("Snooze for an Hour") { watch.snoozedUntil = Date().addingTimeInterval(3600); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .good = item.kind, !watch.paused.isEmpty {
            Button("Not Yet") { watch.dismiss(item.id) }.buttonStyle(PlainButton())
            Button(watch.paused.count == 1 ? "Resume \(watch.paused[0].name)" : "Resume All") {
                watch.paused.forEach(watch.resume); watch.dismiss(item.id)
            }.buttonStyle(PlainButton(prominent: true))
        } else {
            Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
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

/// Floats above everything, on every desktop, and never takes the keyboard from what you are typing in.
@MainActor final class AlertPanel {
    private let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 422, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var watching: AnyCancellable?, sizing: Any?

    init(_ watch: Watch, invisible: Bool = false) {
        if invisible { panel.alphaValue = 0; panel.ignoresMouseEvents = true }     // tests shouldn't look like alarms
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.becomesKeyOnlyIfNeeded = true; panel.hidesOnDeactivate = false; panel.title = "PanicGuard"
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
    private func place() {
        guard let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: s.maxX - panel.frame.width, y: s.maxY - panel.frame.height))
        panel.invalidateShadow()
    }
}

// MARK: the menu bar panel

struct MenuPanel: View {
    @ObservedObject var watch: Watch
    var openSettings: () -> Void = {}
    var now = Date()

    var body: some View {
        let head = Words.headline(watch.level, paused: watch.paused.count)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: watch.paused.isEmpty ? watch.level.symbol : "pause.circle.fill").font(.system(size: 30))
                    .foregroundStyle(watch.paused.isEmpty ? watch.level.color : .orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(head.title).font(.system(size: 16, weight: .semibold))
                    Text(head.body).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            ForEach(watch.paused) { a in
                HStack(spacing: 8) {
                    row(a.bundlePath, a.name, Words.size(a.memory))
                    Button("Quit…") { watch.ask(a) }.buttonStyle(PlainButton())
                    Button("Resume") { watch.resume(a) }.buttonStyle(PlainButton(prominent: true))
                }
            }
            VStack(spacing: 10) {
                let r = watch.reading
                Vital(name: "Memory", symbol: "memorychip", value: Double(100 - r.freePercent) / 100, word: "\(100 - r.freePercent)% used",
                      level: r.pressure >= 4 || r.freePercent <= 6 ? .critical : r.pressure >= 2 || r.freePercent <= 15 ? .warning : .calm)
                Vital(name: "Processor", symbol: "cpu", value: r.cpu / 100, word: "\(Int(r.cpu))% busy", level: r.cpu >= 90 ? .warning : .calm)
                Vital(name: "Graphics", symbol: "display", value: r.gpu / 100, word: "\(Int(r.gpu))% busy", level: r.gpu >= 95 ? .warning : .calm)
                Vital(name: "Heat", symbol: "thermometer.medium", value: [0.2, 0.45, 0.75, 1][min(3, max(0, r.heat))], word: ["Normal", "Warm", "Hot", "Too hot"][min(3, max(0, r.heat))],
                      level: r.heat >= 3 ? .critical : r.heat == 2 ? .warning : .calm)
            }
            VStack(alignment: .leading, spacing: 9) {
                let byCPU = watch.reading.cpu >= 90 && watch.reading.freePercent > 25
                label(byCPU ? "Working hardest" : "Using the most memory")
                let top = watch.usage.sorted { byCPU ? $0.cpu > $1.cpu : $0.memory > $1.memory }.prefix(3)
                if top.isEmpty { Text("Looking…").font(.system(size: 12)).foregroundStyle(.secondary) }
                ForEach(Array(top), id: \.name) { u in row(u.bundlePath, u.name, byCPU ? Words.cores(u.cpu) : Words.size(u.memory)) }
            }
            if !watch.events.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    label("Recently")
                    ForEach(watch.events.prefix(3)) { e in
                        HStack(alignment: .firstTextBaseline) {
                            Text(e.text).lineLimit(1).truncationMode(.tail); Spacer(minLength: 8)
                            Text(e.date, format: Calendar.current.isDate(e.date, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.month().day()).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                        }.font(.system(size: 12))
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                if let s = watch.snoozedUntil, s > now {
                    Button("Unsnooze") { watch.snoozedUntil = nil }
                } else {
                    Button("Snooze") { watch.snoozedUntil = Date().addingTimeInterval(3600) }.help("No warnings for an hour. Emergencies still get through.")
                }
                Spacer()
                Button("Console") { watch.openConsole() }.help("Crash reports and history")
                Button("Settings") { openSettings() }
                Button("Quit") { NSApp.terminate(nil) }.help("Resumes anything that is paused")
            }.buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        }
        .padding(18).frame(width: 330)
        .onAppear { watch.popoverOpen = true }.onDisappear { watch.popoverOpen = false }
    }
    private func label(_ s: String) -> some View { Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader) }
    private func row(_ path: String?, _ name: String, _ value: String) -> some View {
        HStack(spacing: 9) {
            if let i = appIcon(path) { Image(nsImage: i).resizable().frame(width: 20, height: 20) } else { Image(systemName: "gearshape.fill").foregroundStyle(.secondary).frame(width: 20, height: 20) }
            Text(name).font(.system(size: 13)).lineLimit(1); Spacer(minLength: 8)
            Text(value).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
        }.accessibilityElement(children: .combine)
    }
}

struct Vital: View {
    let name, symbol: String; let value: Double; let word: String; let level: Level
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20)
            Text(name).font(.system(size: 13)).frame(width: 66, alignment: .leading)
            GeometryReader { g in
                Capsule().fill(Color.primary.opacity(0.1)).overlay(alignment: .leading) {
                    Capsule().fill(level == .calm ? Color.primary.opacity(0.45) : level.color).frame(width: max(6, g.size.width * min(1, max(0, value))))
                }
            }.frame(height: 6)
            HStack(spacing: 4) {
                if level != .calm { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(level.color) }
                Text(word).font(.system(size: 12)).monospacedDigit().lineLimit(1)
            }.frame(width: 78, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(word + (level == .calm ? "" : ", needs attention"))
    }
}
