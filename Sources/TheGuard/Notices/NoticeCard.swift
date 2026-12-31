import AppKit
import SwiftUI
import TheGuardCore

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

/// The one that is open. Escape gives its safe answer.

struct AlertCard: View {
    @ObservedObject var watch: Watch
    let item: AlertItem
    var opaque = false                    // a picture: no clocks
    @State var confirming = false
    @State private var ready = false
    @State private var lines = LineModel()
    @State private var lively = true
    @Environment(\.accessibilityReduceMotion) private var still

    private var app: PausedApp? { switch item.kind { case .paused(let a), .agentPaused(let a): return a; default: return nil } }
    private var leaving: PausedApp? { if case .quit(let a) = item.kind { return a }; return nil }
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
                .accessibilityElement(children: .combine).accessibilityActions { ForEach(Offers.alert(watch, item).reversed()) { a in Button(a.title) { a.run() } } }
            }.padding(.horizontal, 20).padding(.top, 18)
            CardLine(item: item, model: lines, clock: watch.clock, moving: lively && !opaque).frame(height: 42)
            HStack(spacing: 8) {
                Quiet(text: watch.demo ? "Example" : !item.fades ? "\u{2303}\u{2325}\u{2318}G" : "", size: 11.5).help("Moves the keyboard to this card").accessibilityHidden(true)
                Spacer(minLength: 0); buttons.allowsHitTesting(ready || opaque)
            }.padding(.leading, 20).padding(.trailing, 16).padding(.bottom, 16)
        }
        .frame(width: 390).finished(critical: item.urgent).clipShape(RoundedRectangle(cornerRadius: 14))
        .offers { Offers.alert(watch, item) }
        .onAppear { if item.confirming { confirming = true } }
        .task { try? await Task.sleep(for: .milliseconds(350)); ready = true }         // a click meant for the card before it, or for what was under it, does nothing
        .task(id: item.at) { lively = true; try? await Task.sleep(for: .seconds(item.fades ? 60 : 12)); if !Task.isCancelled { lively = false } }      // a card left open shouldn't go on drawing
        .animation(still ? nil : .snappy(duration: 0.2), value: confirming)
    }

    @ViewBuilder private var buttons: some View {
        if let a = leaving {
            if watch.stubborn.contains(a.id) { ok }
            else if watch.quitting.contains(a.id) { ProgressView().controlSize(.small) }
            else {
                Button("Quit \(a.name)") { watch.quitPolitely(item.id, a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
            }
        } else if let a = app {
            if watch.stubborn.contains(a.id) {
                Button("Force quit") { watch.forceQuit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Leave it open") { watch.quitting.remove(a.id); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
            } else if watch.quitting.contains(a.id) {
                ProgressView().controlSize(.small)
            } else if confirming {
                Button("Quit \(a.name)") { watch.quit(a) }.buttonStyle(PlainButton(danger: true))
                Button("Cancel") { confirming = false }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
            } else {
                Button("Quit it\u{2026}") { confirming = true }.buttonStyle(PlainButton())
                Button("Resume") { watch.resume(a) }.buttonStyle(PlainButton())
                Button("Keep paused") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
                    .accessibilityHint("You can resume it later from the menu bar")
            }
        } else if case .crash = item.kind {
            Button("See what happened") { watch.dismiss(item.id); watch.openReports() }.buttonStyle(PlainButton())
            ok
        } else if case .privacy(let a) = item.kind {
            Button("Check access") { NSWorkspace.shared.open(a.uses.settings); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            ok
        } else if case .ask(let r) = item.kind {
            Button(r.verb == "pause" ? "Pause" : "Resume") { watch.answer(item.id, r, true) }.buttonStyle(PlainButton())
            Button("Don\u{2019}t allow") { watch.answer(item.id, r, false) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
        } else if case .report(let code) = item.kind {
            Button("Read it") { watch.dismiss(item.id); watch.feedback.read(code) }.buttonStyle(PlainButton())
            Button("Don\u{2019}t send") { watch.dismiss(item.id); watch.feedback.decline(code) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction)
        } else if case .reply = item.kind {
            Button("See the reply") { watch.dismiss(item.id); watch.feedback.showYours() }.buttonStyle(PlainButton())
            ok
        } else if case .filling(let app?) = item.kind {
            Button("Pause it") { watch.pause(filling: app, item.id) }.buttonStyle(PlainButton()).accessibilityLabel("Pause \(app)")
            ok
        } else if case .capture = item.kind {
            Button("Not now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).keyboardShortcut(.cancelAction)
            Button("Reset") { watch.resetCapture(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .updated = item.kind {
            Button("See what\u{2019}s new") { NSWorkspace.shared.open(Updates.page); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            ok
        } else if case .update = item.kind {
            Button("Not now") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).keyboardShortcut(.cancelAction)
            Button("Install and restart") { watch.installUpdate(); watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true))
        } else if case .warning = item.kind {
            Button("Snooze for an hour") { watch.snooze(true); watch.dismiss(item.id) }.buttonStyle(PlainButton())
            ok
        } else if case .safe = item.kind, !watch.paused.isEmpty {
            if watch.paused.count == 1 { Button("Quit it\u{2026}") { let a = watch.paused[0]; watch.dismiss(item.id); watch.ask(a) }.buttonStyle(PlainButton()) }        // the same choices as before memory was back
            Button("Keep paused") { watch.dismiss(item.id) }.buttonStyle(PlainButton()).keyboardShortcut(.cancelAction)
            Button(watch.paused.count == 1 ? "Resume" : "Resume all") {
                watch.paused.forEach(watch.resume); watch.dismiss(item.id)
            }.buttonStyle(PlainButton(prominent: true)).accessibilityLabel(watch.paused.count == 1 ? "Resume \(watch.paused[0].name)" : "Resume all")
        } else { ok }
    }
    private var ok: some View { Button("OK") { watch.dismiss(item.id) }.buttonStyle(PlainButton(prominent: true)).keyboardShortcut(.cancelAction) }
}
private struct Quiet: View {
    let text: String; var size = 13.5
    @Environment(\.palette) private var p
    var body: some View { Text(text).font(.system(size: size)).foregroundStyle(p.quiet).lineSpacing(2) }
}
/// The card's one line says what kind of news it is: held by felt, still running, watched, or broken by a crash. On news it also shows how long is left.
private struct CardLine: View {
    let item: AlertItem, model: LineModel
    @ObservedObject var clock: NoticeClock
    let moving: Bool
    @Environment(\.palette) private var p
    var body: some View { LineField(lines: specs, model: model, visible: moving) }
    private var specs: [LineSpec] {
        let end = item.fades && clock.running ? 20 + 350 * clock.left : 370
        func line(_ width: Double, _ swing: Double, _ color: Color, felt: Bool = false, bead: Color? = nil, id: String = "a", from: CGPoint = CGPoint(x: 20, y: 21), to: CGPoint? = nil) -> LineSpec {
            LineSpec(id: id, from: from, to: to ?? CGPoint(x: end, y: 21), width: width, color: color, swing: swing, felt: felt, feltAt: 0.86, feltColor: p.felt, feltSize: CGSize(width: 36, height: 15), bead: bead != nil, beadColor: bead ?? .clear)
        }
        switch item.kind {
        case .paused: return [line(7, 3.6, p.veryHeavy, felt: true)]
        case .critical: return [line(9, 5, p.veryHeavy)]
        case .filling: return [line(5, 4.4, p.heavy)]
        case .warning: return [line(2, 5, p.heavy)]
        case .safe: return [line(5, 2.4, p.strong, felt: true)]
        case .good: return [line(4, 2.6, p.strong)]
        case .agentPaused: return [line(4, 2.6, p.strong, felt: true)]
        case .ask: return [line(4, 2.6, p.strong)]
        case .quit: return [line(5, 0, p.strong)]
        case .privacy: return [line(1.6, 1.4, p.strong, bead: p.ink)]
        case .capture: return [line(1.6, 1.4, p.strong, bead: p.heavy)]
        case .crash: return [line(1.6, 0.3, p.strong, to: CGPoint(x: 236, y: 21)), line(1.6, 0.3, p.strong, id: "b", from: CGPoint(x: 270, y: 29), to: CGPoint(x: 370, y: 21))]
        case .report: return [line(1.6, 1.6, p.strong)]
        case .reply: return [line(1.6, 0.8, p.strong)]
        case .update, .updated: return [line(1.2, 0.8, p.strong)]
        }
    }
}
