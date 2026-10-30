#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Shared visual constants for the app shell and game screens.
public enum AppTheme {
    /// Corner radius of cards and panels.
    public static let cornerRadius: CGFloat = 24
    /// The app's main accent (palette blue).
    public static let accent = Color(paletteIndex: 1)
    /// The colour used for a game's card, detail sheet and primary buttons.
    public static func color(for info: GameInfo) -> Color { Color(paletteIndex: info.accentIndex) }
}

/// The soft, colourful backdrop behind the shell's screens. Bright in light mode, gentle in dark mode.
public struct AppBackground: View {
    /// When true the colour blobs are fainter (behind game tables).
    public var subtle: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the backdrop.
    public init(subtle: Bool = false) { self.subtle = subtle }

    /// The view content.
    public var body: some View {
        let strength = (colorScheme == .dark ? 0.22 : 0.16) * (subtle ? 0.5 : 1)
        ZStack {
            Rectangle().fill(.background)
            LinearGradient(colors: [Color(paletteIndex: 1).opacity(strength),
                                    Color(paletteIndex: 4).opacity(strength * 0.8),
                                    Color(paletteIndex: 7).opacity(strength)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
    }
}

/// A small rounded pill, e.g. "7+" or "2–4".
struct InfoPill: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).monospacedDigit()
        }
        .font(.caption.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tint.opacity(0.15), in: .capsule)
    }
}

extension HapticKind {
    /// The SwiftUI feedback for this game haptic.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .light: return .impact(weight: .light)
        case .medium: return .impact(weight: .medium)
        case .heavy: return .impact(weight: .heavy)
        case .success: return .success
        case .warning: return .warning
        case .error: return .error
        }
    }
}

extension View {
    /// Plays the session's game haptics (`GameEffect.haptic`, surfaced as `PlaySession.lastHaptic`).
    func sessionHaptics(_ session: any PlaySession) -> some View {
        sensoryFeedback(trigger: session.lastHaptic) { _, new in new?.kind.sensoryFeedback }
    }
}
#endif
