import SwiftUI
import TheGuardCore

/// Everything the Workload page looks at in one go. It is read while the page is open, and forgotten when it closes.
struct Workload: Equatable {
    var trees: [WorkerTree] = [], tools: [ToolServer] = [], shared: [SharedTool] = [], ports: [OpenPort] = [], engines: [ContainerEngine] = []

    static func read(roots: [(pid: Int32, name: String, by: Int)], gpu: [Int32: Double], turns: [AgentTurn], before: [Int32: Int]) -> Workload {
        let table = Processes.snapshot(cpu: false), all = Machine.running(table), live = roots.filter { table[$0.pid]?.began(by: $0.by) == true }.map { (pid: $0.pid, name: $0.name) }
        let homes = live.compactMap { s in Machine.folder(s.pid).map { (folder: $0, name: s.name) } }
        let engines = ContainerEngine.held(ContainerEngine.look(), Processes.usage(table)).map { e in var e = e; e.beside(homes, home: NSHomeDirectory()); return e }
        return Workload(trees: WorkerTree.of(live, all, before: before), tools: ToolServer.find(all, sessions: live), shared: SharedTool.find(all, gpu: gpu, sessions: live, turns: turns), ports: Machine.ports(), engines: engines)
    }
    static let sample = Workload(
        trees: [WorkerTree(pid: 812, name: "theguard · Claude", ownMB: 640, kinds: [.init(name: "swift-frontend", count: 8, mb: 3900), .init(name: "node", count: 3, mb: 420)], grewMB: 1800), WorkerTree(pid: 990, name: "site · Codex", ownMB: 380, kinds: [.init(name: "node", count: 5, mb: 1200)], grewMB: 40)],
        tools: [ToolServer(name: "@playwright/mcp", copies: 3, mb: 720, spareMB: 480, users: ["notes · Amplifier", "site · Codex", "theguard · Claude"]), ToolServer(name: "github-mcp-server", copies: 1, mb: 60, spareMB: 0, users: ["theguard · Claude"])],
        shared: [SharedTool(name: "Simulator", users: [.init(name: "Simulator", session: "theguard · Claude")], holders: ["Codex"], waiting: ["Copilot"]), SharedTool(name: "Graphics processor", users: [.init(name: "Ollama", share: 62)])],
        ports: [OpenPort(port: 3000, owners: [.init(pid: 991, name: "node", address: "127.0.0.1"), .init(pid: 1204, name: "node", address: "*")]), OpenPort(port: 5432, owners: [.init(pid: 640, name: "postgres", address: "127.0.0.1")]), OpenPort(port: 11434, owners: [.init(pid: 402, name: "ollama", address: "127.0.0.1")])],
        engines: [.sample])
}

struct WorkloadView: View {
    @ObservedObject var watch: Watch
    @State private var now = Workload()
    @State private var began: (at: Date, mb: [Int32: Int])?
    @State private var looked = false
    @State private var seen = false
    @StateObject private var disk = DiskUse()
    @State private var checked: (at: Date, rows: [Conditions.Row])?
    @State private var checking = false
    @Environment(\.palette) private var p

