import SwiftUI
import TheGuardCore

/// A single check supplies both the numbers and the dials. Missing readings never draw an empty gauge.
struct ComputerReading: Identifiable {
    let name: String, symbol: String, value: String, detail: String
    let fraction: Double?
    var caution = false
    var id: String { name }

    static func overview(_ c: Conditions) -> [ComputerReading] {
        func capacity(_ part: Conditions.Part?, _ title: String, _ symbol: String, caution: Bool = false) -> ComputerReading {
            guard let part, part.all > 0 else {
                return ComputerReading(name: title, symbol: symbol, value: "Unknown", detail: "No reading", fraction: nil)
            }
            return ComputerReading(name: title, symbol: symbol, value: Conditions.size(part.some),
                                   detail: "of \(Conditions.size(part.all))", fraction: Double(part.some) / Double(part.all), caution: caution)
        }
        var items = [capacity(c.availableMB, "Memory available", "memorychip"),
                     capacity(c.diskMB, "Disk free", "internaldrive", caution: c.rows.contains { $0.name == "Free disk space" && $0.matters })]
        let count = c.processors?.all ?? 0
        if let load = c.load, count > 0 {
            items.append(.init(name: "Load · 1 min", symbol: "cpu", value: String(format: "%.1f", load),
                               detail: "\(count) \(count == 1 ? "processor" : "processors")", fraction: load / Double(count), caution: load > Double(count)))
        }
        if let charge = c.chargePercent {
            items.append(.init(name: "Battery", symbol: "bolt.fill", value: "\(charge)%",
                               detail: c.rows.first { $0.name == "Power" }?.is ?? "", fraction: Double(charge) / 100))
        }
        return items
    }
}

struct ComputerReadings: View {
    let items: [ComputerReading]
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id { Rectangle().fill(p.edge).frame(width: 1, height: 65) }
                HStack(spacing: 13) {
                    dial(item)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.system(size: 12, weight: .medium)).foregroundStyle(p.quiet)
                        Text(item.value).font(.system(size: 26, weight: .medium)).monospacedDigit()
                            .foregroundStyle(item.caution ? p.heavy : p.ink)
                        Text(item.detail).font(.system(size: 12)).foregroundStyle(p.quiet)
                    }.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.name), \(item.value), \(item.detail)")
            }
        }.padding(.vertical, 18).background(p.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func dial(_ item: ComputerReading) -> some View {
        let colour = item.caution ? p.heavy : p.felt
        return ZStack {
            if let fraction = item.fraction {
                Circle().stroke(p.edge, lineWidth: 5)
                Circle().trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(colour, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            Image(systemName: item.symbol).font(.system(size: 19, weight: .medium))
                .foregroundStyle(item.caution ? p.heavy : p.strong)
        }.frame(width: 52, height: 52)
    }
}
