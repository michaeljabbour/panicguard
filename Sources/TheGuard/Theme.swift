import SwiftUI
import TheGuardCore

extension Color { init(hex: UInt32) { self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) } }

/// A finish, ready to draw with. Read it with `@Environment(\.palette)`, and set it once per window with `.finished()`.
struct Palette: Equatable {
    let finish: Finish
    let ground, deep, card, ink, quiet, line, strong, heavy, veryHeavy, felt, wash, edge: Color
    init(_ f: Finish) {
        let c = f.colors; finish = f; ground = Color(hex: c.ground); deep = Color(hex: c.deep); card = Color(hex: c.card); ink = Color(hex: c.ink); quiet = Color(hex: c.quiet); line = Color(hex: c.line)
        strong = Color(hex: c.strong); heavy = Color(hex: c.heavy); veryHeavy = Color(hex: c.veryHeavy); felt = Color(hex: c.felt); wash = Color(hex: c.ink).opacity(c.wash); edge = Color(hex: c.ink).opacity(c.edge)
    }
    func color(_ r: Rag) -> Color { r == .green ? strong : r == .amber ? heavy : veryHeavy }
}
private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette(.black) }
extension EnvironmentValues { var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } } }

/// Follows the system unless a finish was chosen, and turns to ember when the computer needs help now.
private struct Finished: ViewModifier {
    let critical: Bool
    @AppStorage("finish") private var setting = "system"
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let p = Palette(Finish.pick(setting, dark: scheme == .dark, critical: critical))
        content.environment(\.palette, p).foregroundStyle(p.ink).tint(p.ink).background(p.ground).environment(\.colorScheme, p.finish.isDark ? .dark : .light)
    }
}
extension View { func finished(critical: Bool = false) -> some View { modifier(Finished(critical: critical)) } }

/// The two buttons on cards and in the console. The prominent one is always the safe choice.
struct PillButton: ButtonStyle {
    var prominent = false
    @Environment(\.palette) private var p
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).padding(.horizontal, 13).frame(minWidth: 28, minHeight: 30)
            .foregroundStyle(prominent ? p.ground : p.ink)
            .background(prominent ? p.ink : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? p.ink : p.edge, lineWidth: focused ? 2 : prominent ? 0 : 1))
            .opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}
/// One choice out of a few, as in the console's tabs.
struct Segments<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var picked: T
    var label = ""
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 2) { ForEach(options, id: \.0) { o in
            Button { picked = o.0 } label: { Text(o.1).font(.system(size: 13, weight: picked == o.0 ? .medium : .regular)).padding(.horizontal, 11).frame(height: 28).foregroundStyle(picked == o.0 ? p.ink : p.quiet).background(picked == o.0 ? p.card : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityAddTraits(picked == o.0 ? .isSelected : [])
        } }.padding(3).background(p.deep, in: RoundedRectangle(cornerRadius: 10)).accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
