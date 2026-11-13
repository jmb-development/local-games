#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Crumb Grab: a ceramic dinner plate seen from above on a wooden table, crumbs (golden ones are butter yellow
/// with a sparkle), everyone's character, my score.
struct CrumbGrabView: View {
    let view: CrumbGrab.View
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void

    var body: some View {
        let myPoints = view.bodies.first { $0.id == me }?.points ?? 0
        ArenaStage(tint: myDeepColour(me, in: players), send: send) {
            ArenaStatus {
                Image(systemName: "basket.fill").foregroundStyle(AppTheme.Ink.secondary)
                Text("\(myPoints) crumbs")
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        } arena: { side in
            let map = ArenaMapper(side: side, half: CrumbGrab.plateRadius)
            ZStack {
                CeramicPlate()
                ForEach(view.crumbs, id: \.id) { crumb in
                    Circle()
                        .fill(crumb.gold ? PartyColors.gold : PartyColors.crumb)
                        .overlay {
                            Circle().strokeBorder(crumb.gold ? KitchenPalette.syrup.color : KitchenPalette.woodDark.color,
                                                  lineWidth: 1)
                        }
                        .overlay {
                            if crumb.gold {
                                Image(systemName: "sparkle").font(.system(size: map.length(CrumbGrab.crumbRadius) * 1.4))
                                    .foregroundStyle(KitchenPalette.chalk.color)
                            }
                        }
                        .frame(width: map.length(CrumbGrab.crumbRadius) * 2.2, height: map.length(CrumbGrab.crumbRadius) * 2.2)
                        .position(map.point(crumb.x, crumb.y))
                        .transition(.scale.combined(with: .opacity))
                }
                ForEach(view.bodies, id: \.id) { b in
                    ArenaPiece(player: partyPlayer(b.id, in: players),
                               diameter: map.length(CrumbGrab.bodyRadius) * 2.4,
                               at: map.point(b.x, b.y), isMe: b.id == me, flashing: b.hit,
                               label: "\(b.points)")
                }
            }
            .animation(.snappy, value: view.crumbs.map(\.id))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Crumb Grab, you have \(myPoints) crumbs"))
    }
}
#endif
