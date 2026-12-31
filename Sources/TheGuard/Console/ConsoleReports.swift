import AppKit
import SwiftUI
import TheGuardCore

/// The week as one line, and what broke it.
struct ConsoleReports: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    @Environment(\.palette) private var p

    var body: some View {
        let s = Words.summary(model.reports), week = model.crashDays
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.loaded ? s.title + " this week" : "Reading reports…").font(.system(size: 30, weight: .light)).tracking(-0.6).accessibilityAddTraits(.isHeader)
                Text(model.loaded ? s.body : " ").font(.system(size: 14)).foregroundStyle(p.quiet).lineLimit(1)
            }.padding(.horizontal, 40).padding(.top, 22)
            WeekLine(days: week).padding(.vertical, -30).frame(height: 116).overlay { HStack(spacing: 0) { ForEach((0..<7).reversed(), id: \.self) { n in Color.clear.contentShape(Rectangle()).onTapGesture { pick(n) }.help(says(n, week[n])) } } }.accessibilityHidden(true)
            HStack(alignment: .top, spacing: 0) { ForEach((0..<7).reversed(), id: \.self) { day($0, week[$0]).frame(maxWidth: .infinity) } }
            HStack(alignment: .top, spacing: 44) {
                ScrollView { list.padding(2) }.frame(width: 334)
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.padding(.top, 14).padding(.leading, 26).padding(.trailing, 40)
        }.frame(maxHeight: .infinity, alignment: .top)
    }
    private func pick(_ n: Int) { model.day = model.day == n ? nil : n }
    private func date(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: -n, to: Date())! }
    private func says(_ n: Int, _ d: CrashDay?) -> String { date(n).formatted(.dateTime.weekday(.wide)) + ": " + (d ?? CrashDay()).words }
    /// The day, and under it what crashed, so every mark on the line is named.
    private func day(_ n: Int, _ d: CrashDay?) -> some View {
        let on = model.day == n
        return VStack(spacing: 0) {
            Button { pick(n) } label: { HStack(spacing: 5) { if d?.whole == true { Image(systemName: "octagon.fill").font(.system(size: 10)).foregroundStyle(p.veryHeavy) }; Text(n == 0 ? "Today" : date(n).formatted(.dateTime.weekday(.abbreviated))) } }.buttonStyle(QuietButton(on: on, quiet: !on && d == nil, height: 30, side: 14))
                .help(says(n, d)).accessibilityLabel(says(n, d)).accessibilityAddTraits(on ? .isSelected : [])
            VStack(spacing: 1) { if let m = d?.macWords { Text(m).foregroundStyle(p.ink) }; if let a = d?.appWords { Text(a).foregroundStyle(p.quiet) } }
                .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 30, alignment: .top).accessibilityHidden(true)
        }
    }

    // MARK: the list

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.important.isEmpty { Text(model.loaded ? (model.day == nil ? "No crashes this week." : "No crashes that day.") : "").font(.system(size: 14)).padding(.horizontal, 12).padding(.vertical, 10) }
            ForEach(model.important) { g in
                ReportRow(name: g.latest.kind == .appCrash ? "\(g.latest.name) crashed" : Words.explain(g).title, when: Moment.clock(ConsoleModel.time(g.latest)) + (g.all.count > 1 ? ", " + Words.times(g.all.count) : ""), on: model.current?.id == g.id) { model.picked = g.id }.modifier(ReportActs(d: g.latest, watch: watch))
            }
            if !model.routine.isEmpty { let n = model.routine.reduce(0) { $0 + $1.all.count }; ReportRow(name: n == 1 ? "1 routine note" : "\(n) routine notes", when: model.day == nil ? "All week" : "That day", on: model.current == nil) { model.picked = ConsoleModel.notes } }
        }
    }
    @ViewBuilder private var detail: some View {
        if let g = model.current { ReportStory(group: g, watch: watch, same: g.latest.kind == .macCrash ? model.same : nil, before: model.before[g.latest.file]).id(g.id) }
        else if !model.routine.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing went wrong").font(.system(size: 21, weight: .medium)); Text("macOS makes these notes about busy programs. You can ignore them.").font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true)
                ScrollView { VStack(alignment: .leading, spacing: 12) { ForEach(model.routine) { g in let m = Words.explain(g)
                    VStack(alignment: .leading, spacing: 2) { HStack { Text(m.title).fontWeight(.medium); Spacer(); Text(Moment.clock(g.latest.date)).foregroundStyle(p.quiet) }; Text(m.body).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
                        .contentShape(Rectangle()).accessibilityElement(children: .combine).modifier(ReportActs(d: g.latest, watch: watch)) } }.padding(.top, 10).padding(.trailing, 14) }
            }
        }
    }
}
private struct ReportRow: View {
    let name: String, when: String, on: Bool, pick: () -> Void
    @State private var over = false
    @FocusState private var focused: Bool
    @Environment(\.palette) private var p
    var body: some View {
        Button(action: pick) { HStack { Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1); Spacer(minLength: 8); Text(when).foregroundStyle(p.quiet).lineLimit(1).fixedSize() }.padding(.horizontal, 12).frame(height: 40).background(on ? p.wash : over ? p.wash.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.ink, lineWidth: focused ? 2 : 0)).contentShape(Rectangle()) }
            .buttonStyle(.plain).focusable().focusEffectDisabled().focused($focused).onKeyPress(.return) { pick(); return .handled }.onHover { over = $0 }
            .accessibilityLabel(name).accessibilityValue(when).accessibilityIdentifier("console.report").accessibilityAddTraits(on ? .isSelected : [])
    }
}
/// Right-click on a report: ask, show it, copy it.
private struct ReportActs: ViewModifier {
    let d: Diagnostic, watch: Watch
    func body(content: Content) -> some View {
        content.consoleActs(ConsoleMenu.report(agent: ConsoleAsk.first()?.name)) { a in
            switch a.verb { case .ask: if let g = ConsoleAsk.first() { watch.ask(g, ReportStory.question, report: d.file) }
            case .finder: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: d.file)])
            case .copy: let f = d.file; Task { copyText(await ReportStory.read(f, most: 4 << 20)) }
            default: break }
        }
    }
}

