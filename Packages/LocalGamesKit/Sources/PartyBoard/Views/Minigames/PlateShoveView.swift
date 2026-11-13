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
        ArenaStage(tint: myDeepColour(me, in: players), send: send, actionTitle: "Dash", actionSymbol: "bolt.fill",
                   onAction: dash, controlsDisabled: mine?.out ?? true) {
            ArenaStatus {
                Text(mine?.out == true ? "You fell off. Watch the others" : "\(standing) still on the plate")
            }
        } arena: { side in
            let map = ArenaMapper(side: side, half: PlateShove.startRadius)
            let r = map.length(Double(view.radius) / 10)
            ZStack {
                // Where the plate started: a faint chalk ring on the table.
                Circle()
                    .strokeBorder(AppTheme.Ink.tertiary.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                CeramicPlate(rim: AppTheme.Accent.terracotta)
                    .frame(width: r * 2, height: r * 2)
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
