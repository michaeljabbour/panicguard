import AppKit
import TheGuardCore

/// What TheGuard itself takes, through a day in a minute: at rest, with the menu, with the console, and after. An app about memory shouldn't need much.
/// `--check-memory`. Set THEGUARD_FOLDER to keep it away from your own records.
@MainActor enum MemoryCheck {
    /// The figure Activity Monitor shows, in MB.
    nonisolated static func now() -> Double {
        var r = rusage_info_v4(); let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return ok == 0 ? Double(r.ri_phys_footprint) / 1_048_576 : 0
    }
    private final class Peak: @unchecked Sendable {
        private let l = NSLock(); private var top = 0.0
        init() { let t = Thread { [weak self] in while let s = self { let n = MemoryCheck.now(); s.l.lock(); s.top = max(s.top, n); s.l.unlock(); usleep(10_000) } }; t.qualityOfService = .userInteractive; t.start() }
        func take() -> Double { l.lock(); defer { l.unlock() }; let t = top; top = 0; return t }
    }
    /// At rest, at the most, and what the last round may add, in MB.
    static let rest = 90.0, most = 130.0, growth = 15.0

    static func run(_ app: AppDelegate) async {
        setvbuf(stdout, nil, _IOLBF, 0); let peak = Peak(); var worst = 0.0
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func say(_ n: String) { let p = max(peak.take(), now()); worst = max(worst, p); print(n.padding(toLength: 34, withPad: " ", startingAt: 0) + String(format: "%6.0f MB, at most %.0f", now(), p)) }
        say("At launch"); await wait(8); say("After eight seconds")
        // Twice, because what is kept once is a cost, and what is kept each time is a leak. `-rounds 5` looks longer.
        var after: [Double] = []
        let rounds = max(2, UserDefaults.standard.integer(forKey: "rounds"))
        for round in 1...rounds {
            for i in 1...3 { app.toggleMenu(); await wait(1.5); say("Menu open, time \(i)"); app.toggleMenu(); await wait(1) }
            for t in [ConsoleModel.Tab.now, .computer, .agents, .bids, .history, .settings] { app.openConsole(t); await wait(1.5); say("Console, \(t)") }
            app.console?.close(); await wait(8.5); say("At rest, round \(round)"); after.append(now())
        }
        let grew = after[rounds - 1] - after[rounds - 2]; print(String(format: "The last round left %.0f MB more than the one before.", grew))
        let n = now(), ok = n <= rest && worst <= most && grew <= growth; print("\(ok ? "ok    " : "FAIL  ")memory: \(Int(n)) MB at rest, \(Int(worst)) at most. Allowed: \(Int(rest)) and \(Int(most))."); app.quietly(); exit(ok ? 0 : 1)
    }
}
