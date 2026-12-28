import SwiftUI
import TheGuardCore

/// Write it here, send it on GitHub, and see here what came of it. Presented at the menu bar or over the console.
struct FeedbackPanel: View {
    @ObservedObject var desk: FeedbackDesk
    @Environment(\.palette) private var p
    static let size = CGSize(width: 390, height: 560)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                tab("New", .new); tab("Yours", .yours); Spacer()
                if desk.tab == .yours {
                    Button("Refresh") { Task { await desk.ask() } }.buttonStyle(QuietButton(quiet: true)).disabled(desk.looking == .asking)
                } else {
                    Button("Copy report") {
                        let b = desk.note.boxes
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString([b.what, b.details, b.code].joined(separator: "\n\n"), forType: .string)
                    }.buttonStyle(QuietButton(quiet: true)).disabled(desk.empty || desk.preparing)
                }
                Button(action: desk.close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(QuietButton(quiet: true)).tabbed(desk.close).keyboardShortcut(.cancelAction).accessibilityLabel("Close feedback")
            }.padding(.leading, -10).padding(.trailing, -8)
            if desk.tab == .yours { FeedbackYours(desk: desk) } else if desk.preview { FeedbackPreview(desk: desk) } else { FeedbackWriting(desk: desk) }
        }
        .padding(.horizontal, 20).padding(.vertical, 18).frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .font(.system(size: 14)).background(RoundedRectangle(cornerRadius: 14).fill(p.ground).shadow(color: .black.opacity(0.24), radius: 20, y: 10)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(p.edge, lineWidth: 1))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if desk.showing && desk.tab == .yours { desk.look() }
        }
        .alert("Couldn’t open GitHub", isPresented: $desk.browserFailed) { Button("OK") {} } message: { Text("Your report is still here. Check your default browser and try again.") }
        .accessibilityElement(children: .contain).accessibilityLabel("Feedback").accessibilityIdentifier("feedback")
    }
    private func tab(_ name: String, _ t: FeedbackDesk.Tab) -> some View {
        let on = desk.tab == t, go = { desk.tab = t }
        return Button(action: go) { Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(on ? p.ink : p.quiet) }.buttonStyle(QuietButton(height: 30)).tabbed(go).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A switch with a name and what it adds.
private struct FeedbackSwitch: View {
    let name, note: String
    @Binding var on: Bool
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) { Text(name); Text(note).font(.system(size: 13)).foregroundStyle(p.quiet).lineLimit(1) }.accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(name, isOn: $on).labelsHidden().toggleStyle(LineSwitch()).tabbed { on.toggle() }.accessibilityHint(note)
        }.frame(minHeight: 48)
    }
}

private struct FeedbackWriting: View {
    @ObservedObject var desk: FeedbackDesk
    @FocusState private var typing: Bool
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kinds.padding(.top, 14)
            box.padding(.top, 12)
            ZStack(alignment: .leading) { Color.clear; under }.frame(height: 48)
            FeedbackSwitch(name: "Version and system", note: desk.systemLine, on: $desk.system)
            FeedbackSwitch(name: "The last hour", note: "Memory and work, without app names", on: $desk.hour)
            FeedbackSwitch(name: "Include 7-day summary", note: desk.preparing ? "Preparing local summary…" : "Recognized apps, usage and hardware", on: $desk.week)
            Button("See exactly what goes") { desk.preview = true }.buttonStyle(QuietButton(quiet: true)).tabbed { desk.preview = true }.disabled(desk.empty || desk.preparing).opacity(desk.empty ? 0.5 : 1).padding(.leading, -10).padding(.top, 2)
            Spacer(minLength: 0)
            Text("GitHub opens with this filled in. You send it with your own account, and anyone can read it.").font(.system(size: 13)).lineSpacing(1).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            SendButton(desk: desk)
        }.task { typing = true }
    }
    private var kinds: some View {
        HStack(spacing: 2) { ForEach(FeedbackKind.allCases, id: \.self) { k in
            let on = desk.kind == k, go = { desk.kind = k }
            Button(action: go) { Text(k.title).font(.system(size: 13.5, weight: on ? .medium : .regular)).frame(maxWidth: .infinity).frame(height: 30).foregroundStyle(on ? p.ink : p.quiet).background(on ? p.card : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }
                .buttonStyle(.plain).tabbed(go).accessibilityAddTraits(on ? .isSelected : [])
        } }.padding(3).background(p.deep, in: RoundedRectangle(cornerRadius: 10)).accessibilityElement(children: .contain).accessibilityLabel("What it is")
    }
    private var box: some View {
        TextEditor(text: $desk.text).font(.system(size: 14)).scrollContentBackground(.hidden).focused($typing).padding(.horizontal, 9).padding(.vertical, 12).frame(height: 84)
            .background(p.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topLeading) { if desk.text.isEmpty { Text(desk.kind.asks).foregroundStyle(p.quiet).padding(.horizontal, 14).padding(.vertical, 12).allowsHitTesting(false).accessibilityHidden(true) } }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.ink.opacity(0.5), lineWidth: typing ? 1 : 0)).accessibilityLabel(desk.kind.asks)
    }
    /// Under the box: who wrote it, or that someone may have said it already.
    @ViewBuilder private var under: some View {
        if let code = desk.reading, let who = desk.book[code]?.note.agent {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) { Text("\(who) wrote this").lineLimit(1); Text("Change anything you like").font(.system(size: 13)).foregroundStyle(p.quiet) }; Spacer(minLength: 0)
                Button("Don\u{2019}t send") { desk.decline(code) }.buttonStyle(PillButton()).tabbed { desk.decline(code) }
            }
        } else if let same = desk.same {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) { Text("Someone may have said this").font(.system(size: 13)).foregroundStyle(p.quiet); Text(same.title).lineLimit(1) }.accessibilityElement(children: .combine); Spacer(minLength: 0)
                Button(desk.joined ? "Following" : "Me too", action: desk.meToo).buttonStyle(PillButton()).tabbed(desk.meToo).fixedSize().help("Opens it on GitHub, and follows it here")
            }
        }
    }
}

