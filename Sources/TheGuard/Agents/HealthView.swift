import SwiftUI
import TheGuardCore

struct HealthRow: Decodable, Identifiable, Equatable {
    let id, source, state: String
    let model, folder: String?
    let seen, progress: Int
    let context_seen: Int?
    let started, failures, compactions, window, used, tokens, output, cached, bytes, vram, expiry, queue, requests: Int?
    let since_success, reloads, since, pid, pid_seen: Int?
    let compact_times: [Int]?
    let percent, growth, cost, tps, first_ms, kv, load_ms: Double?
    static func sample() -> [HealthRow] {
        let t = Int(Date().timeIntervalSince1970)
        let sample = """
        [{"id":"317ef1","source":"Claude","folder":"theguard","state":"approval","progress":\(t-340),"since":\(t-340),"seen":\(t-8),"percent":81,"used":130000,"window":200000},
         {"id":"523c1c","source":"Codex","folder":"site","used":48000,"window":272000,"state":"tool","progress":\(t-740),"seen":\(t-30),"started":\(t-660)},
         {"id":"263cc2","source":"Amplifier","folder":"notes","state":"retry","progress":\(t-100),"seen":\(t-12),"failures":4},
         {"id":"307efd","source":"Ollama","state":"loaded","model":"Local model","bytes":8589934592,"vram":8589934592,"progress":\(t),"seen":\(t)}]
        """
        return (try? JSONDecoder().decode([HealthRow].self, from: Data(sample.utf8))) ?? []
    }

    static func read() -> [HealthRow] {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".theguard-health/health.json")
        guard let stat = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              stat.isRegularFile == true, stat.isSymbolicLink == false, (stat.fileSize ?? .max) <= 262144,
              let data = try? Data(contentsOf: file), let rows = try? JSONDecoder().decode([HealthRow].self, from: data)
        else { return [] }
        return Array(rows.prefix(128))
    }
    func context(_ now: Int) -> Double? {
        guard !["closed","done","unavailable","unloaded"].contains(state),
              !["Ollama","llama.cpp"].contains(source),
              (now - 900...now + 60).contains(context_seen ?? seen) else { return nil }
        if let percent, percent.isFinite, percent >= 0 { return min(percent, 100) }
        guard let used, used >= 0, let window, window > 0 else { return nil }
        return min(100, Double(used) / Double(window) * 100)
    }
    func status(_ now: Int) -> String {
        if state == "done" || state == "closed" { return "Finished" }
        if seen > now + 60 || seen < now - (["Ollama", "llama.cpp"].contains(source) ? 45 : 900) { return "Stale · last reported " + state }
        switch state {
        case "unknown" where context(now) != nil: return "Context reported"
        case "approval": return "Needs approval"
        case "limited": return "Rate limited"
        case "empty": return "No models loaded"
        case "unavailable": return "Runtime unavailable"
        case "loaded": return "In memory"
        default: break
        }
        if (failures ?? 0) >= 3 { return "Repeated failures or retries" }
        if let started, started < now - 600, progress < now - 600, ["tool","working"].contains(state) {
            if let since_success, since_success > 10000 { return "Possible loop · over 10k tokens without reported progress" }
            return "Possible stall · no progress reported for 10 min"
        }
        return state.capitalized
    }
    func age(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m" : "\(seconds / 3600)h"
    }
    func detail(_ now: Int) -> String {
        var bits = ["Updated \(age(max(0, now - max(0, seen)))) ago"]
        if state != "unknown", !["Ollama", "llama.cpp"].contains(source) { bits.append("Progress \(age(max(0, now - max(0, progress)))) ago") }
        if let used, window == nil { bits.append("\(SessionNote.short(used)) input tokens · window unknown") }
        if let window {
            if let used, percent == nil, context(now) != nil { bits.append("\(SessionNote.short(used)) of \(SessionNote.short(window)) input tokens · \(SessionNote.short(max(0, window - max(0, used)))) remaining") }
            else { bits.append("Window \(SessionNote.short(window)) tokens") }
        }
        if let growth { bits.append(String(format: "%+.0f tokens/min", growth)) }
        if let compactions {
            let recent = compact_times?.filter { $0 > now - 3600 }.count ?? 0
            bits.append("\(compactions) compactions · \(recent) in the last hour")
        }
        if let since_success { bits.append("\(SessionNote.short(since_success)) tokens since progress") }
        if let reloads { bits.append("\(reloads) reloads") }
        if let failures, failures > 0 { bits.append("\(failures) failures/retries") }
        if let tokens { bits.append("\(SessionNote.short(tokens)) cumulative \(source == "Claude" ? "input " : "")tokens") }
        if let output { bits.append("\(SessionNote.short(output)) output tokens") }
        if let cached { bits.append("\(SessionNote.short(cached)) cached") }
        if let cost { bits.append(String(format: "$%.2f estimated", cost)) }
        if ["unloaded", "unavailable"].contains(state) { return bits.joined(separator: " · ") }
        if let bytes { bits.append("\(bytes >> 20) MB resident") }
        if let vram { bits.append("\(vram >> 20) MB on GPU") }
        if let bytes, let vram, bytes > vram, vram >= 0 { bits.append("\((bytes - vram) >> 20) MB off GPU") }
        if let expiry { bits.append("Expires " + Date(timeIntervalSince1970: Double(expiry)).formatted()) }
        if let tps { bits.append("\(tps) tokens/s") }
        if let first_ms { bits.append("\(first_ms) ms to first token") }
        if let load_ms { bits.append("\(load_ms) ms load") }
        if let queue { bits.append("\(queue) queued") }
        if let requests { bits.append("\(requests) active") }
        if let kv { bits.append("\(kv)% KV cache") }
        return bits.joined(separator: "  ·  ")
    }
}

