import SwiftUI
import TheGuardCore

struct BudgetView: View {
    @ObservedObject var resources: Resources
    let now: Int
    var compact = false
    var demo = false
    var connect: (() -> Void)?
    @Environment(\.palette) private var p
    @AppStorage("usageReserve") private var reserve = 10
    @AppStorage("shareAdvice") private var share = false
    @AppStorage("adjustBids") private var bids = false
    @State private var options = false
    @State private var history = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack {
                Text("Subscriptions").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                if let connect { Button("Connect sources", action: connect).buttonStyle(PillButton()) }
                Text("Remaining").font(.caption).foregroundStyle(p.quiet)
            }
            if resources.rows.isEmpty {
                Text(compact ? "No balance reported · Set up in Agents" :
                    "No balances reported. Connect a usage source to see remaining allowances and reset times.")
                    .font(.callout).foregroundStyle(p.quiet)
            }
            ForEach(resources.rows.prefix(compact ? 4 : 96)) { row in
                allowance(row)
            }
            if compact && resources.rows.count > 4 {
                Text("\(resources.rows.count - 4) more in Agents").font(.caption).foregroundStyle(p.quiet)
            }
            if !compact {
                if !resources.rows.isEmpty {
                    Toggle("Show usage history", isOn: $history).toggleStyle(.checkbox)
                }
                DisclosureGroup("Bidding and quota advice", isExpanded: $options) {
                    settings.padding(.top, 8)
                }.disabled(demo)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func allowance(_ r: Allowance) -> some View {
        let fresh = r.current(now)
        let color = (r.remaining ?? 100) <= Double(reserve) ? p.heavy : Color.teal
        let group = r.bucket == r.provider.lowercased() ? "" : " · " + r.bucket
        let account = r.slot == "default" ? "" : " · " + r.slot
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(r.provider + account + group).fontWeight(.medium)
                Text(r.window).foregroundStyle(p.quiet)
                Spacer(minLength: 4)
                if !fresh {
                    Text((r.reset ?? .max) <= now ? "Reset · refresh" : "Stale").foregroundStyle(p.quiet)
                } else if let remaining = r.remaining {
                    Text(remaining > 0 && remaining < 1 ? "<1%" : remaining.formatted(.number.precision(.fractionLength(0...1))) + "%").foregroundStyle(color)
                } else if let spent = r.spent {
                    Text("\(spent, specifier: "%.1f") credits used")
                } else if let amount = r.amount {
                    Text("\(amount, specifier: "%.1f") left")
                }
            }.monospacedDigit()
            if fresh, let left = r.remaining {
                GeometryReader { g in
                    Capsule().fill(p.wash).overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: g.size.width * left / 100)
                    }
                }.frame(height: 5)
            }
            if !compact {
                HStack {
                    Text("Reported " + time(r.seen))
                    if let reset = r.reset { Text("· Resets " + time(reset)) }
                    if let end = r.depletion(now) {
                        Text("· May run out " + time(end)).foregroundStyle(p.heavy)
                    }
                }.font(.caption).foregroundStyle(p.quiet)
                if history {
                    if r.history.isEmpty { Text("Waiting for more readings").font(.caption).foregroundStyle(p.quiet) }
                    ForEach(r.history.indices, id: \.self) { index in
                        let point = r.history[index]
                        if point.count == 2, (0...4102444800).contains(point[0]), (0...100).contains(point[1]) {
                            HStack {
                                Text(time(Int(point[0]))).frame(width: 155, alignment: .leading)
                                ProgressView(value: point[1], total: 100).tint(p.quiet)
                                Text("\(point[1], specifier: "%.1f")% left")
                            }.font(.caption).monospacedDigit()
                        }
                    }
                }
            }
        }.accessibilityElement(children: .combine)
    }

    private func time(_ seconds: Int) -> String {
        Date(timeIntervalSince1970: Double(seconds)).formatted(date: .abbreviated, time: .shortened)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Give connected agents quota advice and startup warnings", isOn: $share)
            if share {
                Text("When sharing is on, clients can check a provider’s status and reset time. Exact balances stay private. Only claims that name a provider use this advice.")
                Stepper("Conserve the last \(reserve)%", value: $reserve, in: 0...50, step: 5)
                Toggle("Halve bids at risk and defer new claims at zero remaining", isOn: $bids)
                Text("Suggest alternatives with room left. Switching and extra spending always require your approval.")
                HStack {
                    ForEach(Allowance.providers, id: \.self) { name in Alternative(name) }
                }
            }
        }.font(.system(size: 13)).toggleStyle(.checkbox)
    }
}

private struct Alternative: View {
    let name: String
    @AppStorage private var enabled: Bool
    init(_ provider: String, prefix: String = "consider") {
        name = provider
        _enabled = AppStorage(wrappedValue: false, prefix + provider)
    }
    var body: some View { Toggle(name, isOn: $enabled) }
}

struct LaunchWarnings: View {
    @ObservedObject var resources: Resources
    var compact = false
    @Environment(\.palette) private var p
    var body: some View {
        ForEach(resources.failures.prefix(compact ? 1 : 10)) { issue in
            VStack(alignment: .leading, spacing: 5) {
                Label(issue.app + (issue.repeated ? " · Repeated startup failures" : " · Startup failure"),
                      systemImage: "exclamationmark.triangle").foregroundStyle(p.heavy)
                Text(issue.detail).font(.callout).foregroundStyle(p.quiet).lineLimit(compact ? 3 : nil)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}
