import AppKit
import Charts
import TheGuardCore
import SwiftUI

extension Diagnostic.Kind {
    var symbol: String {
        switch self {
        case .macCrash: return "exclamationmark.octagon.fill"; case .outOfMemory: return "memorychip"; case .appCrash: return "xmark.app.fill"
        case .hiccup: return "bandage"; case .overLimit: return "memorychip"; case .heavyDisk: return "internaldrive"; case .heavyProcessor: return "cpu"
        case .restart: return "arrow.counterclockwise"; case .other: return "doc.text" }
    }
    var color: Color { self == .macCrash ? .red : matters ? .orange : .secondary }
}

@MainActor final class ConsoleModel: ObservableObject {
    @Published var reports: [Diagnostic] = []
    @Published var samples: [Sample] = []
    @Published var hours = 1.0 { didSet { load() } }
    @Published var picked: DiagnosticGroup.ID?
    @Published var loaded = false
    private let folder: URL?
    init(folder: URL?) { self.folder = folder }
    var important: [DiagnosticGroup] { DiagnosticGroup.from(reports.filter { $0.kind.matters }) }
    var routine: [DiagnosticGroup] { DiagnosticGroup.from(reports.filter { !$0.kind.matters }) }
    var current: DiagnosticGroup? { (important + routine).first { $0.id == picked } }

    func load() {
        guard let folder else { return }
        let since = Date().addingTimeInterval(-hours * 3600)
        Task.detached(priority: .userInitiated) {
            let r = Diagnostic.all(since: Date().addingTimeInterval(-7 * 86_400)), s = Recorder(folder: folder).samples(since: since)
            await MainActor.run { self.reports = r; self.samples = s; self.loaded = true; if self.current == nil { self.picked = (self.important + self.routine).first?.id } }
        }
    }
}

