import SwiftUI
import TheGuardCore

/// The readings a limit's pace is worked out from.
struct UsageHistory: View {
    @ObservedObject var feed: Feed
    @State private var open = false
    @Environment(\.palette) private var p
    var body: some View {
        let rows = feed.budgets.filter { $0.remaining != nil && !$0.history.isEmpty }
        if !rows.isEmpty {
            DisclosureGroup("Earlier readings", isExpanded: $open) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(PlanLimit(r).map { "\($0.source) · \($0.title)" } ?? r.owner)
                            ForEach(r.history.prefix(8).filter { $0.count == 2 && (0...4102444800).contains($0[0]) && (0...100).contains($0[1]) }, id: \.self) { point in
                                HStack {
                                    Text(Date(timeIntervalSince1970: point[0]).formatted(date: .abbreviated, time: .shortened)); Spacer(minLength: 4)
                                    Text("\(Int(100 - point[1]))% used")
                                }.foregroundStyle(p.quiet).monospacedDigit()
                            }
                        }
                    }
                }.padding(.top, 6)
            }.font(.system(size: 12))
        }
    }
}

/// What connected agents may be told about the subscriptions, and what that does to their bids.
struct AdviceSettings: View {
    var demo = false
    @State private var options = false
    @AppStorage("usageReserve") private var reserve = 10
    @AppStorage("shareAdvice") private var share = true
    @AppStorage("adjustBids") private var bids = true
    var body: some View {
        DisclosureGroup("Bidding and quota advice", isExpanded: $options) { settings.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading) }.disabled(demo)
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
    let watch: Watch
    @ObservedObject var resources: Resources
    var compact = false
    @Environment(\.palette) private var p
    init(watch: Watch, compact: Bool = false) { self.watch = watch; self.compact = compact; resources = watch.resources }
    var body: some View {
        ForEach(resources.failures.prefix(compact ? 1 : 10)) { issue in
            VStack(alignment: .leading, spacing: 5) {
                Label(issue.app + (issue.repeated ? " · Repeated startup failures" : " · Startup failure"),
                      systemImage: "exclamationmark.triangle").foregroundStyle(p.heavy)
                Text(issue.detail).font(.callout).foregroundStyle(p.quiet).lineLimit(compact ? 3 : nil)
                Investigate(watch: watch, topic: Investigate.start(issue), about: issue.app, report: issue.file, short: compact).padding(.top, 3)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}