    init(watch: Watch) { self.watch = watch; if watch.demo { _now = State(initialValue: .sample); _looked = State(initialValue: true); _checked = State(initialValue: (Date(), Conditions.sample.rows)) } }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 18) { workers; Divider(); shared; Divider(); servers }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 18) { ports; Divider(); ContainersView(engines: now.engines, looked: looked); Divider(); space; Divider(); computer }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 40).padding(.vertical, 20)
        }.background(Seen { seen = $0; watch.liveOpen = $0 }).task {
            guard !watch.demo else { return }
            disk.recall(watch.folder)
            while !Task.isCancelled {
                if seen {
                    let roots = watch.feed.roots, gpu = watch.gpuShare, turns = watch.agents.turns, before = began?.mb ?? [:]
                    let w = await Task.detached(priority: .utility) { Workload.read(roots: roots, gpu: gpu, turns: turns, before: before) }.value
                    let sizes = Dictionary(w.trees.map { ($0.pid, $0.totalMB) }, uniquingKeysWith: { a, _ in a })
                    began = (began?.at ?? Date(), sizes.merging(before) { $1 }); now = w; looked = true
                }
                try? await Task.sleep(for: .seconds(seen ? 8 : 1))
            }
        }
    }
    private func title(_ t: String, _ detail: String = "") -> some View { HStack { Text(t).partHeading(); Spacer(minLength: 8); Text(detail).foregroundStyle(p.quiet).monospacedDigit() } }
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
    private func size(_ mb: Int) -> String { Words.size(UInt64(max(0, mb)) << 20) }

    @ViewBuilder private var workers: some View {
        title("Workers by session")
        if now.trees.isEmpty { quiet(!looked ? "Looking…" : "No session has said which program it runs in. Connect session reports in Setup.") }
        ForEach(now.trees) { t in
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text(t.name).fontWeight(.medium).lineLimit(1); Spacer(minLength: 8); Text(size(t.totalMB)).monospacedDigit() }
                quiet(t.kinds.isEmpty ? "Started nothing that is still running" : t.kinds.prefix(5).map { "\($0.count > 1 ? "\($0.count) × " : "")\($0.name) \(size($0.mb))" }.joined(separator: ", ") + (t.kinds.count > 5 ? " and \(t.kinds.count - 5) more" : ""))
                if let g = t.grewMB, abs(g) >= 100 { Text("\(g > 0 ? "Up" : "Down") \(size(abs(g))) since you opened this page").font(.system(size: 12)).foregroundStyle(g >= 1024 ? p.heavy : p.quiet) }
            }.accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private var shared: some View {
        title("Shared tools")
        ForEach(now.shared) { t in
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) { Text(t.name).fontWeight(.medium); if t.outside { Image(systemName: Rag.amber.symbol).font(.system(size: 8)).foregroundStyle(p.heavy) } }
                quiet(t.words + (t.outside ? " Whoever is using it didn\u{2019}t ask for it here." : ""))
            }.accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private var servers: some View {
        let spare = now.tools.reduce(0) { $0 + $1.spareMB }
        title("MCP servers", spare > 0 ? "\(size(spare)) in extra copies" : "")
        if now.tools.isEmpty, looked { quiet("No MCP server was recognised.") }
        ForEach(now.tools.prefix(10)) { t in
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text(t.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(size(t.mb)).monospacedDigit() }
                quiet(t.words + (t.users.isEmpty ? "" : ". Started by \(Words.list(t.users))"))
            }.accessibilityElement(children: .combine)
        }
        if spare > 0 { quiet("Each session starts its own copy. Closing sessions you have finished with gives the memory back. A server that can run once for all of them saves the rest.") }
    }
    @ViewBuilder private var ports: some View {
        let clashes = now.ports.filter(\.clash).count
        title("Open ports", clashes == 0 ? "" : clashes == 1 ? "1 held twice" : "\(clashes) held twice")
        if now.ports.isEmpty, looked { quiet("Nothing of yours is listening.") }
        ForEach(now.ports.prefix(12)) { o in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(o.port)).fontWeight(.medium).monospacedDigit().frame(width: 48, alignment: .leading)
                Text(o.words + (o.clash ? ". Which one answers depends on the address." : "")).foregroundStyle(o.clash ? p.heavy : p.quiet).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
        }
        if now.ports.count > 12 { quiet("and \(now.ports.count - 12) more") }
    }
    @ViewBuilder private var space: some View {
        let places = watch.demo ? DiskUse.sample : disk.places
        HStack { Text("Disk use").partHeading(); Spacer(); Button(disk.busy ? "Measuring…" : places.isEmpty ? "Measure" : "Measure again") { disk.measure(watch) }.buttonStyle(PillButton()).disabled(disk.busy || watch.demo) }
        if places.isEmpty { quiet("Measures build output, caches, logs, containers, local models, agent records, and the worktrees of your open sessions. It can take a minute, so it only runs when you press the button.") }
        ForEach(places.prefix(12)) { d in
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) { Text(d.name).lineLimit(1).truncationMode(.middle); quiet("\(d.kind.rawValue). \(d.words(Int((disk.at ?? Date()).timeIntervalSince1970)))") }
                Spacer(minLength: 8); Text(size(d.mb)).monospacedDigit()
            }.accessibilityElement(children: .combine)
        }
        if let at = disk.at { quiet("Measured \(when(at)). TheGuard never deletes any of it.") }
    }
    @ViewBuilder private var computer: some View {
        HStack { Text("This computer").partHeading(); Spacer(); Button(checking ? "Checking…" : checked == nil ? "Check" : "Check again") { check() }.buttonStyle(PillButton()).disabled(checking || watch.demo) }
        if let c = checked {
            ForEach(c.rows) { r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(r.name).fontWeight(r.matters ? .medium : .regular); Spacer(minLength: 8); Text(r.is).foregroundStyle(p.quiet).monospacedDigit() }
                    if !r.why.isEmpty { Text(r.why).font(.system(size: 12)).foregroundStyle(r.matters ? p.heavy : p.quiet).fixedSize(horizontal: false, vertical: true) }
                }.accessibilityElement(children: .combine)
            }
            quiet("Checked \(when(c.at)). It is forgotten when you close this page.")
        } else { quiet("Looks for what can slow agents or stop them: battery power, limits on processors, low disk space, a virtual machine and a proxy. It runs only when you press the button. Nothing is saved or sent, and nothing that identifies you or this computer is read.") }
    }
    private func check() { checking = true; Task { let r = await Task.detached(priority: .utility) { Conditions.look().rows }.value; checked = (Date(), r); checking = false } }
}

