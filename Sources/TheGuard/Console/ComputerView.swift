import SwiftUI
import TheGuardCore

/// What this Mac is like, looked at by itself while the console is on screen, unless the person turned that off. Forgotten when TheGuard closes.
/// The same page is in `portable/src/ui/computer.rs`.
@MainActor final class ComputerLook: ObservableObject {
    @Published private(set) var rows: [Conditions.Row] = []
    @Published private(set) var at: Date?
    @Published private(set) var busy = false
    private let demo: Bool
    private var tools = Date.distantPast
    init(demo: Bool) { self.demo = demo; if demo { rows = Conditions.sample.all; at = Date() } }

    var matters: Int { rows.filter(\.matters).count }
    func look() {
        guard !demo, !busy else { return }; busy = true
        Task { let r = await Task.detached(priority: .utility) { Conditions.look().all }.value; rows = r; at = Date(); busy = false }
    }
    /// Called again and again while someone could be looking.
    func keepLooking() {
        guard !demo else { return }
        if Prefs.checkComputer { look() }
        if MCPSetup.available, Date().timeIntervalSince(tools) >= 600 { tools = Date(); MCPSetup.shared.run(.inventory) }
    }
}

extension MCPProfile {
    /// The inventory's word for it, in the person's.
    var says: String { ["Registered": "Connected", "Ready": "Not connected", "Other command": "Connected to another copy", "Custom entry": "Set up by hand", "Disabled": "Turned off there", "Check profile": "Its settings can\u{2019}t be read"][status] ?? status }
}

/// Asked once, for people who had TheGuard before it connected tools at the start. Whatever the answer, it isn't asked again.
private struct ToolOffer: View {
    let watch: Watch
    var small = false
    @ObservedObject private var setup = MCPSetup.shared
    @AppStorage("toolsOffered") private var offered = false
    @AppStorage("agentsShare") private var share = true
    @Environment(\.palette) private var p
    var body: some View {
        let new = (watch.demo ? MCPProfile.sample : setup.profiles).filter(\.canAdd).map(\.name)
        if !offered, share, !setup.busy, !new.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Connect \(Words.list(new)) to TheGuard?").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                if !small { Text("They can then ask for memory and take turns. TheGuard adds one entry to each tool\u{2019}s own settings file. They can\u{2019}t see your history, and you can disconnect them here.").font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Button("Connect") { answer(true) }.buttonStyle(PillButton(prominent: true)).accessibilityIdentifier("console.offer.yes")
                    Button("No thanks") { answer(false) }.buttonStyle(PillButton()).accessibilityIdentifier("console.offer.no")
                }
            }.accessibilityElement(children: .contain)
        }
    }
    private func answer(_ yes: Bool) { guard !watch.demo else { return }; offered = true; if yes { setup.run(.register) } }
}

/// On the Now page: one line that leads to the page, and the offer while it is open.
struct ComputerStrip: View {
    let watch: Watch, asks: Bool      // the offer waits while an agent needs the person
    @ObservedObject private var look: ComputerLook
    @Environment(\.palette) private var p
    init(watch: Watch, asks: Bool) { self.watch = watch; self.asks = asks; look = watch.computer }
    var body: some View {
        if asks { ToolOffer(watch: watch, small: true) }
        let n = look.matters, note = look.rows.isEmpty ? "" : n == 0 ? "Fine" : "\(n) to look at"
        Button { watch.openComputer() } label: {
            HStack(spacing: 5) {
                Text("This computer").fontWeight(.semibold); Spacer(minLength: 6)
                if n > 0 { Image(systemName: Rag.amber.symbol).font(.system(size: 8)).foregroundStyle(p.heavy) }
                Text(note).foregroundStyle(n > 0 ? p.heavy : p.quiet)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.quiet)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).tabbed { watch.openComputer() }.accessibilityLabel("This computer. \(note)").accessibilityIdentifier("console.computer")
    }
}

struct ComputerView: View {
    let watch: Watch
    @ObservedObject private var look: ComputerLook
    @ObservedObject private var setup = MCPSetup.shared
    @AppStorage("checkComputer") private var itself = true
    @AppStorage("agentsShare") private var share = true
    @State private var said = false
    @State private var seen = false
    @State private var engines: [ContainerEngine]?
    @Environment(\.palette) private var p
    init(watch: Watch) { self.watch = watch; look = watch.computer; if watch.demo { _engines = State(initialValue: [.sample]) } }

