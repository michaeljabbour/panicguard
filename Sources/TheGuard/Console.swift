import AppKit
import Charts
import SwiftUI
import TheGuardCore

extension Diagnostic.Kind {
    var symbol: String {
        switch self {
        case .macCrash: return "exclamationmark.octagon.fill"; case .outOfMemory: return "memorychip"; case .appCrash: return "xmark.app.fill"
        case .hiccup: return "bandage"; case .overLimit: return "memorychip"; case .heavyDisk: return "internaldrive"; case .heavyProcessor: return "cpu"
        case .restart: return "arrow.counterclockwise"; case .other: return "doc.text" }
    }
    var color: Color { self == .macCrash ? .red : matters ? .orange : .secondary }
}
extension Trend.Kind {
    var symbol: String { switch self { case .crash: return "exclamationmark.octagon.fill"; case .memory: return "memorychip"; case .growing: return "chart.line.uptrend.xyaxis"; case .heat: return "thermometer.high"; case .cpu: return "cpu"; case .gpu: return "display"; case .calm: return "checkmark.circle.fill" } }
    var color: Color { switch self { case .crash: return .red; case .memory, .heat: return .orange; case .growing: return .blue; case .cpu: return .teal; case .gpu: return .indigo; case .calm: return .green } }
}

@MainActor final class ConsoleModel: ObservableObject {
    enum Period: Double, CaseIterable, Identifiable { case hour = 1, day = 24, three = 72; var id: Double { rawValue }; var name: String { self == .hour ? "Hour" : self == .day ? "Day" : "3 Days" } }
    @Published var reports: [Diagnostic] = []
    @Published var points: [Sample] = []                 // thinned for drawing
    @Published var trends: [Trend] = []
    @Published var began: Date?                          // when the record starts, if that's inside the period
    @Published var range = Date().addingTimeInterval(-3600)...Date()
    @Published var period = Period.hour { didSet { if period != oldValue { load(history: true) } } }
    @Published var picked: DiagnosticGroup.ID?
    @Published var day: Int?                             // a day chosen in the week strip, counted back from today
    @Published var same: String?
    @Published var loaded = false
    private let folder: URL?
    private var turn = 0
    init(folder: URL?) { self.folder = folder }

    private var shown: [Diagnostic] { day == nil ? reports : reports.filter { Self.back($0.date) == day } }
    var important: [DiagnosticGroup] { DiagnosticGroup.from(shown.filter { $0.kind.matters }) }
    var routine: [DiagnosticGroup] { DiagnosticGroup.from(shown.filter { !$0.kind.matters }) }
    var current: DiagnosticGroup? { (important + routine).first { $0.id == picked } ?? important.first ?? routine.first }
    static func back(_ d: Date) -> Int { let c = Calendar.current; return c.dateComponents([.day], from: c.startOfDay(for: d), to: c.startOfDay(for: Date())).day ?? 0 }

    func load(history only: Bool = false) {
        guard let folder else { return }
        turn += 1; let mine = turn, hours = period.rawValue, old = reports
        Task.detached(priority: .userInitiated) {
            let r = only ? old : Diagnostic.all(since: Date().addingTimeInterval(-7 * 86_400)), now = Date(), from = now.addingTimeInterval(-hours * 3600)
            let all = Recorder(folder: folder).samples(since: from), crashes = r.filter { $0.kind == .macCrash }
            let when = crashes.compactMap { PanicReport.time(ofFile: $0.file) ?? $0.date }, t = Trend.find(all, crashes: when), p = Self.thin(all, from: from, to: now)
            let same = PanicReport.compare(crashes.map { (try? String(contentsOfFile: $0.file, encoding: .utf8)).flatMap { PanicReport.fingerprint($0) } })
            await MainActor.run {
                guard mine == self.turn else { return }         // a newer choice was made while this was loading
                self.reports = r; self.points = p; self.trends = t; self.range = from...now; self.same = same; self.loaded = true
                self.began = all.first.flatMap { $0.date.timeIntervalSince(from) > hours * 180 ? $0.date : nil }
            }
        }
    }
    /// At most 240 points at even times, each the highest in its slice, so a spike is never hidden.
    nonisolated static func thin(_ all: [Sample], from: Date, to: Date) -> [Sample] {
        let v = all.filter { $0.e == nil }, w = max(1, to.timeIntervalSince(from) / 240)
        return Dictionary(grouping: v) { Int($0.date.timeIntervalSince(from) / w) }.sorted { $0.key < $1.key }.map { _, s in var o = s[s.count / 2]; o.m = s.map(\.m).max()!; o.c = s.map(\.c).max()!; o.g = s.map(\.g).max()!; o.a = s.last { $0.a != nil }?.a; return o }
    }
}

