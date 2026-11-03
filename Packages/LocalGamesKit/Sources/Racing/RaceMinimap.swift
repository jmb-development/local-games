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
/// every rival as their shape mark in their colour (so colour is never the only cue), and my kart as my avatar
/// ringed in my colour, drawn on top; finished karts fade. North-up, so it reads like a map while the 3D view turns
/// with my kart.
struct RaceMinimap: View {
    let circuit: RaceCircuit
    let view: Racing.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    var side: CGFloat = 104

    /// Rival mark size and my avatar size on the map.
    private static let mark: CGFloat = 15
    private static let myAvatar: CGFloat = 22

    /// What a Canvas symbol stands for.
    private enum Symbol: Hashable {
        case avatar(PlayerID)
        case mark(PlayerID)
    }

    var body: some View {
        let track = RaceCourse.course(for: circuit).track
        let theme = circuit.theme
        let cars = view.cars.sorted { a, b in a.id != me && b.id == me }   // mine on top
        let myColor = players.first(where: { $0.id == me }).map { Color(player: $0) } ?? KitchenPalette.chalk.color
        let chalk = KitchenPalette.chalk.color
        Canvas { ctx, size in
            guard let bounds = track.bounds else { return }
            let pad = Double(Self.myAvatar / 2) + 2
            let fit = RaceCamera.fit(bounds: bounds, side: Double(min(size.width, size.height)), padding: pad)
            func toMini(_ p: Vec2) -> CGPoint { ((p - fit.origin) * fit.scale + fit.inset).cgPoint }
            let road = Path { p in
                p.addLines(track.centerline.points.map(toMini))
                p.closeSubpath()
            }
            // A chalk edge round a road-coloured band, so it reads on glass over any scenery.
            ctx.stroke(road, with: .color(chalk.opacity(0.9)), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
            ctx.stroke(road, with: .color(Color(race: theme.road)), style: StrokeStyle(lineWidth: 5, lineJoin: .round))

            // The start/finish line: a short chequered bar across the road.
            let start = track.pose(atDistance: 0)
            let across = Vec2(angle: start.heading).perpendicular * (6 / max(fit.scale, 1e-6))
            var line = Path()
            line.move(to: toMini(start.position - across))
            line.addLine(to: toMini(start.position + across))
            ctx.stroke(line, with: .color(chalk), lineWidth: 3)
            ctx.stroke(line, with: .color(KitchenPalette.rubber.color), style: StrokeStyle(lineWidth: 3, dash: [1.5, 1.5]))

            for car in cars {
                let p = toMini(car.position)
                let isMe = car.id == me
                var dot = ctx
                if car.isFinished { dot.opacity = 0.5 }
                dot.addFilter(.shadow(color: AppTheme.Shadow.warm.opacity(0.35), radius: 1.5, y: 1))
                if let symbol = ctx.resolveSymbol(id: isMe ? Symbol.avatar(car.id) : Symbol.mark(car.id)) {
                    dot.draw(symbol, at: p, anchor: .center)
                } else {
                    let r = Self.mark / 2
                    let color = players.first(where: { $0.id == car.id }).map { Color(player: $0) } ?? chalk
                    dot.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(color))
                }
                if isMe {
                    let r = Self.myAvatar / 2
                    let ring = Path(ellipseIn: CGRect(x: p.x - r - 1.5, y: p.y - r - 1.5, width: r * 2 + 3, height: r * 2 + 3))
                    ctx.stroke(ring, with: .color(chalk), lineWidth: 3.5)
                    ctx.stroke(ring, with: .color(myColor), lineWidth: 2)
                }
            }
        } symbols: {
            ForEach(players) { player in
                if player.id == me {
                    PlayerAvatarView(player: player, size: Self.myAvatar)
                        .tag(Symbol.avatar(player.id))
                } else {
                    MiniMark(colorIndex: player.colorIndex, size: Self.mark)
                        .tag(Symbol.mark(player.id))
                }
            }
        }
        .frame(width: side, height: side)
        .padding(6)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A rival on the minimap: their shape mark in their bright colour with a chalk rim.
private struct MiniMark: View {
    let colorIndex: Int
    let size: CGFloat

    var body: some View {
        let symbol = PlayerTint.markSymbol(forIndex: colorIndex)
        ZStack {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .heavy))
                .foregroundStyle(KitchenPalette.chalk.color)
            Image(systemName: symbol)
                .font(.system(size: size * 0.72, weight: .bold))
                .foregroundStyle(Color(paletteIndex: colorIndex))
        }
        .frame(width: size + 4, height: size + 4)
    }
}
#endif
