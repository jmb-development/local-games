#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bottom zone: a big arrow pad that works like an arcade stick, or — when the player hides it — a reminder
/// that swiping anywhere steers.
struct MazeControls: View {
    let showsPad: Bool
    /// The way the chomper is heading (highlighted on the pad); `nil` before it starts moving.
    let current: MazeChase.Direction?
    let tint: Color
    /// Text colour that reads on `tint`.
    var onTint: Color = .white
    let isEnabled: Bool
    let onSteer: (MazeChase.Direction) -> Void

    var body: some View {
        Group {
            if showsPad {
                MazeDPad(current: current, tint: tint, onTint: onTint, isEnabled: isEnabled, onSteer: onSteer)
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

/// Four big keys in a cross that act as one arcade stick: the direction from the pad's centre to the finger
/// steers the moment the finger lands, and sliding the thumb onto another key steers again without lifting it.
/// The gesture's state resets by itself when the touch ends or is cancelled.
struct MazeDPad: View {
    let current: MazeChase.Direction?
    let tint: Color
    /// Text colour that reads on `tint`.
    var onTint: Color = .white
    let isEnabled: Bool
    let onSteer: (MazeChase.Direction) -> Void

    /// The key under the finger right now (`nil` when not touching, or in the small dead zone in the middle).
    @GestureState private var pressed: MazeChase.Direction? = nil

    private let keySize: CGFloat = 58
    private let gap: CGFloat = 4
    private var padSize: CGFloat { keySize * 3 + gap * 2 }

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
        .frame(width: padSize, height: padSize)
        .contentShape(.rect)
        .gesture(stick)
        .onChange(of: pressed) { _, dir in
            if let dir, isEnabled { onSteer(dir) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Arrow pad"))
    }

    private var stick: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressed) { value, state, _ in
                let half = Double(padSize) / 2
                state = MazeChase.swipeDirection(dx: Double(value.location.x) - half,
                                                 dy: Double(value.location.y) - half,
                                                 threshold: Double(keySize) * 0.3)
            }
    }

    private func key(_ dir: MazeChase.Direction) -> some View {
        PadKey(direction: dir, isCurrent: dir == current, isPressed: dir == pressed, tint: tint, onTint: onTint,
               size: keySize,
               isEnabled: isEnabled) {
            if isEnabled { onSteer(dir) }
        }
    }
}

/// One arrow key: the picture only (the pad handles touches). VoiceOver users get a regular button action.
struct PadKey: View {
    let direction: MazeChase.Direction
    let isCurrent: Bool
    let isPressed: Bool
    let tint: Color
    let onTint: Color
    let size: CGFloat
    let isEnabled: Bool
    let onActivate: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.36, weight: .black))
            .foregroundStyle(isCurrent ? onTint : Color.primary)
            .frame(width: size, height: size)
            .glassEffect(isCurrent ? Glass.regular.tint(tint) : Glass.regular, in: shape)
            .scaleEffect(isPressed ? 0.9 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
            .animation(.snappy, value: isCurrent)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isCurrent ? AccessibilityTraits.isSelected : AccessibilityTraits())
            .accessibilityAction { onActivate() }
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