struct ConsoleView: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @State var tab = 0
    @State private var showRoutine = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.title).font(.system(size: 18, weight: .semibold))
                    Text(title.body).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Picker("View", selection: $tab.animation(still ? nil : .easeInOut(duration: 0.22))) { Text("Live").tag(0); Text("Reports").tag(1); Text("Timeline").tag(2) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            ZStack {
                switch tab { case 0: LiveView(watch: watch).transition(.opacity); case 1: reports.transition(.opacity); default: TimelineTab(model: model, watch: watch).transition(.opacity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(minWidth: 820, minHeight: 560).background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: tab) { _, t in if t != 0 { model.load() } }
    }
    private var title: Message {
        switch tab {
        case 0: return Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow)
        case 1: guard model.loaded else { return Message("Reading reports…", " ") }; let s = Words.summary(model.reports); return Message(s.title + " in the past week", s.body)
        default: return Message("What stood out", model.began.map { "Recording began \(when($0))." } ?? "Recorded on this Mac, and kept for a few days.")
        }
    }

    // MARK: reports

    private var reports: some View {
        VStack(spacing: 0) {
            week.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if model.important.isEmpty { Label(model.day == nil ? "No crashes this week" : "No crashes that day", systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary).padding(10) }
                        ForEach(model.important) { row($0) }
                        if !model.routine.isEmpty {
                            Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { showRoutine.toggle() } } label: {
                                HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showRoutine ? 90 : 0)); Text("\(model.routine.count) routine"); Spacer() }
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Notes macOS makes about busy programs. Nothing went wrong.")
                            if showRoutine { ForEach(model.routine) { row($0) } }
                        }
                    }.padding(10)
                }.frame(width: 290)
                Divider()
                if let g = model.current { ReportDetail(group: g, watch: watch, same: g.latest.kind == .macCrash ? model.same : nil).id(g.id).transition(.opacity) } else { Color.clear }
            }
        }
    }

    /// The week at a glance. Each mark is a crash, and a day can be picked.
    private var week: some View {
        HStack(spacing: 6) {
            ForEach((0..<7).reversed(), id: \.self) { n in
                let d = model.reports.filter { ConsoleModel.back($0.date) == n }, mac = d.filter { $0.kind == .macCrash }.count, app = d.filter { $0.kind.matters && $0.kind != .macCrash }.count, on = model.day == n
                let date = Calendar.current.date(byAdding: .day, value: -n, to: Date())!
                Button { withAnimation(still ? nil : .easeInOut(duration: 0.2)) { model.day = on ? nil : n } } label: {
                    VStack(spacing: 6) {
                        Text(n == 0 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11.5, weight: n == 0 || on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
                        HStack(spacing: 3) {
                            ForEach(0..<min(mac, 4), id: \.self) { _ in Image(systemName: "octagon.fill").foregroundStyle(.red) }
                            ForEach(0..<min(app, 6 - min(mac, 4)), id: \.self) { _ in Circle().fill(.orange).frame(width: 7, height: 7) }
                            if mac + app == 0 { Image(systemName: "minus").foregroundStyle(.tertiary) }
                        }.font(.system(size: 10)).frame(height: 12)
                    }.frame(maxWidth: .infinity).padding(.vertical, 7).background(Color.primary.opacity(on ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide))): \(mac) Mac crashes, \(app) app crashes").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    private func row(_ g: DiagnosticGroup) -> some View {
        let on = model.current?.id == g.id
        return Button { withAnimation(still ? nil : .easeInOut(duration: 0.18)) { model.picked = g.id } } label: {
            HStack(spacing: 10) {
                Image(systemName: g.latest.kind.symbol).font(.system(size: 13)).foregroundStyle(g.latest.kind.color).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Words.explain(g).title).font(.system(size: 13, weight: g.latest.kind.matters ? .medium : .regular)).lineLimit(1)
                    Text(when(g.latest.date)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if g.all.count > 1 { Text("\(g.all.count)").font(.system(size: 11, weight: .semibold)).monospacedDigit().padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.1), in: Capsule()).accessibilityLabel("\(g.all.count) times") }
            }.padding(.horizontal, 10).padding(.vertical, 7).background(on ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

@MainActor func when(_ d: Date) -> String {
    d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).month().day().hour().minute())
}

struct ReportDetail: View {
    let group: DiagnosticGroup
    let watch: Watch
    var same: String?
    @State private var text = ""
    @State private var index = 0
    @State private var raw = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let m = Words.explain(group), d = group.all[min(index, group.all.count - 1)]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: d.kind.symbol).font(.system(size: 20)).foregroundStyle(.white).frame(width: 42, height: 42).background((d.kind.matters ? d.kind.color : Color.gray).gradient, in: RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) { Text(m.title).font(.system(size: 18, weight: .semibold)); Text(m.body).font(.system(size: 13.5)).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true) }
                }
                if let same { Label(same, systemImage: "link").font(.system(size: 13)).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10)) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], alignment: .leading, spacing: 10) {
                    fact("When", when(PanicReport.time(ofFile: d.file) ?? d.date)); fact("Times this week", "\(group.all.count)")
                    if let a = d.amount { fact(d.kind == .heavyDisk ? "Written" : "Processor time", a) }
                    if let s = d.span, !d.kind.matters { fact("Over", Words.span(s)) }
                    if d.kind == .macCrash, let r = PanicReport.parse(text, file: d.file, date: d.date), let p = r.process { fact("Running then", p) }
                    if d.program != d.name && d.kind != .macCrash { fact("Program", d.program) }
                    if !d.kind.matters && d.kind != .restart { fact("Did macOS stop it?", d.stopped ? "Yes" : "No") }
                }
                if group.all.count > 1 {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Each time").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(group.all.indices.prefix(30), id: \.self) { i in
                            Button(when(group.all[i].date)) { index = i }.buttonStyle(.plain).font(.system(size: 11.5)).monospacedDigit().padding(.horizontal, 9).padding(.vertical, 5).background(Color.primary.opacity(i == index ? 0.16 : 0.06), in: Capsule())
                        } } }
                    }
                }
                HStack(spacing: 8) {
                    AskMenu(watch: watch, topic: "Look into the report at 'reportFile'. What happened, and should I do anything?", report: d.file)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: d.file)]) }.controlSize(.small)
                    Spacer()
                }
                DisclosureGroup("Technical details", isExpanded: $raw.animation(still ? nil : .snappy(duration: 0.25))) {
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }.controlSize(.small)
                        Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Full report")
                    }.padding(.top, 6)
                }.font(.system(size: 13, weight: .medium))
            }.padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task(id: d.file) {
            let f = d.file
            if f.hasPrefix("/example/") { text = "{\"panicString\": \"panic(cpu 1 caller 0x1234): Example report\\nPanicked task 0x5678: 10 pages, 3 threads: pid 99: Example\\n\"}"; return }
            text = await Task.detached { () -> String in
                guard let h = FileHandle(forReadingAtPath: f), let b = try? h.read(upToCount: 40_000) else { return "This report can't be opened. macOS may have removed it." }
                return String(decoding: b, as: UTF8.self).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "    ") + (b.count == 40_000 ? "\n\nThe rest is in the file." : "")
            }.value
        }
    }
    private func fact(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(k).font(.system(size: 11)).foregroundStyle(.secondary); Text(v).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9)).accessibilityElement(children: .combine)
    }
}

