import SharedUI
import SwiftUI

/// Ember: night-mode indigo ink with a fire accent, taken from the app icon (an ember flame on an ink tile).
/// Ember is the one tint and belongs to things you can act on; gold is kept for records, completion is mint, destructive is rose, everything else is ink and text.
public enum Theme {
    private static let shared = SharedTheme.coinbox

    // Surfaces, darkest to lightest
    public static let background = shared.color(.background)
    public static let bar = shared.color(.bar)
    public static let card = shared.color(.card)
    public static let field = shared.color(.field)
    public static let raised = shared.color(.raised)
    public static let line = shared.color(.line)

    // Text. `faint` is for decoration and disabled states only, never for reading.
    public static let text = shared.color(.text)
    public static let dim = shared.color(.dim)
    public static let faint = shared.color(.faint)

    public static let accent = shared.color(.accent)
    public static let accentBright = shared.color(.accentBright)
    public static let gold = shared.color(.warning)
    public static let done = shared.color(.done)
    public static let danger = shared.color(.danger)
    public static let info = shared.color(.info)
}

/// Motion: quick and decelerating, never bouncy. With Reduce Motion on, movement becomes a short fade and state changes still read.
extension Animation {
    static let snappyUI = Animation.snappy(duration: 0.28)
    static let settleUI = Animation.smooth(duration: 0.4)
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value
    func body(content: Content) -> some View { content.animation(reduceMotion ? .easeOut(duration: 0.12) : animation, value: value) }
}

private struct AppearTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let edge: Edge
    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: edge).combined(with: .opacity), removal: .opacity.combined(with: .scale(scale: 0.96))))
    }
}

extension View {
    /// Animates changes of `value`, honoring Reduce Motion.
    func motion<Value: Equatable>(_ animation: Animation = .snappyUI, value: Value) -> some View { modifier(MotionModifier(animation: animation, value: value)) }

    /// Rows and bars that arrive from an edge and leave with a fade.
    func appears(from edge: Edge = .bottom) -> some View { modifier(AppearTransition(edge: edge)) }
}

extension View {
    /// The app's window-level look: dark, ember tint, ink ground.
    /// SharedUI's Coinbox theme carries the same colors as `Theme`, so screens on either look the same while they move over.
    func coinboxTheme() -> some View { sharedTheme(.coinbox) }

    /// For a `List` or `Form`: ink ground instead of the system gray.
    func themedList() -> some View {
        scrollContentBackground(.hidden).background(Theme.background.ignoresSafeArea())
    }
}
