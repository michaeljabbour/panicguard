import SwiftUI
import TheGuardCore

/// Beside the memory: who needs you, how full the contexts are, what is left of the subscription, and who is watching. In the past it shows what was recorded then.
struct NowSide: View {
    @ObservedObject var watch: Watch
    @ObservedObject var feed: Feed
    let notes: [SessionNote]?, limits: [LimitNote], at: Date?         // nil is now
    @Environment(\.palette) private var p
    init(watch: Watch, notes: [SessionNote]?, limits: [LimitNote] = [], at: Date?) { self.watch = watch; feed = watch.feed; self.notes = notes; self.limits = limits; self.at = at }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) { if let notes { past(notes) } else { present } }.padding(.top, 6).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 4) {
                Button("Open Agents") { watch.openAgents(.health) }.accessibilityIdentifier("console.activity").tabbed { watch.openAgents(.health) }
                Spacer(minLength: 0)
                Button("AI tools") { watch.openTools() }.accessibilityIdentifier("console.connections").tabbed { watch.openTools() }
            }.buttonStyle(QuietButton(quiet: true, height: 24, side: 0)).padding(.vertical, 6)
            Divider()
            ConsoleSenses(watch: watch, at: at).padding(.vertical, 12)
        }.padding(.leading, 18).padding(.trailing, 20).overlay(alignment: .leading) { Rectangle().fill(p.edge).frame(width: 1) }.font(.system(size: 13))
    }
    private func link(_ t: String, _ page: AgentsView.Page) -> some View { Button(t) { watch.openAgents(page) }.buttonStyle(QuietButton(quiet: true, height: 24, side: 0)).tabbed { watch.openAgents(page) } }

    @ViewBuilder private var present: some View {
        let needs = feed.needs, rows = feed.active, s = watch.agents
        if !needs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(needs.prefix(2)) { n in NeedRow(need: n, now: feed.now) { SessionDoor.open(n, watch) } }
                if needs.count > 2 { link("\(needs.count - 2) more", .health) }
            }.padding(.horizontal, 10).padding(.vertical, 4).background(p.wash, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, -6).accessibilityElement(children: .contain).accessibilityLabel(AgentNeed.title(needs.count))
        }
        LaunchWarnings(resources: watch.resources, compact: true)
        if needs.isEmpty { ComputerStrip(watch: watch, asks: true) }
        Text("Context").partHeading()
        if rows.isEmpty { Text("No session is reporting.").foregroundStyle(p.quiet); Button("Connect your agents") { watch.openTools() }.buttonStyle(QuietButton(quiet: true, height: 24, side: 0)).tabbed { watch.openTools() } }
        ForEach(rows.prefix(3)) { SessionLine(row: $0, now: feed.now) }
        if rows.count > 3 { link("\(rows.count - 3) more", .health) }
        if !feed.budgets.isEmpty || !rows.isEmpty { Text("Subscription").partHeading().padding(.top, 2); Subscription(feed: feed) }
        if !needs.isEmpty { ComputerStrip(watch: watch, asks: false).padding(.top, 2) }      // agents that wait come first, then what they use
        if s.sharing, s.roomMB > 0 || s.keptFreeMB > 0 { Text(AgentWords.room(s)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
    }
    private func reset(_ l: LimitNote) -> String { guard let r = l.r, let at else { return "" }; return ", \(Insight.span(max(0, r - Int(at.timeIntervalSince1970)))) left" }
    @ViewBuilder private func past(_ notes: [SessionNote]) -> some View {
        Text("Sessions then").partHeading()
        if notes.isEmpty { Text("None was reporting.").foregroundStyle(p.quiet) }
        ForEach(notes.prefix(5)) { n in
            VStack(alignment: .leading, spacing: 3) {
                if let c = n.c { Meter(title: n.name, value: Double(c), caption: "\(c)% used") } else { Text(n.name).lineLimit(1).truncationMode(.middle) }
                Text(n.state + (n.mb == nil ? "" : " · \(n.memory)")).font(.system(size: 12)).foregroundStyle(p.quiet).lineLimit(1)
            }.accessibilityElement(children: .combine)
        }
        if notes.count > 5 { Text("and \(notes.count - 5) more").foregroundStyle(p.quiet) }
        Text("Subscription then").partHeading().padding(.top, 2)
        if limits.isEmpty { Text("No limit was recorded.").foregroundStyle(p.quiet) }
        ForEach(limits.prefix(4)) { l in Meter(title: "\(l.s) " + PlanLimit.term(l.m ?? 0).replacingOccurrences(of: " limit", with: "").lowercased(), value: Double(l.u), caption: "\(l.u)%" + reset(l)) }
    }
}
