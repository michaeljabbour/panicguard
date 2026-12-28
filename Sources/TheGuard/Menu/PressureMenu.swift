import SwiftUI
import TheGuardCore

struct PressureMenu: View {
    @ObservedObject var watch: Watch
    var wide = false
    @State private var rows: [HealthRow] = []
    @State private var now = Int(Date().timeIntervalSince1970)
    @Environment(\.palette) private var p

    private func line(_ left: String, _ right: String) -> some View {
        HStack {
            Text(left).lineLimit(1)
            Spacer(minLength: 6)
            Text(right).foregroundStyle(p.quiet).monospacedDigit().lineLimit(1).layoutPriority(1)
        }
    }
    var body: some View {
        let apps = watch.apps.filter { Privacy.isAI($0.name) }.sorted { $0.memory_mb > $1.memory_mb }
        let sessions = rows.filter { $0.seen > now - 86400 && $0.state != "online" }
        let turns = watch.agents.turns
        let pending = sessions.filter { $0.status(now) == "Needs approval" }.count
        let stalls = sessions.filter { $0.status(now).hasPrefix("Possible stall") }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("AI pressure").font(.system(size: 19, weight: .medium))
                Text(watch.agents.sharing ? AgentWords.room(watch.agents) : "Resource sharing is off").foregroundStyle(p.quiet)
                ContextMeter(rows: sessions, now: now)
                Divider()
                line("Running / waiting / held", [AgentTurn.State.running,.waiting,.held].map { state in String(turns.filter { $0.state == state }.count) }.joined(separator: " / "))
                if !sessions.isEmpty { line("Approvals / possible stalls", "\(pending) / \(stalls)") }
                if !watch.remaining.isEmpty { line("Helpers left running", String(watch.remaining.count)) }
                if let issue = watch.agents.signals.first { Text(issue.title).foregroundStyle(p.heavy).fixedSize(horizontal: false, vertical: true) }
                Divider()
                line("AI apps", "Whole Mac CPU · Memory").font(.caption)
                if apps.isEmpty { Text("No recognized AI app in this sample.").foregroundStyle(p.quiet) }
                ForEach(apps) { a in
                    HStack(spacing: 6) {
                        Text(a.name).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(a.cpuLabel + " CPU").font(.caption).foregroundStyle(p.quiet)
                        Text(Words.size(UInt64(a.memory_mb) << 20)).frame(width: 68, alignment: .trailing)
                    }.monospacedDigit()
                }
                Divider()
                if sessions.isEmpty {
                    Text("Idle apps can keep memory allocated. Session activity appears after the first report.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(sessions) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.source + " · " + (row.model ?? String(row.id.prefix(6)))).fontWeight(.medium)
                        if row.status(now) != "Context reported" { Text(row.status(now)) }
                        if let value = row.context(now) { ContextBar(value: value, label: "Context") }
                        Text(row.detail(now)).font(.caption).foregroundStyle(p.quiet).lineLimit(2)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.vertical, 10)
        }.font(.system(size: 13)).frame(height: wide ? nil : 318).task {
            guard !watch.demo else { return }
            while !Task.isCancelled {
                rows = await Task.detached(priority: .utility) { HealthRow.read() }.value
                now = Int(Date().timeIntervalSince1970)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
