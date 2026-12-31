import SwiftUI
import TheGuardCore

/// Everything the Workload page looks at in one go. It is read while the page is open, and forgotten when it closes.
struct Workload: Equatable {
    var trees: [WorkerTree] = [], tools: [ToolServer] = [], shared: [SharedTool] = []

    static func read(roots: [(pid: Int32, name: String, by: Int)], gpu: [Int32: Double], turns: [AgentTurn], before: [Int32: Int]) -> Workload {
        let table = Processes.snapshot(cpu: false), all = Machine.running(table), live = roots.filter { table[$0.pid]?.began(by: $0.by) == true }.map { (pid: $0.pid, name: $0.name) }
        return Workload(trees: WorkerTree.of(live, all, before: before), tools: ToolServer.find(all, sessions: live), shared: SharedTool.find(all, gpu: gpu, sessions: live, turns: turns))
    }
    /// What runs in containers, for the Computer page.
    static func engines(roots: [(pid: Int32, name: String, by: Int)]) -> [ContainerEngine] {
        let table = Processes.snapshot(cpu: false), homes = roots.filter { table[$0.pid]?.began(by: $0.by) == true }.compactMap { s in Machine.folder(s.pid).map { (folder: $0, name: s.name) } }
        return ContainerEngine.held(ContainerEngine.look(), Processes.usage(table)).map { e in var e = e; e.beside(homes, home: NSHomeDirectory()); return e }
    }
    static let sample = Workload(
        trees: [WorkerTree(pid: 812, name: "theguard · Claude", ownMB: 640, kinds: [.init(name: "swift-frontend", count: 8, mb: 3900), .init(name: "node", count: 3, mb: 420)], grewMB: 1800), WorkerTree(pid: 990, name: "site · Codex", ownMB: 380, kinds: [.init(name: "node", count: 5, mb: 1200)], grewMB: 40)],
        tools: [ToolServer(name: "@playwright/mcp", copies: 3, mb: 720, spareMB: 480, users: ["notes · Amplifier", "site · Codex", "theguard · Claude"]), ToolServer(name: "github-mcp-server", copies: 1, mb: 60, spareMB: 0, users: ["theguard · Claude"])],
        shared: [SharedTool(name: "Simulator", users: [.init(name: "Simulator", session: "theguard · Claude")], holders: ["Codex"], waiting: ["Copilot"]), SharedTool(name: "Graphics processor", users: [.init(name: "Ollama", share: 62)])])
}

struct WorkloadView: View {
    @ObservedObject var watch: Watch
    @State private var now = Workload()
    @State private var began: (at: Date, mb: [Int32: Int])?
    @State private var looked = false
    @State private var seen = false
    @Environment(\.palette) private var p

    init(watch: Watch) { self.watch = watch; if watch.demo { _now = State(initialValue: .sample); _looked = State(initialValue: true) } }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 18) { workers }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 18) { shared; Divider(); servers }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 40).padding(.vertical, 20)
        }.background(Seen { seen = $0; watch.liveOpen = $0 }).task {
            guard !watch.demo else { return }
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
        if now.trees.isEmpty { quiet(!looked ? "Looking…" : "No session has said which program it runs in. Connect session reports in Settings under AI tools.") }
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
}
