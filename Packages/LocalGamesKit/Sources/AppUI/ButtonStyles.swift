#if os(iOS)
import SwiftUI

/// Big, friendly primary action: a tinted Liquid Glass capsule at least 56 pt tall with bold rounded text.
/// Use for the one main action on a screen ("Start", "Host this game").
///
///     Button("Start") { … }.buttonStyle(.bigPrimary)
public struct PrimaryButtonStyle: ButtonStyle {
    /// Glass tint; defaults to the app accent.
    public var tint: Color

    /// Creates the style.
    public init(tint: Color = AppTheme.accent) { self.tint = tint }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        BigButtonBody(configuration: configuration, tint: tint, prominent: true)
    }
}

/// Big secondary action: clear Liquid Glass capsule, same size as `PrimaryButtonStyle`.
public struct SecondaryButtonStyle: ButtonStyle {
    /// Text colour; defaults to the primary label colour.
    public var tint: Color?

    /// Creates the style.
    public init(tint: Color? = nil) { self.tint = tint }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        BigButtonBody(configuration: configuration, tint: tint ?? .primary, prominent: false)
    }
}

private struct BigButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.title3.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? Color.white : tint)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.capsule)
            .glassEffect(glass, in: .capsule)
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }

    private var glass: Glass {
        if prominent { return .regular.tint(isEnabled ? tint : Color.gray).interactive() }
        return .regular.interactive()
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    /// `PrimaryButtonStyle` with the app accent.
    static var bigPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    /// `PrimaryButtonStyle` with a custom tint (e.g. a player's or game's colour).
    static func bigPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    /// `SecondaryButtonStyle` with the default label colour.
    static var bigSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}
#endif