    private static let numbers = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
    private var title: String {
        let n = look.matters; if look.rows.isEmpty { return "This computer" }; if n == 0 { return "Nothing here slows your agents" }
        return (n <= 9 ? Self.numbers[n - 1] : "\(n)") + (n == 1 ? " thing" : " things") + " can slow your agents"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 29, weight: .light)).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    Text(look.at.map { "Looked at \(when($0)). It stays on this Mac, and is forgotten when TheGuard closes." } ?? "TheGuard hasn\u{2019}t looked yet.").font(.system(size: 14)).foregroundStyle(p.quiet)
                }
                Spacer(minLength: 12)
                Button(look.busy ? "Looking…" : "Look again") { look.look() }.buttonStyle(PillButton()).disabled(look.busy || watch.demo).padding(.top, 6)
            }.padding(.horizontal, 40).padding(.top, 20).padding(.bottom, 10)
            ScrollView {
                HStack(alignment: .top, spacing: 36) {
                    VStack(alignment: .leading, spacing: 18) { checks; Divider(); tools; Divider(); choice; Divider(); ContainersView(engines: engines ?? [], looked: engines != nil) }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 18) { parts }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 40).padding(.vertical, 12)
            }
        }.background(Seen { seen = $0; watch.liveOpen = $0 }).task {
            guard !watch.demo else { return }
            while !Task.isCancelled {
                if seen { let roots = watch.feed.roots; engines = await Task.detached(priority: .utility) { Workload.engines(roots: roots) }.value }
                try? await Task.sleep(for: .seconds(seen ? 8 : 1))
            }
        }
    }
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
    private func line(_ r: Conditions.Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) { Text(r.name).fontWeight(r.matters ? .medium : .regular); Spacer(minLength: 8); Text(r.is).foregroundStyle(p.quiet).monospacedDigit().multilineTextAlignment(.trailing) }
            if !r.why.isEmpty { Text(r.why).font(.system(size: 12)).foregroundStyle(r.matters ? p.heavy : p.quiet).fixedSize(horizontal: false, vertical: true) }
        }.accessibilityElement(children: .combine)
    }
    @ViewBuilder private var checks: some View {
        let l = look.rows.filter { $0.group == Conditions.checks }
        VStack(alignment: .leading, spacing: 11) {
            Text(Conditions.checks).partHeading()
            if l.isEmpty { quiet("What can slow agents or stop them: power, limits, disk space, a proxy, the clock, changed provider addresses, Intel translation and more.") }
            ForEach(l.filter(\.matters) + l.filter { !$0.matters }) { line($0) }
        }
    }
    @ViewBuilder private var parts: some View {
        let l = look.rows.filter { $0.group != Conditions.checks }, groups = l.reduce(into: [String]()) { if $0.last != $1.group { $0.append($1.group) } }
        ForEach(groups, id: \.self) { g in
            if g != groups.first { Divider() }
            VStack(alignment: .leading, spacing: 11) { Text(g).partHeading(); ForEach(l.filter { $0.group == g }) { line($0) } }
        }
    }
    @ViewBuilder private var tools: some View {
        let all = watch.demo ? MCPProfile.sample : setup.profiles, able = watch.demo || MCPSetup.available
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text("AI tools").partHeading(); Spacer(); if setup.busy { Text("Working…").foregroundStyle(p.quiet) } }
            ToolOffer(watch: watch)
            if said, !setup.busy, !setup.report.isEmpty { Text(setup.report).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            if !able { quiet("Open the installed app to connect your AI tools.") } else if all.isEmpty, !setup.busy { quiet(setup.inventoryError.isEmpty ? "None with a settings file was found." : setup.inventoryError) }
            ForEach(all) { t in
                HStack(spacing: 10) {
                    Text(t.name); Text(t.says).font(.system(size: 12)).foregroundStyle(p.quiet).lineLimit(1); Spacer(minLength: 0)
                    if t.canRemove { Button("Disconnect") { said = true; setup.run(.remove, client: t.name) }.accessibilityLabel("Disconnect \(t.name)") }
                    else if t.canAdd, share { Button("Connect") { said = true; setup.run(.register, client: t.name) }.accessibilityLabel("Connect \(t.name)") }
                }.buttonStyle(PillButton()).disabled(setup.busy || watch.demo).frame(minHeight: 30)
            }
            if !share { quiet("Agents aren\u{2019}t sharing. Turn that on in Settings, AI agents, to connect them.") }
        }
    }
    private var choice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Look by itself", isOn: $itself).toggleStyle(Knob())
            quiet("While the console is open. Nothing is saved or sent, and nothing that tells this Mac from another is read.")
        }
    }
}
