import AppKit
import SwiftUI
import TheGuardCore

/// Decides how TheGuard goes. Whatever happens, `Watch.stop` lets go of every held app on the way out.
@MainActor final class Leaving: ObservableObject {
    @Published private(set) var goodbye = false
    private var told = false, answered = false, off = Date.distantPast, watching: Any?
    init() { watching = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.off = Date() } } }

    /// For pictures.
    func wave() { goodbye = true }
    /// Nobody can be asked: a signal, or anything else that won't wait.
    func now() { told = true; NSApp.terminate(nil) }
    /// The person said yes.
    func yes() { answered = true; NSApp.terminate(nil) }

    /// Never answers "later": that would make a logout wait for it. The question is shown after saying no, and Quit asks again to go.
    func reply(held: Int, menuOpen: Bool, ask: @escaping () -> Void) -> NSApplication.TerminateReply {
        let e = NSAppleEventManager.shared().currentAppleEvent, sent = e?.eventClass == AEEventClass(kCoreEventClass) && e?.eventID == AEEventID(kAEQuitApplication)      // how macOS and other programs ask
        let person = !told && !sent && Date().timeIntervalSince(off) > 120
        switch Leave.how(held: held, person: person, answered: answered, menuOpen: menuOpen, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !Prefs.d.bool(forKey: "movement")) {
        case .go: return .terminateNow
        case .ask: Task { @MainActor in ask() }; return .terminateCancel
        case .farewell:
            guard !goodbye else { return .terminateNow }
            goodbye = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.yes() }; return .terminateCancel
        }
    }
}

/// Shown where the menu was, so the question is where the click was.
struct LeaveView: View {
    let held: [String]
    var stay: () -> Void = {}, quit: () -> Void = {}
    @Environment(\.palette) private var p
    var body: some View {
        let m = Words.leaving(held)
        VStack(alignment: .leading, spacing: 0) {
            Text(m.title).font(.system(size: 18, weight: .medium)).accessibilityAddTraits(.isHeader)
            Text(m.body).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
            HStack(spacing: 8) {
                Button(action: stay) { Text("Stay").frame(maxWidth: .infinity) }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.cancelAction)
                Button(action: quit) { Text("Quit").frame(maxWidth: .infinity) }.buttonStyle(PillButton())
            }.padding(.top, 16)
        }.padding(16).frame(width: 316, alignment: .leading)
    }
}

/// Around the menu: when TheGuard goes, its lines go still and it says goodbye.
struct Farewell<Menu: View>: View {
    @ObservedObject var leaving: Leaving
    var critical = false
    let menu: Menu
    var body: some View {
        menu.environment(\.hushed, leaving.goodbye).opacity(leaving.goodbye ? 0.4 : 1).disabled(leaving.goodbye)
            .overlay(alignment: .top) { if leaving.goodbye { Goodbye(critical: critical) } }.animation(.easeOut(duration: 0.2), value: leaving.goodbye)
    }
}
private struct Goodbye: View {
    let critical: Bool
    @AppStorage("finish") private var finish = "system"
    @Environment(\.colorScheme) private var scheme
    var body: some View { let p = Palette(Finish.pick(finish, dark: scheme == .dark, critical: critical)); Text("Goodbye").font(.system(size: 18, weight: .medium)).foregroundStyle(p.ink).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).background(p.ground) }
}

/// Tells of a new version with one card, once. Only the person can start installation.
@MainActor final class Newer {
    private let watch: Watch, store: UserDefaults, began: Date
    init(_ w: Watch, _ s: UserDefaults, began: Date = Date()) { watch = w; store = s; self.began = began }
    /// The first start after an update says which version this is now.
    func arrived(known: Bool) {
        let ran = store.string(forKey: "ranVersion"); if ran != Watch.version { store.set(Watch.version, forKey: "ranVersion") }
        guard NewVersion.updated(ran: ran, mine: Watch.version, known: known) else { return }
        watch.show(.updated, Words.updated(Watch.version), silent: true)
    }
    func look() {
        guard let v = watch.newer, v != store.string(forKey: "toldVersion") else { return }
        let quiet = watch.level == .calm && watch.alerts.isEmpty && watch.paused.isEmpty && (watch.snoozedUntil ?? .distantPast) < Date()
        guard NewVersion.tell(v, told: store.string(forKey: "toldVersion"), upFor: Date().timeIntervalSince(began), quiet: quiet) else { DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in self?.look() }; return }
        store.set(v, forKey: "toldVersion")
        watch.show(.update, Words.newer(v, mine: Watch.version), silent: true)      // this isn't worth a sound
    }
}