/// What happened, whether the Mac was affected, and what to do. The raw report is one click away, and never first.
struct ReportStory: View {
    let group: DiagnosticGroup, watch: Watch
    var same: String?, before: Sample?
    @State var raw = false
    @State private var text = ""
    @Environment(\.palette) private var p
    static let question = Investigate.steps("Look into the crash report in 'reportFile'. What happened, and should I do anything?")
    nonisolated static func read(_ f: String, most: Int) async -> String {
        if f.hasPrefix("/example/") { return "{\"app_name\":\"\((f as NSString).lastPathComponent.prefix { $0 != "-" })\",\"bug_type\":\"309\"}\n[The rest of the report macOS wrote]" }
        guard let h = FileHandle(forReadingAtPath: f), let b = try? h.read(upToCount: most) else { return "This report can't be opened. macOS may have removed it." }
        return String(decoding: b, as: UTF8.self).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "    ") + (b.count == most ? "\n\nThe rest is in the file." : "")
    }
    private var words: Message {
        let m = Words.explain(group), d = group.latest; guard d.kind == .macCrash else { return m }
        let c = Words.crashed(PanicReport(file: d.file, date: ConsoleModel.time(d), process: PanicReport.parse(text, file: d.file, date: d.date)?.process, summary: ""), before: before)
        return Message("Your Mac crashed and restarted", c.body + " One crash is usually a bug in macOS. If it keeps happening, install macOS updates and run Apple Diagnostics." + (same.map { " " + $0 } ?? ""))
    }
    var body: some View {
        let m = words, f = group.latest.file
        VStack(alignment: .leading, spacing: 0) {
            Text(m.title).font(.system(size: 21, weight: .medium)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("console.story")
            Text(m.body).font(.system(size: 14.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 560, alignment: .leading).padding(.top, 8).textSelection(.enabled)
            if group.all.count > 1 { Text("Each time: " + group.all.prefix(6).map { Moment.clock(ConsoleModel.time($0)) }.joined(separator: ", ") + (group.all.count > 6 ? ", and earlier" : "")).foregroundStyle(p.quiet).lineLimit(2).padding(.top, 6) }
            HStack(spacing: 8) {
                Investigate(watch: watch, topic: Self.question, about: group.latest.name, report: f, prominent: true)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) }.buttonStyle(PillButton())
                Button(raw ? "Hide technical details" : "Technical details") { raw.toggle() }.buttonStyle(QuietButton(height: 30, side: 12)).accessibilityIdentifier("console.raw")
            }.padding(.top, 18)
            if raw { ScrollView { Text(text).font(.system(size: 11.5, design: .monospaced)).lineSpacing(2).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 14) }.background(p.deep, in: RoundedRectangle(cornerRadius: 10)).padding(.vertical, 18).accessibilityLabel("The report macOS wrote") }
        }.task(id: f) { text = await Self.read(f, most: 40_000) }
    }
}

