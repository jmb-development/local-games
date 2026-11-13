#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Pea Roll: a gingham tablecloth, rolling green peas, everyone's character with their hearts.
struct PeaDodgeView: View {
    let view: PeaDodge.View
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void

    var body: some View {
        let mine = view.bodies.first { $0.id == me }
        ArenaStage(tint: myDeepColour(me, in: players), send: send) {
            ArenaStatus {
                HStack(spacing: 4) {
                    ForEach(0..<PeaDodge.lives, id: \.self) { i in
                        Image(systemName: i < (mine?.lives ?? 0) ? "heart.fill" : "heart")
                            .foregroundStyle(AppTheme.Accent.tomato)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(mine?.lives ?? 0) lives"))
                if mine?.lives == 0 { Text("Out. Watch the others") }
            }
            .sensoryFeedback(.impact(weight: .heavy), trigger: mine?.lives ?? 0)
        } arena: { side in
            let map = ArenaMapper(side: side, half: PeaDodge.half)
            ZStack {
                Gingham()
                    .clipShape(.rect(cornerRadius: AppTheme.Radius.card))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                            .strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline)
                    }
                    .elevation(.resting)
                ForEach(view.peas, id: \.id) { pea in
                    Circle()
                        .fill(KitchenPalette.leaf.color)
                        .overlay { Circle().strokeBorder(KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.4).color, lineWidth: 1) }
                        .overlay { Circle().fill(KitchenPalette.chalk.color.opacity(0.55)).frame(width: 4, height: 4).offset(x: -2, y: -2) }
                        .frame(width: map.length(PeaDodge.peaRadius) * 2, height: map.length(PeaDodge.peaRadius) * 2)
                        .position(map.point(pea.x, pea.y))
                        .animation(.linear(duration: 0.06), value: pea.x)
                        .animation(.linear(duration: 0.06), value: pea.y)
                }
                ForEach(view.bodies, id: \.id) { b in
                    ArenaPiece(player: partyPlayer(b.id, in: players),
                               diameter: map.length(PeaDodge.drawnRadius) * 2.3,
                               at: map.point(b.x, b.y), isMe: b.id == me, faded: b.lives == 0,
                               flashing: b.safe)
                }
            }
        }
    }
}

/// The tablecloth: the shared gingham on linen, ten checks across (the arena's one pattern).
struct Gingham: View {
    var body: some View {
        GeometryReader { geo in
            GinghamPattern(check: KitchenPalette.ginghamCheck.color, base: KitchenPalette.linen.color,
                           cell: max(8, geo.size.width / 10), opacity: 0.16)
        }
        .accessibilityHidden(true)
    }
}
#endif
