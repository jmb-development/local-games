#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

extension Color {
    /// A theme colour from the platform-free game logic.
    init(race rgb: RaceRGB) {
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// Bird's-eye map of the whole circuit for the HUD corner: the road in the circuit's own colours, the start line,
/// and every kart as its driver's avatar (mine ringed in my colour and drawn on top; finished karts faded).
/// North-up, so it reads like a map while the 3D view turns with my kart.
struct RaceMinimap: View {
    let circuit: RaceCircuit
    let view: Racing.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    var side: CGFloat = 104

    /// Avatar sizes on the map.
    private static let avatar: CGFloat = 18
    private static let myAvatar: CGFloat = 22

    var body: some View {
        let track = RaceCourse.course(for: circuit).track
        let theme = circuit.theme
        let cars = view.cars.sorted { a, b in a.id != me && b.id == me }   // mine on top
        let myColor = players.first(where: { $0.id == me }).map { Color(player: $0) } ?? .white
        Canvas { ctx, size in
            guard let bounds = track.bounds else { return }
            let pad = Double(Self.myAvatar / 2) + 2
            let fit = RaceCamera.fit(bounds: bounds, side: Double(min(size.width, size.height)), padding: pad)
            func toMini(_ p: Vec2) -> CGPoint { ((p - fit.origin) * fit.scale + fit.inset).cgPoint }
            let road = Path { p in
                p.addLines(track.centerline.points.map(toMini))
                p.closeSubpath()
            }
            // A light edge round a road-coloured band, so it reads on glass over any scenery.
            ctx.stroke(road, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
            ctx.stroke(road, with: .color(Color(race: theme.road)), style: StrokeStyle(lineWidth: 5, lineJoin: .round))

            // The start/finish line: a short black-and-white bar across the road.
            let start = track.pose(atDistance: 0)
            let across = Vec2(angle: start.heading).perpendicular * (6 / max(fit.scale, 1e-6))
            var line = Path()
            line.move(to: toMini(start.position - across))
            line.addLine(to: toMini(start.position + across))
            ctx.stroke(line, with: .color(.white), lineWidth: 3)
            ctx.stroke(line, with: .color(.black), style: StrokeStyle(lineWidth: 3, dash: [1.5, 1.5]))

            for car in cars {
                let p = toMini(car.position)
                let isMe = car.id == me
                let r = (isMe ? Self.myAvatar : Self.avatar) / 2
                var dot = ctx
                if car.isFinished { dot.opacity = 0.5 }
                let disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                dot.addFilter(.shadow(color: .black.opacity(0.35), radius: 1.5, y: 1))
                if let avatar = ctx.resolveSymbol(id: car.id) {
                    dot.draw(avatar, at: p, anchor: .center)
                } else {
                    let color = players.first(where: { $0.id == car.id }).map { Color(player: $0) } ?? .gray
                    dot.fill(disc, with: .color(color))
                }
                if isMe {
                    let ring = Path(ellipseIn: CGRect(x: p.x - r - 1.5, y: p.y - r - 1.5, width: r * 2 + 3, height: r * 2 + 3))
                    ctx.stroke(ring, with: .color(.white), lineWidth: 3.5)
                    ctx.stroke(ring, with: .color(myColor), lineWidth: 2)
                }
            }
        } symbols: {
            ForEach(players) { player in
                PlayerAvatarView(player: player, size: player.id == me ? Self.myAvatar : Self.avatar)
                    .tag(player.id)
            }
        }
        .frame(width: side, height: side)
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .accessibilityHidden(true)
    }
}
#endif
