#if os(iOS)
import SwiftUI

/// Big, friendly primary action: a tinted Liquid Glass capsule at least 56 pt tall with bold rounded text.
/// The text is black or white, whichever reads best on the tint (`Color.readableLabel(on:in:)`), so any palette
/// color works, though `AppTheme.buttonColor(for:)` / `Color(buttonPaletteIndex:)` give the richer fills.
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
    /// Text color; defaults to the primary label color.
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.self) private var environment

    var body: some View {
        configuration.label
            .font(.title3.weight(.bold))
            .fontDesign(.rounded)
            // One line (shrinking a little before truncating) so a label never breaks mid-word; at accessibility
            // sizes there's room for three.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? Color.readableLabel(on: fill, in: environment) : tint)
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.capsule)
            .glassEffect(glass, in: .capsule)
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.25), value: configuration.isPressed)
    }

    /// What the prominent capsule is filled with (gray while disabled).
    private var fill: Color { isEnabled ? tint : Color.gray }

    private var glass: Glass {
        if prominent { return .regular.tint(fill).interactive() }
        return .regular.interactive()
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    /// `PrimaryButtonStyle` with the app accent.
    static var bigPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    /// `PrimaryButtonStyle` with a custom tint (e.g. a player's or game's color).
    static func bigPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    /// `SecondaryButtonStyle` with the default label color.
    static var bigSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}
#endif
