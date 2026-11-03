#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Crumb Grab: a dinner plate seen from above, crumbs (golden ones sparkle), everyone's character, my score.
struct CrumbGrabView: View {
    let view: CrumbGrab.View
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void

    var body: some View {
        let myPoints = view.bodies.first { $0.id == me }?.points ?? 0
        ArenaStage(tint: PartyColors.gold, send: send) {
            Label("\(myPoints) crumbs", systemImage: "basket.fill")
                .font(.title2.weight(.heavy))
                .fontDesign(.rounded)
                .contentTransition(.numericText())
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
        } arena: { side in
            let map = ArenaMapper(side: side, half: CrumbGrab.plateRadius)
            ZStack {
                Circle().fill(.white)
                    .overlay { Circle().strokeBorder(Color(white: 0.85), lineWidth: side * 0.04).padding(side * 0.04) }
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
                ForEach(view.crumbs, id: \.id) { crumb in
                    Circle()
                        .fill(crumb.gold ? PartyColors.gold.gradient : PartyColors.crumb.gradient)
                        .overlay {
                            if crumb.gold {
                                Image(systemName: "sparkle").font(.system(size: map.length(CrumbGrab.crumbRadius) * 1.4))
                                    .foregroundStyle(.white)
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
