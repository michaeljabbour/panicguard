import AppKit
import TheGuardCore

/// The command line and agents read the Mac directly, so looking works even when the app isn't running.
struct DirectBackend: AgentBackend {
    static let folder = Place.folder
    let sensors = Sensors()
    func snapshot(_ limit: Int) -> Snapshot {
        _ = sensors.read(); Thread.sleep(forTimeInterval: 1); let r = sensors.read()
        let held = (try? Data(contentsOf: Self.folder.appendingPathComponent("paused.json"))).flatMap { try? JSONDecoder().decode([PausedApp].self, from: $0) } ?? []
        let all = Loads.list(Processes.snapshot(cpu: true), gpu: sensors.gpuShare, protected: Set(Prefs.protected), paused: held)
        var s = Snapshot(r, level: Policy(Prefs.limits).level(r), apps: all.filter(\.paused) + all.filter { !$0.paused }.prefix(limit))
        // Only the running app hears about this, so without it the answer is "unknown", never "nobody".
        if change("ping", "", "").status == "privacy", let d = try? Data(contentsOf: Self.folder.appendingPathComponent("access.json")) { s.privacy = try? JSONDecoder().decode([Access].self, from: d); s.privacy_today = (try? Data(contentsOf: Self.folder.appendingPathComponent("today.json"))).flatMap { try? JSONDecoder().decode(DayLog.self, from: $0) }?.items }
        if Prefs.agentsShare { let t = turn(.init(verb: "turns")); s.agents = t.turns; s.room_mb = t.room_mb; s.kept_free_mb = t.kept_free_mb }
        return s
    }
    func reports(_ days: Int) -> [ReportNote] { ReportNote.week(days) }
    func history(_ hours: Double) -> [Sample] { Recorder(folder: Self.folder).samples(since: Date().addingTimeInterval(-hours * 3600)) }
    func change(_ verb: String, _ app: String, _ reason: String) -> Reply { Line.send(Self.folder.appendingPathComponent("control.sock").path, verb, app, reason) }
    func turn(_ q: Line.Request) -> Reply { Line.send(Self.folder.appendingPathComponent("control.sock").path, q) }

    /// `--claim <mb> -- <command>`: waits for its turn, runs the command, keeps the claim alive and gives it back. For work that would keep an agent too busy to renew.
    func run(_ command: [String], _ q: Line.Request, missed: Int = 0) -> Int32 {
        func say(_ s: String) { FileHandle.standardError.write(Data(("TheGuard: " + s + "\n").utf8)) }
        var r = turn(q), wait = 0, warned: String?
        /// Once for each warning, not at every renewal.
        func warn(_ t: TurnReply?) { if let t, t.warning != warned { warned = t.warning; if let w = warned { say(w) } } }
        warn(r.turn); if missed > 0 { say(WorkFile.missed(missed)) }
        while let t = r.turn, ["wait", "stop"].contains(t.answer) {
            guard let id = t.claim else { say(t.message); return 75 }
            if wait % 60 == 0 { say(t.message + (t.about_seconds.map { " About \($0) seconds." } ?? "")) }
            sleep(5); wait += 5; var n = Line.Request(verb: "renew"); n.claim = id; r = turn(n); warn(r.turn)
            if r.turn?.answer == "stop", r.turn?.message.contains("has ended") == true { r = turn(q) }
        }
        if let warning = r.turn?.compatibility { say(warning) }
        if let advice = r.turn?.advice { say("Subscription · " + advice.status) }
        if r.turn?.answer == "defer" || r.turn?.answer == "too_big" { say(r.message); return 75 }
        if r.turn?.answer != "go" {
            guard ["not_running", "off"].contains(r.status) else { say(r.message); return 75 }
            say(r.message + " Starting anyway.")
        }        // nobody is taking turns, so there is nothing to wait for
        var pid: pid_t = 0; var args = command.map { strdup($0) } + [nil]; defer { args.forEach { free($0) } }
        guard posix_spawnp(&pid, command[0], nil, nil, &args, environ) == 0 else { say("couldn't start \(command[0])."); release(r.turn?.claim, "failed"); return 127 }
        let child = pid; var passed: [DispatchSourceSignal] = []
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s, SIG_IGN); let d = DispatchSource.makeSignalSource(signal: s, queue: .global()); d.setEventHandler { if s != SIGINT { kill(child, s) } }; d.resume(); passed.append(d) }      // Control-C reaches the command by itself
        var status: Int32 = 0, next = Date().addingTimeInterval(30), last = "go"
        while waitpid(pid, &status, WNOHANG) == 0 {
            usleep(200_000); guard Date() >= next, let id = r.turn?.claim else { continue }; next = Date().addingTimeInterval(30)
            var n = Line.Request(verb: "renew"); n.claim = id; if let t = turn(n).turn { warn(t); if t.answer != last, t.answer != "go" { say(t.message) }; last = t.answer }
        }
        withExtendedLifetime(passed) {}
        let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        release(r.turn?.claim, code == 0 ? "succeeded" : [130, 143, 129].contains(code) ? "cancelled" : "failed")
        return code
    }
    private func release(_ id: UInt32?, _ outcome: String) { guard let id else { return }; var q = Line.Request(verb: "release"); q.claim = id; q.outcome = outcome; _ = turn(q) }
}
