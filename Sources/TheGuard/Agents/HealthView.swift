import SwiftUI
import TheGuardCore

struct HealthRow: Decodable, Identifiable {
    let id, source, state: String
    let model: String?
    let seen, progress: Int
    let context_seen: Int?
    let started, failures, compactions, window, used, tokens, output, cached, bytes, vram, expiry, queue, requests: Int?
    let since_success, reloads: Int?
    let compact_times: [Int]?
    let percent, growth, cost, quota, tps, first_ms, kv, load_ms: Double?
    static func sample() -> [HealthRow] {
        let t = Int(Date().timeIntervalSince1970)
        let sample = """
        [{"id":"317ef1","source":"Claude","state":"approval","progress":\(t-60),"seen":\(t-8),"percent":81,"used":130000,"window":200000},
         {"id":"523c1c","source":"Codex","state":"tool","progress":\(t-740),"seen":\(t-30),"started":\(t-660)},
         {"id":"263cc2","source":"Amplifier","state":"retry","progress":\(t-100),"seen":\(t-12),"failures":4},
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
        if let used, window == nil { bits.append("\(used) input tokens · window unknown") }
        if let window {
            if let used, percent == nil, context(now) != nil { bits.append("\(used) / \(window) input tokens · \(max(0, window - max(0, used))) remaining") }
            else { bits.append("Window \(window)") }
        }
        if let growth { bits.append(String(format: "%+.0f tokens/min", growth)) }
        if let compactions {
            let recent = compact_times?.filter { $0 > now - 3600 }.count ?? 0
            bits.append("\(compactions) compactions · \(recent) in the last hour")
        }
        if let since_success { bits.append("\(since_success) tokens since progress") }
        if let reloads { bits.append("\(reloads) reloads") }
        if let failures, failures > 0 { bits.append("\(failures) failures/retries") }
        if let tokens { bits.append("\(tokens) cumulative \(source == "Claude" ? "input " : "")tokens") }
        if let output { bits.append("\(output) output tokens") }
        if let cached { bits.append("\(cached) cached") }
        if let cost { bits.append(String(format: "$%.2f estimated", cost)) }
        if let quota { bits.append(String(format: "%.0f%% of 5h quota", quota)) }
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

struct HealthView: View {
    @ObservedObject var watch: Watch
    @State private var rows: [HealthRow] = []
    @State private var now = Int(Date().timeIntervalSince1970)
    @ObservedObject private var setup = SessionSetup.shared
    @State private var ignored = Set<UInt64>()
    @Environment(\.palette) private var p
    let navigate: (AgentsView.Page) -> Void
    init(watch: Watch, navigate: @escaping (AgentsView.Page) -> Void) {
        self.navigate = navigate
        self.watch = watch
        if watch.demo {
            _rows = State(initialValue: HealthRow.sample())
        }
    }
    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 23, weight: .medium)).monospacedDigit()
            Text(name).foregroundStyle(p.quiet).font(.system(size: 13))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let sessions = rows.filter { $0.seen > now - 86400 && $0.state != "online" }
                let helpers = watch.remaining.filter { !ignored.contains($0.id) && !watch.expectedHelpers.contains($0.id) }
                let apps = watch.apps.filter { Privacy.isAI($0.name) }.sorted { $0.memory_mb > $1.memory_mb }
                let active = watch.agents.turns
                let issues = watch.agents.signals
                let pending = sessions.filter { $0.status(now) == "Needs approval" }.count
                HStack(spacing: 24) {
                    metric("AI apps", String(apps.count))
                    metric("AI app memory", apps.isEmpty ? "—" : Words.size(UInt64(apps.reduce(0) { $0 + $1.memory_mb }) << 20))
                    metric("Active claims", String(active.count))
                    metric("Awaiting approval", String(pending))
                    metric("Helpers left running", String(helpers.count))
                }.padding(.vertical, 8)
                ContextMeter(rows: sessions, now: now)
                if !issues.isEmpty {
                    Button { navigate(.signals) } label: { Label(issues[0].title + " · Review issues", systemImage: "exclamationmark.circle") }.buttonStyle(PillButton())
                }
                if !active.isEmpty {
                    Button("Manage turns · " + active.prefix(3).map { $0.agent }.joined(separator: ", ")) { navigate(.turns) }.buttonStyle(PillButton())
                }
                if !apps.isEmpty {
                    Divider()
                    HStack {
                        Text("Detected apps").font(.headline); Spacer()
                        ForEach(["Memory","CPU","GPU"], id: \.self) { Text($0).foregroundStyle(p.quiet).frame(width: 84, alignment: .trailing) }
                    }
                    ForEach(apps) { app in
                        HStack {
                            Text(app.name).lineLimit(1).frame(width: 170, alignment: .leading)
                            ProgressView(value: Double(app.memory_mb), total: Double(max(1, apps.first?.memory_mb ?? 0))).tint(p.ink)
                            Text(Words.size(UInt64(app.memory_mb) << 20)).frame(width: 84, alignment: .trailing)
                            Text(app.cpuLabel).frame(width: 84, alignment: .trailing)
                            Text("\(app.gpu_percent)%").frame(width: 84, alignment: .trailing)
                        }.monospacedDigit()
                    }
                    Text("CPU is a share of the whole Mac. Idle apps can keep memory allocated.").font(.caption).foregroundStyle(p.quiet)
                }
                ForEach(helpers) { h in
                    DisclosureGroup("\(h.process.name) · \(h.process.bytes >> 20) MB after \(h.agent) closed") {
                        Text("PID \(h.process.pid) · \(Desk.uptime() - h.since)s since exit · " + (h.cpu.map { String(format: "%.1f%% CPU", $0) } ?? "CPU unknown"))
                        HStack {
                            Button("Expected until exit") { watch.expectedHelpers.insert(h.id); ignored.insert(h.id) }
                            Button("Hide for now") { ignored.insert(h.id) }
                        }.buttonStyle(PillButton())
                    }
                }
                ForEach(watch.families, id: \.agent.id) { f in
                    let mb = f.kin.reduce(0) { $0 + ($1.bytes >> 20) }
                    Text("\(f.agent.name) · PID \(f.agent.pid) · \(f.work.count) helpers · " + (f.readable ? "\(mb) MB total" : "Memory unavailable"))
                }
                Divider()
                Text("Session and model activity").font(.headline)
                if sessions.isEmpty {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(setup.message.isEmpty ? "Local session reporting" : setup.message)
                            Text("Review hooks in Claude Code or Codex, then start a new session.").font(.caption).foregroundStyle(p.quiet)
                        }
                        Spacer()
                        SessionControls()
                    }
                    Link("Set up local monitoring", destination: Updates.home.appendingPathComponent("blob/main/docs/HEALTH.md"))
                }
                ForEach(sessions) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(row.source) · \(row.model ?? String(row.id.prefix(6))) · \(row.status(now))").font(.headline)
                        if let value = row.context(now) { ContextBar(value: value, label: "Context") }
                        Text(row.detail(now)).foregroundStyle(p.quiet).font(.system(size: 13))
                    }
                }
                if !watch.agents.decisions.isEmpty {
                    Divider()
                    Text("Recent decisions").font(.headline)
                    ForEach(watch.agents.decisions.prefix(5)) { d in
                        HStack { Text(d.date, style: .time).foregroundStyle(p.quiet); Text(d.text) }
                    }
                }
                Button("View turns and history") { navigate(.turns) }.buttonStyle(PillButton())
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 40).padding(.vertical, 20)
        }.background(Seen { watch.liveOpen = $0 }).task {
            guard !watch.demo else { return }
            while !Task.isCancelled {
                rows = await Task.detached(priority: .utility) { HealthRow.read() }.value
                now = Int(Date().timeIntervalSince1970)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

struct ContextBar: View {
    let value: Double
    let label: String
    @Environment(\.palette) private var p
    static func level(_ value: Double) -> Rag { value >= 90 ? .red : value >= 75 ? .amber : .green }
    var body: some View {
        let level = Self.level(value)
        let caption = level == .red ? "Near limit" : level == .amber ? "Filling" : "Room left"
        let color = level == .green ? Color.teal : p.color(level)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(caption) · \(Int(value))%").monospacedDigit().foregroundStyle(level == .green ? p.ink : color)
            }
            GeometryReader { g in
                Capsule().fill(p.wash).overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: g.size.width * value / 100)
                }
            }.frame(height: 5)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
}

struct ContextMeter: View {
    let rows: [HealthRow]
    let now: Int
    @Environment(\.palette) private var p
    @ObservedObject private var setup = SessionSetup.shared
    var body: some View {
        let reports = rows.compactMap { row in row.context(now).map { (row.source, $0) } }
        if let peak = reports.max(by: { $0.1 < $1.1 }) {
            ContextBar(value: peak.1, label: "Peak context · " + peak.0)
                .help("Highest current session estimate. Filling at 75%, near limit at 90%.")
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("Context · unavailable").fontWeight(.medium)
                Text(setup.message.isEmpty ? "Session usage is separate from CPU and memory." : setup.message)
                    .foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
                Text("Needs a recent percentage or token count and window size.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
