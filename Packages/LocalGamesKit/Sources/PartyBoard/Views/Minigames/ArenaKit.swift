#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Maps the real-time games' world (integer tenths of a unit, centred on 0, `half` units to each edge) onto a
/// square of `side` points.
struct ArenaMapper {
    let side: CGFloat
    let half: Double

    func point(_ x: Int, _ y: Int) -> CGPoint {
        CGPoint(x: side / 2 + CGFloat(Double(x) / 10 / half) * side / 2,
                y: side / 2 + CGFloat(Double(y) / 10 / half) * side / 2)
    }

    func length(_ units: Double) -> CGFloat { CGFloat(units / half) * side / 2 }
}

/// A player's character in an arena, gliding between 20 Hz snapshots.
struct ArenaPiece: View {
    let player: PlayerInfo
    let diameter: CGFloat
    let at: CGPoint
    var isMe = false
    var faded = false
    var flashing = false
    var label: String?

    var body: some View {
        PlayerAvatarView(player: player, size: diameter, isHighlighted: isMe)
            .overlay(alignment: .top) {
                if let label {
                    Text(label)
                        .font(.caption2.weight(.heavy))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .background(Color(player: player), in: .capsule)
                        .foregroundStyle(.white)
                        .offset(y: -diameter * 0.45)
                }
            }
            .opacity(faded ? 0.3 : (flashing ? 0.55 : 1))
            .scaleEffect(faded ? 0.6 : 1)
            .position(at)
            .animation(.linear(duration: 0.06), value: at)
            .animation(.snappy, value: faded)
    }
}

/// The bottom controls of a real-time game: the stick, and an optional action button.
struct ArenaControls: View {
    let tint: Color
    let send: (PartyBoard.Action) -> Void
    var actionTitle: String?
    var actionSymbol = "bolt.fill"
    var onAction: (() -> Void)?
    @State private var sender = StickSender()

    var body: some View {
        HStack(spacing: 24) {
            Joystick(tint: tint) { x, y in
                sender.send(x: x, y: y, force: x == 0 && y == 0, send)
            }
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    VStack(spacing: 4) {
                        Image(systemName: actionSymbol).font(.system(size: 30, weight: .black))
                        Text(actionTitle).font(.headline.weight(.heavy))
                    }
                    .fontDesign(.rounded)
                    .frame(width: 110, height: 110)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(tint)
            }
        }
        .padding(.bottom, 8)
    }
}
#endif