struct ConsoleView: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @State var tab = 0
    @State private var showRoutine = false
    var body: some View {
        let s = tab == 2 ? Message("What your Mac has been doing", "Recorded on this Mac, and kept for a few days.") : tab == 0 ? Words.headline(watch.level, paused: watch.paused.count, busy: watch.busyNow) : Words.summary(model.reports), ready = tab != 1 || model.loaded
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ready ? s.title + (tab == 1 ? " in the past week" : "") : "Reading reports…").font(.system(size: 18, weight: .semibold))
                    Text(ready ? s.body : " ").font(.system(size: 13)).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Picker("View", selection: $tab) { Text("Live").tag(0); Text("Reports").tag(1); Text("Timeline").tag(2) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if tab != 0 { Button { model.load() } label: { Image(systemName: "arrow.clockwise") }.help("Read again").accessibilityLabel("Read again") }
            }.padding(20)
            Divider()
            if tab == 0 { LiveView(watch: watch) } else if tab == 1 { reports } else { timeline }
        }.frame(minWidth: 780, minHeight: 500).background(Color(nsColor: .windowBackgroundColor))
    }

    private var reports: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    header("Worth knowing")
                    if model.important.isEmpty { Text("Nothing this week.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 8) }
                    ForEach(model.important) { row($0) }
                    Button { showRoutine.toggle() } label: {
                        HStack { header("Routine notes (\(model.routine.count))"); Spacer(); Image(systemName: showRoutine ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.trailing, 10) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.top, 8).accessibilityHint(showRoutine ? "Hides them" : "Shows them")
                    if showRoutine { ForEach(model.routine) { row($0) } }
                }.padding(10)
            }.frame(width: 300)
            Divider()
            if let g = model.current { ReportDetail(group: g, watch: watch).id(g.id) } else { Color.clear }
        }
    }
    private func header(_ s: String) -> some View { Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6).accessibilityAddTraits(.isHeader) }
    private func row(_ g: DiagnosticGroup) -> some View {
        let on = model.picked == g.id
        return Button { model.picked = g.id } label: {
            HStack(spacing: 10) {
                Image(systemName: g.latest.kind.symbol).foregroundStyle(g.latest.kind.color).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Words.explain(g).title).font(.system(size: 13, weight: g.latest.kind.matters ? .medium : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(when(g.latest.date) + (g.all.count > 1 ? ", \(g.all.count) in all" : "")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(on ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Period", selection: $model.hours) { Text("Hour").tag(1.0); Text("Day").tag(24.0); Text("Three Days").tag(72.0) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            let v = model.samples.filter { $0.e == nil }, thin = Self.thin(v)
            if thin.count < 2 {
                Text("Nothing recorded for this period yet.").foregroundStyle(.secondary); Spacer()
            } else {
                chart("Memory used", thin, \.m, .blue); chart("Processor", thin, \.c, .teal); chart("Graphics", thin, \.g, .indigo)
                let e = model.samples.filter { $0.e != nil }.suffix(4)
                if !e.isEmpty { VStack(alignment: .leading, spacing: 4) { ForEach(Array(e.enumerated()), id: \.offset) { _, x in Text("\(when(x.date))  \(x.e!)").font(.system(size: 12)).foregroundStyle(.secondary) } } }
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    /// At most 300 points, keeping the highest value in each slice so a spike is never hidden.
    static func thin(_ v: [Sample]) -> [Sample] {
        let n = max(1, v.count / 300)
        return stride(from: 0, to: v.count, by: n).map { i in
            let s = v[i..<min(v.count, i + n)]; var o = s.first!
            o.m = s.map(\.m).max()!; o.c = s.map(\.c).max()!; o.g = s.map(\.g).max()!; return o
        }
    }
    private func chart(_ n: String, _ v: [Sample], _ k: KeyPath<Sample, Int>, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(n).font(.system(size: 12, weight: .medium)); Spacer(); Text("highest \(v.map { $0[keyPath: k] }.max()!)%").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit() }
            Chart(Array(v.enumerated()), id: \.offset) { _, s in
                AreaMark(x: .value("Time", s.date), y: .value(n, s[keyPath: k])).foregroundStyle(c.opacity(0.18))
                LineMark(x: .value("Time", s.date), y: .value(n, s[keyPath: k])).foregroundStyle(c).lineStyle(.init(lineWidth: 1.5))
            }.chartYScale(domain: 0...100).chartYAxis { AxisMarks(values: [0, 50, 100]) }.frame(minHeight: 70)
        }
    }
}

@MainActor func when(_ d: Date) -> String {
    d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).month().day().hour().minute())
}

struct ReportDetail: View {
    let group: DiagnosticGroup
    let watch: Watch
    @State private var text = ""
    @State private var index = 0
    var body: some View {
        let m = Words.explain(group), d = group.all[min(index, group.all.count - 1)]
        VStack(alignment: .leading, spacing: 12) {
            Text(m.title).font(.system(size: 17, weight: .semibold))
            Text(m.body).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if group.all.count > 1 {
                    Picker("Report", selection: $index) { ForEach(group.all.indices, id: \.self) { Text(when(group.all[$0].date)).tag($0) } }.labelsHidden().fixedSize()
                } else { Text(when(d.date)).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                AskMenu(watch: watch, topic: "Look into the report at 'reportFile'. What happened, and should I do anything?", report: d.file)
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: d.file)]) }
            }
            ScrollView { Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Full report")
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: d.file) {
            let f = d.file
            if f.hasPrefix("/example/") { text = "panic(cpu 1 caller 0x1234): Example report\n\nPanicked task 0x5678: 10 pages, 3 threads: pid 99: Example"; return }
            text = await Task.detached { () -> String in
                guard let h = FileHandle(forReadingAtPath: f), let b = try? h.read(upToCount: 60_000) else { return "This report can't be opened. macOS may have removed it." }
                return String(decoding: b, as: UTF8.self).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "    ") + (b.count == 60_000 ? "\n\nThe rest is in the file." : "")
            }.value
        }
    }
}