/// Seven days as one line. It breaks, and the ends curl back, only on a day the whole Mac went down. An app crash is a dip in a line that holds.
struct WeekLine: View {
    let days: [Int: CrashDay]                    // days back from today
    @State private var began = Date()
    @State private var done = false
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: done || still || days.isEmpty)) { t in
            Sketch { c, size in
                let a = done || still ? 9 : t.date.timeIntervalSince(began), y = size.height * 0.5, col = size.width / 7
                var steady = Path(), on = false
                for i in 0..<7 { let x = Double(i) * col, d = days[6 - i]
                    if d?.whole == true {
                        on = false
                        for from in [x, x + col] { c.stroke(Self.curl(from: from, to: x + col / 2, y: y, age: a), with: .color(p.veryHeavy), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)) }
                        continue
                    }
                    if !on { steady.move(to: CGPoint(x: x, y: y)); on = true }
                    if let d, d.apps > 0 { for q in Self.dip(at: x + col / 2, y: y, age: a) { steady.addLine(to: q) } }
                    steady.addLine(to: CGPoint(x: x + col, y: y))
                }
                c.stroke(steady, with: .color(p.strong), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
            }
        }.task(id: days) { began = Date(); done = false; try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { done = true } }
    }
    /// Where an app crashed: the line gives a little, swings, and holds.
    static func dip(at x: Double, y: Double, age a: Double) -> [CGPoint] {
        let deep = 11 * (min(1, a * 5) + exp(-a * 1.9) * sin(a * 17) * 0.6)
        return (-20...20).map { i in let u = Double(i) / 20; return CGPoint(x: x + u * 20, y: y + deep * pow(cos(u * .pi / 2), 2)) }
    }
    /// From a steady point to a broken end, `age` seconds after it broke.
    static func curl(from x0: Double, to x1: Double, y y0: Double, age a: Double) -> Path {
        let s = x1 > x0 ? 1.0 : -1, len = abs(x1 - x0) - 3, tail = min(len * 0.8, 120), k = min(1, a * 5), wob = exp(-a * 1.9) * sin(a * 17), n = 90
        var x = x0, y = y0, p = Path(); p.move(to: CGPoint(x: x, y: y))
        for i in 1...n { let u = max(0, (len * Double(i) / Double(n) - (len - tail)) / tail), th = u * u * (4.6 + wob * 3) * k + wob * 0.12 * sin(.pi * Double(i) / Double(n)); x += s * cos(th) * len / Double(n); y += s * sin(th) * len / Double(n); p.addLine(to: CGPoint(x: x, y: y)) }
        return p
    }
}