// MARK: timeline

struct TimelineTab: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @State private var at: Date?                 // where the pointer is
    @State private var lit: Trend.ID?            // the trend being pointed at
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(model.trends) { t in
                    Button { lit = lit == t.id ? nil : t.id } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(t.title, systemImage: t.kind.symbol).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(t.kind.color).labelStyle(Tight()).lineLimit(2).multilineTextAlignment(.leading)
                            Text(t.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                        }.padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(t.kind.color.opacity(lit == t.id ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { if $0 { lit = t.id } else if lit == t.id { lit = nil } }.help("Shows where on the charts")
                }
                if model.trends.isEmpty { Text(model.loaded ? "Not enough has been recorded in this period yet." : "Reading…").font(.system(size: 13)).foregroundStyle(.secondary) }
            }.fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("Period", selection: $model.period) { ForEach(ConsoleModel.Period.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(); readout
            }
            chart("Memory", .blue, \.m); chart("CPU", .teal, \.c); chart("GPU", .indigo, \.g)
            if !watch.today.spans.isEmpty { watching }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(still ? nil : .easeInOut(duration: 0.35), value: model.period).animation(still ? nil : .easeInOut(duration: 0.15), value: lit)
    }

    private var near: Sample? { at.flatMap { a in model.points.min { abs($0.date.timeIntervalSince(a)) < abs($1.date.timeIntervalSince(a)) } }.flatMap { abs($0.date.timeIntervalSince(at!)) < model.period.rawValue * 120 ? $0 : nil } }
    @ViewBuilder private var readout: some View {
        if let s = near {
            HStack(spacing: 10) { Text(when(s.date)).fontWeight(.medium); Text("Memory \(s.m)%"); Text("CPU \(s.c)%"); Text("GPU \(s.g)%"); if let b = s.biggest { Text("\(b.name) \(Words.size(UInt64(b.mb) << 20))").foregroundStyle(.secondary) } }.font(.system(size: 12)).monospacedDigit().lineLimit(1)
        } else { Text("Point at a chart for the details").font(.system(size: 12)).foregroundStyle(.tertiary) }
    }

    /// Lines break where nothing was recorded, so a restart looks like a gap and not a straight line.
    private var runs: [(id: Int, points: [Sample])] {
        var r: [[Sample]] = []; let gap = max(120, model.period.rawValue * 3600 / 240 * 3)
        for s in model.points { if let l = r.last?.last, s.date.timeIntervalSince(l.date) <= gap { r[r.count - 1].append(s) } else { r.append([s]) } }
        return r.enumerated().map { ($0.offset, $0.element) }
    }
    private func chart(_ n: String, _ c: Color, _ k: KeyPath<Sample, Int>) -> some View {
        let top = model.points.max { $0[keyPath: k] < $1[keyPath: k] }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) { Text(n).font(.system(size: 12, weight: .semibold)); Text(top.map { "peak \($0[keyPath: k])%" } ?? "").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit() }.frame(width: 72, alignment: .leading)
            Chart {
                ForEach(model.trends.filter { $0.id == lit }) { t in RectangleMark(xStart: .value("From", max(t.from, model.range.lowerBound)), xEnd: .value("To", min(max(t.to, t.from.addingTimeInterval(model.period.rawValue * 20)), model.range.upperBound))).foregroundStyle(t.kind.color.opacity(0.18)) }
                ForEach(runs, id: \.id) { r in ForEach(r.points, id: \.t) { s in
                    AreaMark(x: .value("Time", s.date), y: .value(n, s[keyPath: k]), series: .value("Run", r.id)).foregroundStyle(LinearGradient(colors: [c.opacity(0.3), c.opacity(0.03)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                    LineMark(x: .value("Time", s.date), y: .value(n, s[keyPath: k]), series: .value("Run", r.id)).foregroundStyle(c).lineStyle(.init(lineWidth: 1.6, lineCap: .round)).interpolationMethod(.monotone)
                } }
                ForEach(model.trends.filter { $0.kind == .crash }) { t in RuleMark(x: .value("Crash", t.to)).foregroundStyle(.red).lineStyle(.init(lineWidth: 1.5, dash: [4, 3])) }
                if let t = top, t[keyPath: k] > 0 { PointMark(x: .value("Time", t.date), y: .value(n, t[keyPath: k])).foregroundStyle(c).symbolSize(26) }
                if let s = near { RuleMark(x: .value("Now", s.date)).foregroundStyle(Color.primary.opacity(0.3)); PointMark(x: .value("Time", s.date), y: .value(n, s[keyPath: k])).foregroundStyle(.primary).symbolSize(30) }
            }
            .chartXScale(domain: model.range).chartYScale(domain: 0...100).chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine().foregroundStyle(Color.primary.opacity(0.07)); AxisValueLabel().font(.system(size: 9.5)) } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisGridLine().foregroundStyle(Color.primary.opacity(0.06)); if k == \Sample.g { AxisValueLabel(format: model.period == .three ? .dateTime.weekday(.abbreviated).hour() : .dateTime.hour().minute()).font(.system(size: 10)) } } }
            .chartXSelection(value: $at).frame(minHeight: 54)
        }.accessibilityElement(children: .ignore).accessibilityLabel("\(n), \(top.map { "highest \($0[keyPath: k]) percent at \(when($0.date))" } ?? "nothing recorded")")
    }

    /// Who was watching or listening today, along the same line of time.
    private var watching: some View {
        let s = watch.today.spans.filter { Double($0.to) >= model.range.lowerBound.timeIntervalSince1970 }, w = model.period.rawValue * 12
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) { ForEach([Sense.microphone, .camera, .screen], id: \.self) { u in Label(u == .microphone ? "Mic" : u.rawValue.capitalized, systemImage: u.symbol).labelStyle(Tight()).font(.system(size: 10.5)).foregroundStyle(u.color).frame(maxHeight: .infinity) } }.frame(width: 72, height: 58, alignment: .leading)
            Chart(Array(s.enumerated()), id: \.offset) { _, x in
                BarMark(xStart: .value("From", max(Date(timeIntervalSince1970: Double(x.from)), model.range.lowerBound)), xEnd: .value("To", min(Date(timeIntervalSince1970: max(Double(x.to), Double(x.from) + w)), model.range.upperBound)), y: .value("What", x.uses.rawValue.capitalized), height: 9).foregroundStyle(x.uses.color.gradient).cornerRadius(3)
            }
            .chartXScale(domain: model.range).chartYScale(domain: ["Microphone", "Camera", "Screen"]).chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 58).padding(.trailing, 21)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Who was watching or listening today: " + Set(s.map { "\($0.app), \($0.uses.rawValue)" }).sorted().joined(separator: "; "))
    }
}
private struct Tight: LabelStyle { func makeBody(configuration c: Configuration) -> some View { HStack(alignment: .firstTextBaseline, spacing: 5) { c.icon.font(.system(size: 11)); c.title.foregroundStyle(Color(nsColor: .labelColor)) } } }
