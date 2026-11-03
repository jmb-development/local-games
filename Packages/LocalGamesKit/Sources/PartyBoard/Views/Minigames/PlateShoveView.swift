#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Plate Shove (played in landscape): the shrinking plate, everyone on it (fallen players fade away), the stick
/// in the left rail and a Dash button in the right one, its cooldown shown by the button itself.
struct PlateShoveView: View {
    let view: PlateShove.View
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void
    @State private var dashedAt: Double = -10
    @State private var dashes = 0

    var body: some View {
        let mine = view.bodies.first { $0.id == me }
        let standing = view.bodies.filter { !$0.out }.count
        ArenaStage(tint: Color(paletteIndex: 0), send: send, actionTitle: "Dash", actionSymbol: "bolt.fill",
                   onAction: dash, controlsDisabled: mine?.out ?? true) {
            Text(mine?.out == true ? "You fell off! Watch the others" : "\(standing) still on the plate")
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
        } arena: { side in
            let map = ArenaMapper(side: side, half: PlateShove.startRadius)
            let r = map.length(Double(view.radius) / 10)
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                Circle()
                    .fill(.white.gradient)
                    .overlay { Circle().strokeBorder(Color(paletteIndex: 1).opacity(0.5), lineWidth: max(3, r * 0.06)) }
                    .frame(width: r * 2, height: r * 2)
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
                    .animation(.linear(duration: 0.1), value: view.radius)
                ForEach(view.bodies, id: \.id) { b in
                    ArenaPiece(player: partyPlayer(b.id, in: players),
                               diameter: map.length(PlateShove.bodyRadius) * 2.3,
                               at: map.point(b.x, b.y), isMe: b.id == me, faded: b.out,
                               flashing: b.dashing)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: dashes)
    }

    private func dash() {
        let now = MiniClock.uptime()
        guard now - dashedAt >= PlateShove.dashCooldown, view.bodies.first(where: { $0.id == me })?.out == false
        else { return }
        dashedAt = now
        dashes += 1
        send(.dash)
    }
}
#endif
