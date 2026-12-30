import AppKit
import SwiftUI
import TheGuardCore

// Everything a right-click offers, in one place. The same list makes the menu, the VoiceOver actions and the tests, so they can't drift apart.

struct PartAction: Identifiable {
    var id: Deed { deed }
    let deed: Deed
    var title: String, hint = "", tip = "", on = true, ticked = false
    let run: @MainActor () -> Void
    init(_ d: Deed, _ title: String? = nil, hint: String = "", tip: String = "", on: Bool = true, ticked: Bool = false, run: @escaping @MainActor () -> Void) { deed = d; self.title = title ?? d.title; self.hint = hint; self.tip = tip; self.on = on; self.ticked = ticked; self.run = run }
}

@MainActor enum Offers {
    /// Looked up when the menu opens, not for every row.
    static var agents = Agent.installed()
    static var agent: Agent? { let last = Prefs.d.string(forKey: "agent"); return agents.first { $0.name == last } ?? agents.first }
    static let sends = "Opens it in your terminal. App names, readings and crash reports leave your Mac if it uses an online model."

    /// For an app's line, its pause button, and its bundle in the console.
    static func app(_ a: AppLoad, _ w: Watch) -> [PartAction] {
        let kept = Prefs.protected.contains(a.name), ask = agent
        return [
            PartAction(.pause, Deed.pause(held: a.paused), hint: a.paused || a.can_pause ? "Space" : "Protected", tip: a.why_not ?? "", on: a.paused || a.can_pause) { w.toggle(a) },
            PartAction(.ask, Deed.ask(ask?.name), tip: ask == nil ? "No agent is installed." : sends, on: ask != nil) { if let ask { w.ask(ask, "What is the app named under 'about' doing on my Mac, and is it normal?", about: a.name) } },
            PartAction(.reveal, on: a.bundlePath != nil) { if let p = a.bundlePath, !w.demo { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } },
            PartAction(.neverPause, Deed.neverPause(kept: kept), on: kept || a.why_not == nil) { w.protect(a.name, !kept) },
            PartAction(.quit, Deed.quitIt, on: a.paused || a.canQuit) { w.askToQuit(a) },
        ]
    }
    static func mark(_ w: Watch, open: @escaping () -> Void, settings: @escaping () -> Void) -> [PartAction] {
        let quiet = (w.snoozedUntil ?? .distantPast) > Date()
        return [PartAction(.open, run: open), PartAction(.openConsole) { w.openConsole() }, PartAction(.earlier) { w.earlier = true }, PartAction(.feedback) { w.feedback.beginAtMenu() },
                PartAction(.snooze, quiet ? "Unsnooze" : "Snooze for an hour", tip: "Emergencies still get through.") { w.snooze(!quiet) },
                PartAction(.settings, "Settings\u{2026}", run: settings), PartAction(.leave, "Quit TheGuard") { NSApp.terminate(nil) }]
    }
    static func alert(_ w: Watch, _ a: AlertItem? = nil) -> [PartAction] {
        let quiet = (w.snoozedUntil ?? .distantPast) > Date()
        return [PartAction(.snoozeHour, quiet ? "Unsnooze" : nil, tip: "Emergencies still get through.") { w.snooze(!quiet) }, PartAction(.console) { w.openConsole() }, PartAction(.feedbackAbout) { w.feedback.begin(about: a) }]
    }
}

extension Watch {
    func snooze(_ on: Bool) { snoozedUntil = on ? Date().addingTimeInterval(3600) : nil }

    // MARK: quitting an app that isn't paused

    /// Shows a card that asks first. Nothing is sent to the app until someone says yes there.
    func askToQuit(_ a: AppLoad) {
        if let p = paused.first(where: { $0.name == a.name }) { return ask(p) }
        guard a.canQuit, !alerts.contains(where: { if case .quit(let p) = $0.kind { return p.name == a.name }; return false }) else { return }
        guard let r = demo && a.name != Self.standIn ? nil : NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == a.bundlePath }) else {
            if demo { put(AlertItem(kind: .quit(PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: 0, members: [:], memory: 0)), message: Words.quit(a.name), iconPath: a.bundlePath), front: true) } else { NSSound.beep() }
            return
        }
        let id = r.processIdentifier, p = PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: id, members: [id: Processes.startTime(id)], memory: UInt64(a.memory_mb) << 20)
        put(AlertItem(kind: .quit(p), message: Words.quit(a.name), iconPath: a.bundlePath), front: true)
    }
    /// The only app a rehearsal may really quit: one it started itself.
    static var standIn: String?
    /// Asks the app itself, the way its own menu does. It is never forced.
    func quitPolitely(_ card: UUID, _ a: PausedApp) {
        func alive() -> Bool { a.members[a.mainPid].map { $0 != 0 && Processes.startTime(a.mainPid) == $0 } ?? false }
        guard alive(), let r = NSRunningApplication(processIdentifier: a.mainPid) else { return dismiss(card) }
        quitting.insert(a.id); r.terminate(); note("You asked \(a.name) to quit")
        func look(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard self.alerts.contains(where: { $0.id == card }) else { self.quitting.remove(a.id); self.stubborn.remove(a.id); return }
                if !alive() { self.quitting.remove(a.id); self.stubborn.remove(a.id); self.dismiss(card) } else { if n >= 8 { self.stubborn.insert(a.id) }; look(n + 1) }
            }
        }
        look(0)
    }

    // MARK: being told every time

    func always(_ s: Sense) -> Bool { (Prefs.d.stringArray(forKey: "tellAlways") ?? []).contains(s.rawValue) }
    func tellAlways(_ s: Sense, _ on: Bool) { let l = Prefs.d.stringArray(forKey: "tellAlways") ?? []; Prefs.d.set(on ? l + [s.rawValue] : l.filter { $0 != s.rawValue }, forKey: "tellAlways"); objectWillChange.send() }

    /// Demos have nothing real to pause, but should look as if they do.
    func pretend(_ a: AppLoad) {
        guard let i = apps.firstIndex(where: { $0.name == a.name }), a.paused || a.can_pause else { return }
        apps[i].paused.toggle(); apps[i].can_pause = !apps[i].paused && apps[i].why_not == nil
        if apps[i].paused { var p = PausedApp(name: a.name, bundlePath: a.bundlePath, startedBy: nil, mainPid: 0, members: [:], memory: UInt64(a.memory_mb) << 20); p.askedBy = "You"; paused.append(p) } else { paused.removeAll { $0.name == a.name } }
    }
}

extension Words {
    /// What pointing at the mark says.
    static func mark(_ l: Level, paused: [PausedApp], _ a: [Access], needs: Int = 0) -> String {
        let h = headline(l, paused: paused.count, needs: needs), who = a.first { [.screen, .microphone, .camera].contains($0.uses) }
        return h.title + ". " + (paused.count == 1 && l != .critical ? "\(paused[0].name) is held until you resume it." : h.body) + (who.map { " \($0.app) is \(doing($0.uses))." } ?? "")
    }
    static func quit(_ n: String) -> Message { Message("Quit \(n)?", "It gets a chance to save your work first.") }
    static func agentPaused(_ who: String, _ app: String, reason: String) -> Message { Message("\(who) paused \(app)", (reason.isEmpty ? "It didn\u{2019}t say why." : "It says: \u{201C}\(reason)\u{201D}") + " Calls and downloads may drop until you resume it.") }
}
