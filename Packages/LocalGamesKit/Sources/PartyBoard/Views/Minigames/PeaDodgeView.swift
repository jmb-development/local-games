#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Pea Roll: a gingham tablecloth, rolling peas, everyone's character with their hearts.
struct PeaDodgeView: View {
    let view: PeaDodge.View
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void

    var body: some View {
        let mine = view.bodies.first { $0.id == me }
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(0..<PeaDodge.lives, id: \.self) { i in
                    Image(systemName: i < (mine?.lives ?? 0) ? "heart.fill" : "heart")
                        .foregroundStyle(Color(paletteIndex: 0))
                }
                if mine?.lives == 0 { Text("Out! Watch the others").padding(.leading, 6) }
            }
            .font(.title2.weight(.heavy))
            .fontDesign(.rounded)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .sensoryFeedback(.impact(weight: .heavy), trigger: mine?.lives ?? 0)
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let map = ArenaMapper(side: side, half: PeaDodge.half)
                ZStack {
                    Gingham()
                        .clipShape(.rect(cornerRadius: 18))
                    ForEach(view.peas, id: \.id) { pea in
                        Circle()
                            .fill(Color(paletteIndex: 2).gradient)
                            .overlay { Circle().fill(.white.opacity(0.5)).frame(width: 4, height: 4).offset(x: -2, y: -2) }
                            .frame(width: map.length(PeaDodge.peaRadius) * 2, height: map.length(PeaDodge.peaRadius) * 2)
                            .position(map.point(pea.x, pea.y))
                            .animation(.linear(duration: 0.06), value: pea.x)
                            .animation(.linear(duration: 0.06), value: pea.y)
                    }
                    ForEach(view.bodies, id: \.id) { b in
                        ArenaPiece(player: partyPlayer(b.id, in: players),
                                   diameter: map.length(PeaDodge.bodyRadius) * 2.3,
                                   at: map.point(b.x, b.y), isMe: b.id == me, faded: b.lives == 0,
                                   flashing: b.safe)
                    }
                }
                .frame(width: side, height: side)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .padding(.horizontal, 12)
            ArenaControls(tint: Color(paletteIndex: 2), send: send)
        }
    }
}

/// Red-and-white gingham.
struct Gingham: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let n = 10
            let step = size.width / CGFloat(n)
            for i in 0..<n where i % 2 == 0 {
                let x = CGFloat(i) * step
                ctx.fill(Path(CGRect(x: x, y: 0, width: step, height: size.height)), with: .color(Color(paletteIndex: 0).opacity(0.25)))
                ctx.fill(Path(CGRect(x: 0, y: x, width: size.width, height: step)), with: .color(Color(paletteIndex: 0).opacity(0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
