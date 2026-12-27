import AppKit
import TheGuardCore

/// How long the open news has left. It runs only while news is open, nobody is pointing at it, and someone could be looking.
@MainActor final class NoticeClock: ObservableObject {
    static let life = 14.0
    @Published private(set) var left = 1.0
    var held: () -> Bool = { false }, done: () -> Void = {}
    private var timer: Timer?
    var running: Bool { timer != nil }

    func start() {
        stop(); left = 1
        let step = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 1.0 / 15
        let t = Timer(timeInterval: step, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick(step) } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func stop() { timer?.invalidate(); timer = nil }
    func tick(_ s: Double) {
        guard running, !held() else { return }
        left = max(0, left - s / Self.life); if left <= 0 { stop(); done() }
    }
}

/// One notice is open. The rest wait under it as lines: emergencies first, then questions, then news, and the newest first in each.
extension Watch {
    var board: [AlertItem] {
        var b = alerts.sorted { $0.rank == $1.rank ? $0.at > $1.at : $0.rank < $1.rank }
        if let i = b.firstIndex(where: { $0.id == chosen }) { b.insert(b.remove(at: i), at: 0) }
        return b
    }

    /// Says it: on screen, in Earlier today, and with its sound. `saying` is the recorded line that is true of it. Most notices have none.
    func show(_ k: AlertItem.Kind, _ m: Message, icon: String? = nil, about: String? = nil, clip: Sound.Clip? = nil, saying: Sound.Line? = nil, silent: Bool = false) {
        let a = AlertItem(kind: k, message: m, iconPath: icon, about: about), old = alerts.first { $0.key == a.key }
        put(a); note(m.title)
        // The same thing again isn't worth a second sound, unless it got worse.
        guard !silent, a.urgent || old.map({ a.rank < $0.rank }) ?? true else { return }
        Sound.shared.play(clip ?? a.clip, saying: saying)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: m.title + ". " + m.body + (a.fades ? "" : " Press Control Option Command G to answer."),
            .priority: (a.urgent ? NSAccessibilityPriorityLevel.high : .medium).rawValue])
    }

    /// Puts it on the board, in the place of the last one about the same thing. `front` is for what the person asked for themselves.
    func put(_ a: AlertItem, front: Bool = false) {
        let open = board.first?.id, old = alerts.firstIndex { $0.key == a.key }, a = old.map { a.replacing(alerts[$0]) } ?? a
        if front { chosen = a.id; pinned = false }
        else if a.urgent { chosen = nil; pinned = false }                                    // nothing covers an emergency
        else if pointing, chosen == nil, let open { chosen = open; pinned = true }           // and nothing slides in under a pointer about to click
        var l = alerts; if let old { l[old] = a } else { l.append(a) }
        while l.count > 12, let i = l.firstIndex(where: { $0.rank == .news && $0.id != a.id }) { l.remove(at: i) }        // never a question
        alerts = l
        if a.expires { let id = a.id; DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in self?.dismiss(id) } }
    }
    /// How long an agent's request waits, whether it is open or not.
    static let patience = 120.0

    func dismiss(_ id: UUID) { alerts.removeAll { $0.id == id } }
    /// Someone clicked a waiting line.
    func bring(_ id: UUID) { chosen = id; pinned = false }
    func point(_ on: Bool) { guard on != pointing else { return }; pointing = on; if !on, pinned { pinned = false; chosen = nil } }

    /// Called whenever the board may have a new front.
    func settleBoard() {
        if let c = chosen, !alerts.contains(where: { $0.id == c }) { chosen = nil; pinned = false; return }        // this runs again
        let open = board.first; if open == nil { pointing = false }
        guard open?.id != front?.0 || open?.at != front?.1 else { return }
        front = open.map { ($0.id, $0.at) }
        guard let open, open.fades else { return clock.stop() }
        clock.held = { [weak self] in self.map { $0.pointing || !$0.lit() } ?? true }; clock.done = { [weak self] in self?.dismiss(open.id) }; clock.start()
    }

    /// What is no longer true, or no longer news, leaves by itself.
    func tidyBoard(_ r: Reading) {
        let eased = level == .calm && r.freePercent >= policy.limits.forecastBelow, old = r.time.addingTimeInterval(-3600)
        if alerts.contains(where: { eased && $0.key == AlertItem.memory || $0.fades && $0.at < old }) { alerts.removeAll { eased && $0.key == AlertItem.memory || $0.fades && $0.at < old } }
    }

    // MARK: earlier today

    var earlierToday: [Event] { let d = Calendar.current.startOfDay(for: Date()); return events.filter { $0.date >= d } }
}
