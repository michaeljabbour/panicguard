import SwiftUI

/// Digits roll to their new value, unless Reduce Motion is on.
struct Rolling: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View { if still { content } else { content.contentTransition(.numericText()) } }
}
