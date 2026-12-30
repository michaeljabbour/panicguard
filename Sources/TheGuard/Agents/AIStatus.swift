import SwiftUI
import TheGuardCore

/// Transient readings only. Keep present-day allowances out of historical replay.
struct AIStatus: Equatable {
    var connections = 0
    var context: Int?
    static func read(_ sessions: [HealthRow], _ live: [MCPConnection], now: Int) -> Self {
        Self(connections: live.count, context: sessions.compactMap { $0.context(now) }.max().map { Int($0.rounded()) })
    }
    static let sample = AIStatus(connections: 3, context: 81)
    static func lowest(_ rows: [Allowance], now: Int) -> Allowance? {
        rows.filter { $0.current(now) && $0.remaining != nil }.min { $0.remaining! < $1.remaining! }
    }
    static func balance(_ row: Allowance) -> String {
        guard let left = row.remaining else { return "No estimate" }
        return row.provider + " " + (left > 0 && left < 1 ? "<1" : String(Int(left))) + "% left"
    }
}

struct NowAgents: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @ObservedObject var resources: Resources
    @Environment(\.palette) private var p
    @AppStorage("usageReserve") private var reserve = 10
    var body: some View {
        let info = watch.demo ? AIStatus.sample : resources.status
        let low = AIStatus.lowest(resources.rows, now: Int(Date().timeIntervalSince1970))
        let apps = watch.apps.filter { Privacy.isAI($0.name) }
        HStack(spacing: 22) {
            if model.past {
                Label("AI sessions and allowances are shown live", systemImage: "clock")
                Spacer()
                Button("Return to live readings") { model.toNow() }.buttonStyle(PillButton())
            } else {
                Button { model.showAgents(.health) } label: {
                    HStack(spacing: 18) {
                        Label("AI activity", systemImage: "waveform.path.ecg").fontWeight(.semibold)
                        value("\(apps.count) AI app" + (apps.count == 1 ? "" : "s"), Words.size(UInt64(apps.reduce(0) { $0 + $1.memory_mb }) << 20))
                        value("Peak context", info.context.map { "\($0)%" } ?? "No report", (info.context ?? 0) >= 75)
                        if let failure = resources.failures.first(where: \.repeated) {
                            value("Startup failures", failure.app, true)
                        } else {
                            value("Lowest allowance", low.map(AIStatus.balance) ?? "Connect a source", (low?.remaining ?? 100) <= Double(reserve))
                        }
                        value("Claims", watch.agents.sharing ? "\(watch.agents.turns.count) active" : "Sharing off")
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("console.activity")
                Button { model.showAgents(.connections) } label: {
                    Label(info.connections == 0 ? "Connect apps" : "Connections · \(info.connections) live", systemImage: "link")
                }.buttonStyle(PillButton()).accessibilityIdentifier("console.connections")
            }
        }.font(.system(size: 13)).padding(.horizontal, 24).frame(height: 54).background(p.deep)
    }
    private func value(_ label: String, _ reading: String, _ warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(p.quiet)
            Text(reading).fontWeight(.medium).foregroundStyle(warn ? p.heavy : p.ink)
        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MenuAIStatus: View {
    @ObservedObject var resources: Resources
    let demo, large: Bool
    @AppStorage("usageReserve") private var reserve = 10
    @Environment(\.palette) private var p
    var body: some View {
        let info = demo ? AIStatus.sample : resources.status
        let low = AIStatus.lowest(resources.rows, now: Int(Date().timeIntervalSince1970))
        HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg").font(.system(size: 17))
            VStack(alignment: .leading, spacing: 2) {
                Text("AI pressure").fontWeight(.semibold)
                Text(info.context.map { "Context \($0)%" } ?? "No context yet").foregroundStyle((info.context ?? 0) >= 75 ? p.heavy : p.quiet).font(.system(size: 11))
            }
            Spacer(minLength: 0)
            if let low {
                Text(AIStatus.balance(low)).font(.system(size: 11)).foregroundStyle((low.remaining ?? 100) <= Double(reserve) ? p.heavy : p.quiet).minimumScaleFactor(0.8)
            } else if large { Text("Large").font(.system(size: 12)) }
            Image(systemName: large ? "sidebar.right" : "chevron.right")
        }
    }
}
