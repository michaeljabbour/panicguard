import SwiftUI
import TheGuardCore

/// What listens on this Mac. The Computer page reads it while Ports is showing, and forgets it.
struct PortsView: View {
    let ports: [OpenPort], looked: Bool
    @Environment(\.palette) private var p
    static let sample = [OpenPort(port: 3000, owners: [.init(pid: 991, name: "node", address: "127.0.0.1"), .init(pid: 1204, name: "node", address: "*")]), OpenPort(port: 5432, owners: [.init(pid: 640, name: "postgres", address: "127.0.0.1")]), OpenPort(port: 11434, owners: [.init(pid: 402, name: "ollama", address: "127.0.0.1")])]
    private func title(_ t: String, _ detail: String = "") -> some View { HStack { Text(t).partHeading(); Spacer(minLength: 8); Text(detail).foregroundStyle(p.quiet).monospacedDigit() } }
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { list }
    }
    @ViewBuilder private var list: some View {
        let clashes = ports.filter(\.clash).count
        title("Open ports", clashes == 0 ? "" : clashes == 1 ? "1 held twice" : "\(clashes) held twice")
        if ports.isEmpty, looked { quiet("Nothing of yours is listening.") }
        ForEach(ports.prefix(12)) { o in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(o.port)).fontWeight(.medium).monospacedDigit().frame(width: 48, alignment: .leading)
                Text(o.words + (o.clash ? ". Which one answers depends on the address." : "")).foregroundStyle(o.clash ? p.heavy : p.quiet).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
        }
        if ports.count > 12 { quiet("and \(ports.count - 12) more") }
    }
}

/// What fills the disk. Measured only when someone asks.
struct DiskView: View {
    let watch: Watch
    @ObservedObject var disk: DiskUse
    @Environment(\.palette) private var p
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) }
    private func size(_ mb: Int) -> String { Words.size(UInt64(max(0, mb)) << 20) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { list }.onAppear { if !watch.demo { disk.recall(watch.folder) } }
    }
    @ViewBuilder private var list: some View {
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
