import SwiftUI
import TheGuardCore

/// What this Mac is like, looked at by itself while the console is on screen, unless the person turned that off. Forgotten when TheGuard closes.
/// The same page is in `portable/src/ui/computer.rs`.
@MainActor final class ComputerLook: ObservableObject {
    @Published private(set) var snapshot: Conditions?
    var rows: [Conditions.Row] { snapshot?.all ?? [] }
    @Published private(set) var at: Date?
    @Published private(set) var busy = false
    private let demo: Bool
    private var tools = Date.distantPast
    init(demo: Bool) { self.demo = demo; if demo { snapshot = .sample; at = Date() } }

    var matters: Int { rows.filter(\.matters).count }
    func look() {
        guard !demo, !busy else { return }; busy = true
        Task { let r = await Task.detached(priority: .utility) { Conditions.look() }.value; snapshot = r; at = Date(); busy = false }
    }
    /// Called again and again while someone could be looking.
    func keepLooking() {
        guard !demo else { return }
        if Prefs.checkComputer { look() }
        if MCPSetup.available, Date().timeIntervalSince(tools) >= 600 { tools = Date(); MCPSetup.shared.run(.inventory) }
    }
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
    @AppStorage("checkComputer") private var itself = true
    @State private var seen = false
    @State private var engines: [ContainerEngine]?
    @State private var ports: [OpenPort]?
    @StateObject private var disk = DiskUse()
    @Environment(\.palette) private var p
    init(watch: Watch, showing: String? = nil) { self.watch = watch; look = watch.computer; if let showing { _detail = State(initialValue: showing == "disk" ? .disk : .ports) }; if watch.demo { _engines = State(initialValue: [.sample]); _ports = State(initialValue: PortsView.sample) } }

    private enum Detail { case hardware, disk, ports, containers }
    @State private var detail = Detail.hardware
    @State private var expanded = false
    @State private var explaining = false

    private func part(_ group: String, _ name: String) -> String? {
        look.snapshot?.parts.first { $0.group == group && $0.name == name }?.is
    }

    private var identity: some View {
        HStack(spacing: 14) {
            Image(systemName: look.snapshot?.chargePercent == nil ? "desktopcomputer" : "laptopcomputer")
                .font(.system(size: 35, weight: .light)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(part("Computer", "Model") ?? "This Mac").font(.system(size: 27, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                let info = [part("Processor", "Name"), part("Computer", "Kind of processor"), part("Computer", "System")].compactMap { $0 }
                if !info.isEmpty { Text(info.joined(separator: "  ·  ")).foregroundStyle(p.quiet) }
            }
            Spacer(minLength: 10)
            if let at = look.at { quiet("Checked \(when(at))") }
            Button(look.busy ? "Checking…" : "Check again") { look.look() }
                .buttonStyle(PillButton()).disabled(look.busy || watch.demo)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                identity
                if let snapshot = look.snapshot { ComputerReadings(items: ComputerReading.overview(snapshot)) }
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 20) { LaunchWarnings(watch: watch); checks }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        Segments(options: [(.hardware, "Hardware"), (.disk, "Disk use"), (.ports, "Ports"), (.containers, "Containers")],
                                 picked: $detail, label: "Computer details")
                        switch detail {
                        case .hardware: parts
                        case .disk: DiskView(watch: watch, disk: disk)
                        case .ports: PortsView(ports: ports ?? [], looked: ports != nil)
                        case .containers: ContainersView(engines: engines ?? [], looked: engines != nil)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                choice
            }.frame(maxWidth: 1200).padding(.horizontal, 36).padding(.vertical, 20)
        }.background(Seen { seen = $0; watch.liveOpen = $0 }).task(id: detail) {
            guard !watch.demo else { return }
            while !Task.isCancelled {
                if seen, detail == .containers { let roots = watch.feed.roots; engines = await Task.detached(priority: .utility) { Workload.engines(roots: roots) }.value }
                if seen, detail == .ports { ports = await Task.detached(priority: .utility) { Machine.ports() }.value }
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
    private static let icons = ["Power": "bolt", "Processors": "cpu", "Free disk space": "internaldrive",
                                "Virtual machine": "rectangle.on.rectangle", "Proxy": "network",
                                "AI provider addresses": "globe", "Clock": "clock", "Intel translation": "arrow.left.arrow.right",
                                "Last restart": "arrow.clockwise"]
    private var checks: some View {
        let rows = look.snapshot?.rows ?? [], flagged = rows.filter(\.matters), rest = rows.filter { !$0.matters }
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Text(flagged.isEmpty ? "System checks" : "What could slow your agents")
                    .font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if !flagged.isEmpty {
                    Text("\(flagged.count)").fontWeight(.semibold).foregroundStyle(p.heavy)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(p.heavy.opacity(0.12), in: Capsule())
                }
            }.frame(minHeight: 34)
            if rows.isEmpty {
                quiet(look.busy ? "Checking this Mac…" : "Choose Check again to see memory, power, storage and network checks.")
            }
            ForEach(flagged) { row in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: Self.icons[row.name] ?? "exclamationmark.triangle")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(p.heavy)
                        .frame(width: 22, height: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.name).fontWeight(.semibold).fixedSize()
                            Spacer(minLength: 6)
                            Text(row.is).foregroundStyle(p.heavy).multilineTextAlignment(.trailing)
                        }
                        quiet(row.why)
                    }
                }.accessibilityElement(children: .combine)
            }
            if flagged.isEmpty { ForEach(rest) { line($0) } }
            else if !rest.isEmpty {
                Divider()
                DisclosureGroup("Other checks (\(rest.count))", isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 10) { ForEach(rest) { line($0) } }.padding(.top, 8)
                }.accessibilityIdentifier("computer.otherChecks")
            }
        }
    }

    @ViewBuilder private var parts: some View {
        let data = look.snapshot?.parts ?? []
        if data.isEmpty { quiet("Hardware details appear after the first check.") }
        // Identity and current readings are already above. Keep their explanations available here.
        let overview = data.filter { ($0.group == "Processor" && $0.name == "Work in line") ||
            ($0.group == "Memory" && $0.name == "Available now") }
        let details = data.filter { row in
            switch row.group {
            case "Computer": return !["Model", "System", "Kind of processor"].contains(row.name)
            case "Processor": return !["Name", "Work in line"].contains(row.name)
            case "Memory": return !["Installed", "Available now"].contains(row.name) ||
                (row.name == "Installed" && look.snapshot?.availableMB == nil)
            case "Battery": return row.name != "Charge"
            default: return true
            }
        }
        let groups = details.reduce(into: [String]()) { if $0.last != $1.group { $0.append($1.group) } }
        ForEach(groups, id: \.self) { group in
            let rows = details.filter { $0.group == group }
            VStack(alignment: .leading, spacing: 7) {
                if group != groups.first { Divider() }
                Text(group).partHeading()
                ForEach(rows.indices, id: \.self) { index in line(rows[index]) }
            }
        }
        if !overview.isEmpty {
            DisclosureGroup("How to read the gauges", isExpanded: $explaining) {
                VStack(alignment: .leading, spacing: 10) { ForEach(overview) { line($0) } }.padding(.top, 8)
            }
        }
    }
    private var choice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Check automatically while the console is open", isOn: $itself).toggleStyle(Knob())
            quiet("Checks stay on this Mac. TheGuard forgets them when it closes.")
        }
    }
}
