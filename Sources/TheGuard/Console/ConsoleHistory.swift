import SwiftUI
import TheGuardCore

/// What happened while nobody was looking, what slowed the Mac down, and what crashed.
struct ConsoleHistory: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if model.historyPage == .crashes { ConsoleReports(model: model, watch: watch) } else { HistorySummary(model: model, watch: watch) }
            Segments(options: ConsoleModel.HistoryPage.allCases.map { ($0, $0.rawValue) }, picked: $model.historyPage, label: "History").focusable()
                .onKeyPress(.leftArrow) { model.historyPage = .summary; return .handled }.onKeyPress(.rightArrow) { model.historyPage = .crashes; return .handled }.fixedSize().padding(.top, 26).padding(.trailing, 40)
        }
    }
}

struct HistorySummary: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @Environment(\.palette) private var p
    private var span: String { switch model.period { case .hour: return "In the last hour"; case .day: return "In the last day"; case .three: return "In the last three days"; case .week: return "In the last week" } }
    var body: some View {
        let crashes = model.reports.filter { ($0.kind == .macCrash || $0.kind == .appCrash) && model.range.contains(ConsoleModel.time($0)) }.count
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(span).font(.system(size: 30, weight: .light)).tracking(-0.6).accessibilityAddTraits(.isHeader)
                Text(SessionStory.summary(model.stories, limits: model.limits, helpers: watch.remaining.count, crashes: crashes)).font(.system(size: 14.5)).lineSpacing(2).foregroundStyle(p.quiet).lineLimit(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading)
            }.padding(.horizontal, 40).padding(.top, 22)
            HStack(alignment: .top, spacing: 36) {
                column("Slowdowns") { slowdowns; limits }
                column("Sessions") { sessions }
            }.padding(.horizontal, 40).padding(.top, 18).frame(maxHeight: .infinity, alignment: .top)
            ConsoleRecord(model: model, watch: watch, totalMB: Int(watch.reading.totalBytes >> 20)).frame(height: ConsoleNow.record)
        }
    }
    private func column<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t).partHeading()
            ScrollView { VStack(alignment: .leading, spacing: 12) { v() }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12) }.scrollBounceBehavior(.basedOnSize)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var slowdowns: some View {
        if model.slowdowns.isEmpty { Text("The Mac never ran short of memory or processor for long.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
        ForEach(model.slowdowns) { s in
            let at = Date(timeIntervalSince1970: Double(s.from)), go = { model.go(at) }
            Button(action: go) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(s.title).fontWeight(.medium); Spacer(minLength: 8); Text(Moment.clock(at)).foregroundStyle(p.quiet).fixedSize() }
                    Text(s.detail).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).tabbed(go).help("Moves the record below to that moment").accessibilityElement(children: .combine).accessibilityHint("Moves the record to that moment")
        }
        if !model.slowdowns.isEmpty { Text("Growth just before is measured. That it was the cause is a guess.").font(.system(size: 12)).foregroundStyle(p.quiet) }
    }
    @ViewBuilder private var limits: some View {
        if !model.limits.isEmpty { Text("Subscription limits").partHeading().padding(.top, 8) }
        ForEach(model.limits.prefix(12)) { l in
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text(l.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); if let t = l.full { Text(clock(t)).foregroundStyle(p.quiet).fixedSize() } }
                Text(l.words(now: Int(Date().timeIntervalSince1970), clock: clock)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
        }
    }
    private func clock(_ t: Int) -> String { Moment.clock(Date(timeIntervalSince1970: Double(t))) }
    @ViewBuilder private var sessions: some View {
        if model.stories.isEmpty { Text("No session reported in this time. Agents → Setup says how to connect one.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
        ForEach(model.stories.prefix(30)) { s in
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text(s.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(Insight.span(max(60, s.to - s.from))).foregroundStyle(p.quiet).fixedSize() }
                Text(s.words).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
        }
    }
}