private struct SendButton: View {
    @ObservedObject var desk: FeedbackDesk
    @Environment(\.palette) private var p
    @Environment(\.isFocused) private var focused
    var body: some View {
        Button(action: desk.send) {
            Text(desk.week && !desk.preview ? "Review public report" : "Continue on GitHub").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 38)
                .foregroundStyle(desk.empty ? p.quiet : p.ground).background(desk.empty ? p.wash : p.ink, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(desk.empty || desk.preparing).tabbed(desk.send).keyboardShortcut(.return, modifiers: .command)
    }
}

/// Word for word, box by box, as GitHub's page will have it.
private struct FeedbackPreview: View {
    @ObservedObject var desk: FeedbackDesk
    @Environment(\.palette) private var p
    var body: some View {
        let n = desk.note, b = n.boxes
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    part("Title", n.title); part(n.kind.asks, b.what); if !b.details.isEmpty { part("Details", b.details) }; part("Code", b.code)
                    if n.text.trimmingCharacters(in: .whitespacesAndNewlines) != desk.text.trimmingCharacters(in: .whitespacesAndNewlines) { Text("GitHub takes only so much this way, so the end is cut. You can add the rest there.").font(.system(size: 13)).foregroundStyle(p.quiet) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }.background(p.deep, in: RoundedRectangle(cornerRadius: 10)).padding(.top, 14).padding(.bottom, 12)
            Text(desk.week ? "Public on GitHub under your account. Check the app list and remove personal details from your text." : "Nothing else is added. The code is how TheGuard finds it again.").font(.system(size: 13)).foregroundStyle(p.quiet).padding(.bottom, 12)
            HStack(spacing: 8) { Button("Back") { desk.preview = false }.buttonStyle(PlainButton()).tabbed { desk.preview = false }; SendButton(desk: desk) }
        }
    }
    private func part(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.system(size: 12.5)).foregroundStyle(p.quiet); Text(text).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine)
    }
}

private struct FeedbackYours: View {
    @ObservedObject var desk: FeedbackDesk
    @State private var lines = LineModel()
    @State private var seen = false
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if desk.book.reports.isEmpty {
                Text("Nothing yet. What you send shows here, with what came of it.").foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 22); Spacer()
            } else {
                ScrollView { LazyVStack(alignment: .leading, spacing: 0) { ForEach(desk.book.reports) { row($0) } }.padding(.top, 10) }.scrollIndicators(.automatic)
            }
            if let f = foot { Text(f).font(.system(size: 13)).foregroundStyle(p.quiet).padding(.top, 8) }
        }.background(Seen { seen = $0 })
    }
    private var foot: String? {
        switch desk.looking { case .asking: return "Asking GitHub…"; case .unreachable: return "Couldn\u{2019}t reach GitHub." + (desk.book.looked.map { " Last asked \(when($0))." } ?? ""); case .idle: return desk.book.looked.map { "Asked GitHub at \(when($0))." } }
    }
    private func row(_ r: FeedbackReport) -> some View {
        let s = r.status, by = r.note.agent.map { "Written by \($0). " + (s == .asked || s == .declined ? "" : "You approved it.") } ?? (r.joined == true ? "You said the same." : nil)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(r.title).fontWeight(.medium).lineLimit(2)
                LineField(lines: line(r), model: lines, visible: seen && s == .working).frame(height: 24).padding(.vertical, 2)
                Text(s.words(mine: Watch.version) + ".").font(.system(size: 13))
                if let l = r.latest { Text("\u{201C}\(l)\u{201D}").font(.system(size: 13)).foregroundStyle(p.quiet).lineLimit(4).padding(.top, 2) }
                if let by { Text(by.trimmingCharacters(in: .whitespaces)).font(.system(size: 13)).foregroundStyle(p.quiet).padding(.top, 2) }
            }.accessibilityElement(children: .combine)
            HStack(spacing: 2) {
                if s == .asked { act("Read it") { desk.read(r.id) }; act("Don\u{2019}t send") { desk.decline(r.id) } }
                else if s == .waiting { act("Open it again") { desk.again(r) }; act("Remove") { desk.remove(r) } }
                else if s == .declined || s == .gone { act("Remove") { desk.remove(r) } }
                else { act("See it on GitHub") { desk.see(r) }; if s.ended { act("Remove") { desk.remove(r) } } }
            }.padding(.leading, -10).padding(.top, 2)
        }.padding(.top, 12).padding(.bottom, 8)
    }
    private func act(_ t: String, _ go: @escaping () -> Void) -> some View { Button(t, action: go).buttonStyle(QuietButton(quiet: true)).tabbed(go) }
    /// It fills as the report moves along.
    private func line(_ r: FeedbackReport) -> [LineSpec] {
        let end = 3 + 344 * r.status.along, y = 12.0
        var l = [LineSpec(id: r.id + "a", from: CGPoint(x: 3, y: y), to: CGPoint(x: 347, y: y), width: 1, color: p.line)]
        if r.status.along > 0 { l.append(LineSpec(id: r.id + "b", from: CGPoint(x: 3, y: y), to: CGPoint(x: end, y: y), width: 3.4, color: p.strong, swing: r.status == .working ? 2.2 : 0)) }
        return l
    }
}
