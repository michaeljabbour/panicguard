import SwiftUI
import TheGuardCore

/// What runs in Docker, as one section that any page can hold.
struct ContainersView: View {
    var engines: [ContainerEngine], looked: Bool
    @Environment(\.palette) private var p
    private let shown = 8
    private func small(_ t: String, heavy: Bool = false) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(heavy ? p.heavy : p.quiet).fixedSize(horizontal: false, vertical: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let used = engines.reduce(0) { $0 + $1.used }
            HStack { Text("Containers").partHeading(); Spacer(minLength: 8); Text(used > 0 ? Words.size(used) : "").foregroundStyle(p.quiet).monospacedDigit() }
            if engines.isEmpty { small(looked ? "Docker isn\u{2019}t running, or this account may not ask it." : "Looking…") }
            ForEach(engines) { e in
                small(e.words, heavy: e.full)
                ForEach(e.all.prefix(shown)) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(c.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(c.bytes.map(Words.size) ?? "").monospacedDigit() }
                        small(c.words, heavy: c.matters)
                    }.accessibilityElement(children: .combine)
                }
                let rest = max(0, e.all.count - shown) + e.more
                if rest > 0 { small("and \(rest) more") }
            }
        }
    }
}