/// The sizes of a few folders, measured when someone asks. Names and sizes are kept, so the next time can say what grew.
@MainActor final class DiskUse: ObservableObject {
    @Published private(set) var places: [DiskPlace] = []
    @Published private(set) var busy = false
    @Published private(set) var at: Date?
    private struct Saved: Codable { var at: Int, places: [DiskPlace] }
    static let sample = [DiskPlace(name: "Docker images", kind: .container, mb: 145_000, was: 131_000, since: Int(Date().timeIntervalSince1970) - 90_000, note: "112 GB in images no container uses"), DiskPlace(name: "Xcode build output", kind: .build, mb: 38_400, was: 31_200, since: Int(Date().timeIntervalSince1970) - 90_000), DiskPlace(name: "theguard · target", kind: .build, mb: 6100, was: 5900, since: Int(Date().timeIntervalSince1970) - 90_000), DiskPlace(name: "fix-menu · worktree of theguard", kind: .tree, mb: 2300), DiskPlace(name: "npm cache", kind: .cache, mb: 1900)]
    private func file(_ f: URL) -> URL { f.appendingPathComponent("disk.json") }
    func recall(_ f: URL) { if places.isEmpty, let d = try? Data(contentsOf: file(f)), let s = try? JSONDecoder().decode(Saved.self, from: d) { places = s.places; at = Date(timeIntervalSince1970: Double(s.at)) } }
    func measure(_ w: Watch) {
        guard !busy else { return }; busy = true; let roots = w.feed.roots, old = places, was = at.map { Int($0.timeIntervalSince1970) } ?? 0, to = file(w.folder)
        Task {
            let new = await Task.detached(priority: .utility) {
                let table = Processes.snapshot(cpu: false), live = roots.filter { table[$0.pid]?.began(by: $0.by) == true }.map(\.pid)
                return DiskPlace.compare(Machine.measure(DiskPlaces.list(home: NSHomeDirectory(), folders: live.compactMap(Machine.folder))) + ContainerEngine.space(), old, at: was)
            }.value
            places = new; at = Date(); busy = false
            if let d = try? JSONEncoder().encode(Saved(at: Int(Date().timeIntervalSince1970), places: new)) { try? d.write(to: to, options: .atomic); chmod(to.path, 0o600) }
        }
    }
}
