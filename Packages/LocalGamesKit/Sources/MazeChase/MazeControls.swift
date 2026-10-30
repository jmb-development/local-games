#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bottom zone: a big arrow pad (react on touch-down, like an arcade stick), or — when the player hides it —
/// a reminder that swiping anywhere steers.
struct MazeControls: View {
    let showsPad: Bool
    /// The way the chomper faces (highlighted on the pad).
    let current: MazeChase.Direction
    let tint: Color
    let isEnabled: Bool
    let onSteer: (MazeChase.Direction) -> Void

    var body: some View {
        Group {
            if showsPad {
                MazeDPad(current: current, tint: tint, isEnabled: isEnabled, onSteer: onSteer)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Label("Swipe anywhere to steer", systemImage: "hand.draw.fill")
                    .font(.footnote.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.opacity)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

/// Four big keys in a cross.
struct MazeDPad: View {
    let current: MazeChase.Direction
    let tint: Color
    let isEnabled: Bool
    let onSteer: (MazeChase.Direction) -> Void

    private let keySize: CGFloat = 58
    private let gap: CGFloat = 4

    var body: some View {
        GlassEffectContainer(spacing: gap) {
            VStack(spacing: gap) {
                key(.up)
                HStack(spacing: keySize + 2 * gap) {
                    key(.left)
                    key(.right)
                }
                key(.down)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Arrow pad"))
    }

    private func key(_ dir: MazeChase.Direction) -> some View {
        PadKey(direction: dir, isCurrent: dir == current, tint: tint, size: keySize, isEnabled: isEnabled) {
            onSteer(dir)
        }
    }
}

/// One arrow key. Fires the moment a finger lands (not on release) so turns feel instant; VoiceOver users get a
/// regular button action.
struct PadKey: View {
    let direction: MazeChase.Direction
    let isCurrent: Bool
    let tint: Color
    let size: CGFloat
    let isEnabled: Bool
    let onPress: () -> Void
    @State private var isPressed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.36, weight: .black))
            .foregroundStyle(isCurrent ? Color.white : Color.primary)
            .frame(width: size, height: size)
            .contentShape(shape)
            .glassEffect(isCurrent ? Glass.regular.tint(tint).interactive() : Glass.regular.interactive(), in: shape)
            .scaleEffect(isPressed ? 0.9 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
            .animation(.snappy, value: isCurrent)
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 44, perform: {}, onPressingChanged: { pressing in
                isPressed = pressing
                if pressing && isEnabled { onPress() }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isCurrent ? AccessibilityTraits.isSelected : AccessibilityTraits())
            .accessibilityAction {
                if isEnabled { onPress() }
            }
    }

    private var symbol: String {
        switch direction {
        case .up: return "arrowtriangle.up.fill"
        case .left: return "arrowtriangle.left.fill"
        case .down: return "arrowtriangle.down.fill"
        case .right: return "arrowtriangle.right.fill"
        }
    }

    private var label: String {
        switch direction {
        case .up: return "Up"
        case .left: return "Left"
        case .down: return "Down"
        case .right: return "Right"
        }
    }
}
#endif