/// Every agent session: who needs you, how full each context is, what is left of the subscription, and whether the provider is the trouble.
struct SessionsView: View {
    @ObservedObject var watch: Watch
    @ObservedObject var feed: Feed
    @State private var ignored = Set<UInt64>()
    @State private var all = false
    @Environment(\.palette) private var p
    let navigate: (AgentsView.Page) -> Void
    init(watch: Watch, navigate: @escaping (AgentsView.Page) -> Void) { self.watch = watch; self.navigate = navigate; feed = watch.feed }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 16) { main }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 16) { side }.frame(width: 280, alignment: .leading)
            }.padding(.horizontal, 40).padding(.vertical, 20)
        }.background(Seen { watch.liveOpen = $0 })
    }

    @ViewBuilder private var main: some View {
        let needs = feed.needs, rows = all ? feed.sessions : feed.active, hidden = feed.sessions.count - feed.active.count
        if !needs.isEmpty {
            VStack(alignment: .leading, spacing: 2) { ForEach(needs) { n in NeedRow(need: n, now: feed.now) { SessionDoor.open(n, watch) } } }
                .padding(.horizontal, 12).padding(.vertical, 6).background(p.wash, in: RoundedRectangle(cornerRadius: 10))
        }
        ForEach(watch.agents.overlaps) { o in
            VStack(alignment: .leading, spacing: 3) {
                Label(o.title, systemImage: "doc.on.doc").fontWeight(.medium).foregroundStyle(p.heavy)
                Text(o.words + ". Nothing is blocked, but their changes could collide.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
        LaunchWarnings(resources: watch.resources)
        if let issue = watch.agents.signals.first { Button { navigate(.signals) } label: { Label(issue.title + " · Review issues", systemImage: "exclamationmark.circle") }.buttonStyle(PillButton()) }
        if rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("No session is reporting now.").font(.system(size: 15))
                Text("Connect Claude Code, Codex or Amplifier to see what each one is doing, how full its context is and when it waits for you.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
                Button("Open AI tools in Settings") { watch.openTools() }.buttonStyle(PillButton())
            }
        }
        ForEach(rows) { r in
            VStack(alignment: .leading, spacing: 4) {
                SessionLine(row: r, now: feed.now)
                Text(r.detail(feed.now)).foregroundStyle(p.quiet).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        if hidden > 0 { Button(all ? "Hide finished" : hidden == 1 ? "Show 1 finished or quiet" : "Show \(hidden) finished or quiet") { all.toggle() }.buttonStyle(QuietButton(quiet: true)).padding(.leading, -10) }
    }

    @ViewBuilder private var side: some View {
        Text("Subscription").partHeading()
        Subscription(feed: feed)
        UsageHistory(feed: feed)
        let states = feed.providers
        if !states.isEmpty {
            Divider()
            Text("Providers").partHeading()
            ForEach(states) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(s.source).fontWeight(.medium); if s.trouble { Image(systemName: Rag.amber.symbol).font(.system(size: 8)).foregroundStyle(p.heavy) } }
                    Text(s.words).foregroundStyle(s.trouble ? p.heavy : p.quiet).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
        }
        let apps = watch.apps.filter { Privacy.isAI($0.name) }.sorted { $0.memory_mb > $1.memory_mb }
        if !apps.isEmpty {
            Divider()
            HStack { Text("AI apps").partHeading(); Spacer(); Text(Words.size(UInt64(apps.reduce(0) { $0 + $1.memory_mb }) << 20)).foregroundStyle(p.quiet) }
            ForEach(apps.prefix(6)) { a in HStack(spacing: 8) { AppPicture(path: a.bundlePath, size: 17); Text(a.name).lineLimit(1); Spacer(minLength: 4); Text(a.cpuLabel).foregroundStyle(p.quiet); Text(Words.size(UInt64(a.memory_mb) << 20)).frame(width: 60, alignment: .trailing) }.monospacedDigit().accessibilityElement(children: .combine) }
        }
        let helpers = watch.remaining.filter { !ignored.contains($0.id) && !watch.expectedHelpers.contains($0.id) }
        if !helpers.isEmpty {
            Divider()
            Text("Left running").partHeading()
            ForEach(helpers) { h in
                DisclosureGroup("\(h.process.name) · \(h.process.bytes >> 20) MB after \(h.agent) closed") {
                    Text("PID \(h.process.pid) · \(Insight.span(Desk.uptime() - h.since)) since it closed · " + (h.cpu.map { String(format: "%.1f%% CPU", $0) } ?? "CPU unknown")).foregroundStyle(p.quiet)
                    HStack {
                        Button("Expected") { watch.expectedHelpers.insert(h.id); ignored.insert(h.id) }
                        Button("Hide") { ignored.insert(h.id) }
                    }.buttonStyle(PillButton())
                }
            }
        }
    }
}

enum ContextBar { static func level(_ value: Double) -> Rag { value >= 90 ? .red : value >= 75 ? .amber : .green } }
