import AppKit
import ServiceManagement
import SwiftUI
import TheGuardCore

func status() {
    let s = Sensors(); _ = s.read(); Thread.sleep(forTimeInterval: 1.5)
    let r = s.read(), all = Processes.snapshot(cpu: true), u = Processes.usage(all)
    print("\(Words.headline(Policy().level(r), paused: 0).title).")
    print("Memory \(r.usedPercent)% used   Processor \(Int(r.cpu))%   Graphics \(Int(r.gpu))%   Heat \(["normal", "warm", "hot", "too hot"][min(3, r.heat)])")
    print("Most memory:    " + u.sorted { $0.memory > $1.memory }.prefix(3).map { "\($0.name) \(Words.size($0.memory))" }.joined(separator: ", "))
    print("Most processor: " + u.sorted { $0.cpu > $1.cpu }.prefix(3).map { "\($0.name) \(String(format: "%.1f", $0.cpu / 100)) cores" }.joined(separator: ", "))
    let c = Processes.candidates(all, protected: Set(Prefs.protected)).first
    print("In an emergency it would pause: " + (c.map { "\($0.name) (\(Words.size($0.memory)))" } ?? "nothing (no eligible app is over 2 GB)"))
}

MainActor.assumeIsolated {
    Prefs.register()
    // What follows -- is someone else's command, and none of its words are ours.
    let every = CommandLine.arguments, cut = every.firstIndex(of: "--") ?? every.count, args = Array(every[..<cut]), command = Array(every.dropFirst(cut + 1))
    func value(_ f: String) -> String? { args.firstIndex(of: f).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    if args.contains("--help") {
        print("TheGuard\n  --status            one reading, then exit\n  --json              the same for programs, with every app (add --reports for reports)\n  --pause <app>       ask to pause an app; --resume <app> to undo; --reason <why>\n  --mcp-resources     share only claim, renew and release\n  --mcp               speak Model Context Protocol, for AI agents\n  --claim <mb> [--least mb] [--minutes n] [--uses a,b] [--bid 0-100] [--reason why] [--worktree dir] [--paths a,b]\n                      [--provider name] [--bucket group] [--slot name] [--preview] [-- command]\n                      claim memory for heavy work; with a command, wait, run it and give it back\n                      name the files it changes to be warned when another agent is on them; <mb> 0 names files only\n  --renew <claim>, --release <claim> [--outcome succeeded|failed|cancelled]\n  --turns             who has claimed what\n  --check             what about this Mac can slow agents, such as battery power and low disk space; add --json for programs\n  --feedback <text>   report a problem with TheGuard for a person to read and send (--kind problem|idea|question)\n  --feedback-status   what came of reports; add --json for programs\n  --drill             try every known trick on the alarms, with real programs\n  --console           open the console window\n  --reports           explain this week's crash reports\n  --report [hours]    what this Mac has been doing\n  --export [hours]    the same as raw data, app names removed (--with-names keeps them)\n  --open-at-login on|off\n  --demo [name|all]   show made-up alerts: \(Studio.names.joined(separator: ", "))\n  --rehearse <folder> test the live alert window by itself\n  --snapshot <folder> save pictures of every screen, and the sounds (--only menu|coming|agents|console)\n  --icon <file.png>   save the app icon"); exit(0)
    }
    StudioAgents.handle(args)
    let direct = DirectBackend()
    if args.contains("--mcp") || args.contains("--mcp-resources") {
        setvbuf(stdout, nil, _IOLBF, 0); let s = AgentServer(direct, sharing: { Prefs.agentsShare }, resourcesOnly: args.contains("--mcp-resources"))
        var client: String?, marker: URL?, activity = MCPActivity()
        while let line = readLine() {
            if line.isEmpty { continue }
            let result = s.handle(line, onInitialize: { client = MCPConnection.client($0) }, onReady: {
                guard marker == nil, let client else { return }
                marker = MCPConnection(name: client, scope: args.contains("--mcp-resources") ? "Resources" : "Full tools").mark()
            })
            if let result {
                if let marker, result.utf8.count < 16384, line.utf8.count < 65536,
                   let request = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                   let params = request["params"] as? [String: Any], let tool = params["name"] as? String,
                   ["claim","renew","release"].contains(tool) {
                    activity.observe(result, renewing: tool == "renew", marker: marker, now: Int(Date().timeIntervalSince1970))
                }
                print(result)
                if let client, Prefs.agentsShare, (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["method"] as? String == "tools/list" { MCPConnection.saw(client) }
            }
        }
        if let marker { unlink(marker.path) }
        exit(0)
    }
    for v in ["pause", "resume"] { if let a = value("--" + v) {
        let r = direct.change(v, a, value("--reason") ?? ""); print(args.contains("--json") ? AgentServer.json(r) : r.message); exit(r.ok ? 0 : 1)
    } }
    if args.contains("--drill-part") { Drill.part(Array(args.drop { $0 != "--drill-part" }.dropFirst())) }
    if args.contains("--drill") { exit(Drill.run(quick: args.contains("--quick"))) }
    if let mb = value("--claim").flatMap(Int.init), mb >= 0 {
        var q = Line.Request(verb: "claim", reason: value("--reason") ?? ""); q.mb = mb; q.least_mb = value("--least").flatMap(Int.init); q.minutes = value("--minutes").flatMap(Double.init); q.bid = value("--bid").flatMap(Int.init)
        q.uses = value("--uses").map { $0.split(separator: ",").map(String.init) }
        let here = FileManager.default.currentDirectoryPath, paths = value("--paths").map { $0.split(separator: ",").map(String.init) } ?? []
        var tree = value("--worktree") ?? (paths.isEmpty ? nil : here); if let t = tree, !t.hasPrefix("/"), !t.hasPrefix("~") { tree = here + "/" + t }
        let named = WorkFile.find(paths, worktree: tree); q.files = named.files.isEmpty ? nil : named.files
        q.provider = value("--provider"); q.slot = value("--slot"); q.bucket = value("--bucket"); q.preview = args.contains("--preview")
        if !command.isEmpty && q.preview != true { exit(direct.run(command, q, missed: named.missed)) }
        var r = direct.turn(q); r.turn?.missed(named.missed); print(r.turn.map { AgentServer.json($0) } ?? r.message); exit(["go","preview"].contains(r.turn?.answer ?? "") ? 0 : 1)
    }
    for v in ["renew", "release"] { if let id = value("--" + v).flatMap(UInt32.init) {
        var q = Line.Request(verb: v, reason: value("--reason") ?? ""); q.claim = id; q.outcome = value("--outcome"); let r = direct.turn(q); print(r.turn.map { AgentServer.json($0) } ?? r.message); exit(["go", "wait", "released"].contains(r.turn?.answer) ? 0 : 1)
    } }
    if args.contains("--turns") { let r = direct.turn(.init(verb: "turns")); print(AgentServer.json(r, pretty: true)); exit(r.ok ? 0 : 1) }
    if args.contains("--feedback-status") {
        let r = direct.turn(.init(verb: "feedback_status"))
        if args.contains("--json") { print(AgentServer.json(r, pretty: true)) } else { print(r.ok ? (r.reports ?? []).map { "\($0.code)  \($0.title)\n             \($0.says)" + ($0.latest_reply.map { "\n             Reply: \($0)" } ?? "") }.joined(separator: "\n") + (r.reports?.isEmpty == false ? "" : r.message) : r.message) }
        exit(r.ok ? 0 : 1)
    }
    if let t = value("--feedback") {
        guard let k = FeedbackKind(rawValue: value("--kind") ?? "problem") else { print("The kind is problem, idea or question."); exit(2) }
        let r = direct.turn(.feedback(k, t)); print(args.contains("--json") ? AgentServer.json(r) : r.message); exit(r.ok ? 0 : 1)
    }
    if args.contains("--check") {
        let r = Conditions.look().all; if args.contains("--json") { print(AgentServer.json(r, pretty: true)); exit(0) }
        print("This Mac, and what about it can slow agents. Nothing is saved or sent."); var group = ""
        for x in r {
            if x.group != group { print("\n" + x.group); group = x.group }
            print("\(x.matters ? "!" : " ") \(x.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(x.is)" + (x.why.isEmpty ? "" : "\n" + String(repeating: " ", count: 25) + x.why))
        }
        exit(0)
    }
    if args.contains("--containers") {
        _ = ContainerEngine.look(); Thread.sleep(forTimeInterval: 1); let v = ContainerEngine.held(ContainerEngine.look(), Processes.usage(Processes.snapshot(cpu: false)))
        if args.contains("--json") { print(AgentServer.json(v.map(\.told), pretty: true)); exit(0) }
        if v.isEmpty { print("No container engine answered. Docker isn\u{2019}t running, or this account may not ask it.") }
        for e in v { print("\(e.name)\n\(e.words)\n"); for c in e.all { print("\(c.matters ? "!" : " ") \(c.title)   \(c.bytes.map(Words.size) ?? "-")\n    \(c.words)") }; if e.more > 0 { print("  and \(e.more) more") } }
        exit(0)
    }
    if args.contains("--json") {
        print(args.contains("--reports") ? AgentServer.json(direct.reports(7), pretty: true) : AgentServer.json(direct.snapshot(12), pretty: true)); exit(0)
    }
    if args.contains("--resume-all") { let p = Pauser(file: DirectBackend.folder.appendingPathComponent("paused.json")); if p.unreadable { print(Words.recordLost.body) }; exit(p.unreadable ? 1 : 0) }      // for the uninstaller
    if args.contains("--status") { status(); exit(0) }
    if args.contains("--report") || args.contains("--export") {
        let folder = Place.folder
        let hours = (value("--report") ?? value("--export")).flatMap(Double.init) ?? 24
        let all = Recorder(folder: folder).samples(since: Date().addingTimeInterval(-hours * 3600))
        if args.contains("--report") { print(Recorder.report(all)); exit(0) }
        let c = JSONEncoder(); c.outputFormatting = [.sortedKeys]
        for s in args.contains("--with-names") ? all : Recorder.anonymous(all) { if let d = try? c.encode(s) { print(String(decoding: d, as: UTF8.self)) } }
        exit(0)
    }
    if args.contains("--reports") {
        let d = Diagnostic.all(since: Date().addingTimeInterval(-7 * 86_400)), s = Words.summary(d)
        print("\(s.title) in the past week. \(s.body)\n")
        for g in DiagnosticGroup.from(d.filter { $0.kind.matters }) + DiagnosticGroup.from(d.filter { !$0.kind.matters }) {
            let m = Words.explain(g); print("\(g.latest.kind.matters ? "!" : " ") \(g.latest.date.formatted(date: .abbreviated, time: .shortened))  \(m.title). \(m.body)")
        }
        exit(0)
    }
    if args.contains("--hold-memory") {          // the fire drill's stand-in for a runaway app
        let n = 2200 << 20, m = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 16384)
        for i in stride(from: 0, to: n, by: 16384) { m.storeBytes(of: UInt64(i) | 1, toByteOffset: i, as: UInt64.self) }
        alarm(60); while true { pause() }
    }
    if let v = value("--open-at-login") {
        do { if v == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { print("macOS said no: \(error.localizedDescription)"); exit(1) }
        print("Open at login is \(SMAppService.mainApp.status == .enabled ? "on" : "off")."); exit(0)
    }
    if let d = value("--snapshot") { _ = NSApplication.shared; Studio.snapshots(to: URL(fileURLWithPath: d), only: value("--only")); exit(0) }
    if let f = value("--icon") { _ = NSApplication.shared; Studio.icon(to: URL(fileURLWithPath: f)); exit(0) }
    if let d = value("--rehearse") {
        AppDelegate.watch = Watch(demo: true); AppDelegate.rehearse = URL(fileURLWithPath: d); Prefs.d.setVolatileDomain(["sounds": false, "agentsAct": false, "autoPause": true, "privacy": "first", "protected": [String](), "grouped": false], forName: UserDefaults.argumentDomain)      // the person's own settings mustn't change what is tested
    } else if args.contains("--check-coming") && !args.contains("stuck") { AppDelegate.watch = Watch(demo: true)
    } else if args.contains("--check-console") { AppDelegate.watch = ConsoleStudio.watch(); Prefs.d.setVolatileDomain(["finish": "black", "movement": true, "protected": [String](), "agentsPause": "ask"], forName: UserDefaults.argumentDomain)
    } else if args.contains("--measure-menu") || args.contains("--check-menu") { AppDelegate.watch = Watch(demo: true); Prefs.d.setVolatileDomain(["grouped": false, "openGroups": "", "protected": [String](), "finish": "system"], forName: UserDefaults.argumentDomain)
    } else if args.contains("--demo") {
        AppDelegate.watch = args.contains("--console") ? ConsoleStudio.watch() : Watch(demo: true)
        let n = value("--demo") ?? "all"; AppDelegate.demo = Studio.names.contains(n) ? [n] : Studio.names
    } else {
        // Two guards would argue over the same apps.
        try? FileManager.default.createDirectory(at: DirectBackend.folder, withIntermediateDirectories: true)
        let lock = open(DirectBackend.folder.appendingPathComponent("guard.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)      // beside what it protects
        if lock < 0 { print("TheGuard can't write to its folder."); exit(1) }
        if flock(lock, LOCK_EX | LOCK_NB) != 0 {
            if args.contains("--console") { DistributedNotificationCenter.default().postNotificationName(.init("theguard.console"), object: nil, deliverImmediately: true); exit(0) }
            print("TheGuard is already running."); exit(0) }
    }
    NSApplication.shared.setActivationPolicy(.accessory)      // before anything else, so there's no moment when it counts as a normal app
    let delegate = AppDelegate(); NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
