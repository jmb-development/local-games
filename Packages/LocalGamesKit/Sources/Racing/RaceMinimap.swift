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
/// with my kart. On the solid warm HUD surface, so it reads over the light kitchen scene.
///
/// Built to cost almost nothing per snapshot: the road is its own view, drawn once per circuit, and the karts are
/// passed in already placed on the map and rounded to half a point (`dots(for:...)`), so the karts' layer is only
/// redrawn when a kart has visibly moved (a kart moves about a quarter of a point per snapshot on the map).
struct RaceMinimap: View {
    let circuit: RaceCircuit
    let dots: [RaceMinimapDot]
    let me: PlayerID
    let players: [PlayerInfo]
    var side: CGFloat = 104

    /// Rival mark size and my avatar size on the map.
    static let mark: CGFloat = 15
    static let myAvatar: CGFloat = 22
    /// Space kept round the road for my avatar.
    static var padding: Double { Double(myAvatar / 2) + 2 }

    var body: some View {
        ZStack {
            MinimapRoad(circuit: circuit, side: side)
                .equatable()
            MinimapDots(dots: dots, me: me, players: players)
                .equatable()
        }
        .frame(width: side, height: side)
        .padding(6)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityHidden(true)
    }

    /// The karts in `view`, placed on a map of `circuit` `side` points square (mine last, so it draws on top).
    static func dots(for view: Racing.PublicView, circuit: RaceCircuit, me: PlayerID, side: CGFloat) -> [RaceMinimapDot] {
        let map = MinimapGeometry.map(for: circuit, side: Double(side))
        let cars = view.cars.sorted { a, b in a.id != me && b.id == me }
        return cars.map { car in
            let p = map.point(car.position)
            return RaceMinimapDot(id: car.id, x: Int((p.x * 2).rounded()), y: Int((p.y * 2).rounded()),
                                  isFinished: car.isFinished)
        }
    }
}

/// A kart on the minimap, in half points.
struct RaceMinimapDot: Equatable, Identifiable {
    let id: PlayerID
    let x: Int
    let y: Int
    let isFinished: Bool

    var point: CGPoint { CGPoint(x: Double(x) / 2, y: Double(y) / 2) }
}

/// The map transform and road outline for a circuit, worked out once per circuit and map size.
@MainActor
enum MinimapGeometry {
    struct Map {
        let origin: Vec2
        let scale: Double
        let inset: Vec2
        /// The centreline on the map.
        let road: [CGPoint]
        let startA: CGPoint
        let startB: CGPoint

        func point(_ p: Vec2) -> CGPoint { ((p - origin) * scale + inset).cgPoint }
    }

    private static var cache: [String: Map] = [:]

    static func map(for circuit: RaceCircuit, side: Double) -> Map {
        let key = "\(circuit.key)-\(side)"
        if let hit = cache[key] { return hit }
        let track = RaceCourse.course(for: circuit).track
        let bounds = track.bounds ?? AABB(min: Vec2(0, 0), max: Vec2(1, 1))
        let fit = RaceCamera.fit(bounds: bounds, side: side, padding: RaceMinimap.padding)
        func toMini(_ p: Vec2) -> CGPoint { ((p - fit.origin) * fit.scale + fit.inset).cgPoint }
        let start = track.pose(atDistance: 0)
        let across = Vec2(angle: start.heading).perpendicular * (6 / max(fit.scale, 1e-6))
        let map = Map(origin: fit.origin, scale: fit.scale, inset: fit.inset, road: track.centerline.points.map(toMini),
                      startA: toMini(start.position - across), startB: toMini(start.position + across))
        if cache.count > 16 { cache.removeAll() }
        cache[key] = map
        return map
    }
}

/// The road and start line: drawn once per circuit (equal while the circuit is).
private struct MinimapRoad: View, Equatable {
    let circuit: RaceCircuit
    let side: CGFloat

    static func == (a: MinimapRoad, b: MinimapRoad) -> Bool { a.circuit.key == b.circuit.key && a.side == b.side }

    var body: some View {
        let map = MinimapGeometry.map(for: circuit, side: Double(side))
        // The same toy-track plastic as the road in the 3D view.
        let roadColour = RaceKitchen.plastic(circuit.theme).color
        let chalk = KitchenPalette.chalk.color
        Canvas { ctx, _ in
            let road = Path { p in
                p.addLines(map.road)
                p.closeSubpath()
            }
            // A chalk edge round a road-coloured band, so it reads on the cream surface.
            ctx.stroke(road, with: .color(AppTheme.Ink.secondary.opacity(0.35)),
                       style: StrokeStyle(lineWidth: 9, lineJoin: .round))
            ctx.stroke(road, with: .color(chalk), style: StrokeStyle(lineWidth: 7.5, lineJoin: .round))
            ctx.stroke(road, with: .color(roadColour), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            // The start/finish line: a short chequered bar across the road.
            var line = Path()
            line.move(to: map.startA)
            line.addLine(to: map.startB)
            ctx.stroke(line, with: .color(chalk), lineWidth: 3)
            ctx.stroke(line, with: .color(KitchenPalette.rubber.color), style: StrokeStyle(lineWidth: 3, dash: [1.5, 1.5]))
        }
    }
}

/// The karts: redrawn only when one has moved half a point or more, finished, or a player changed.
private struct MinimapDots: View, Equatable {
    let dots: [RaceMinimapDot]
    let me: PlayerID
    let players: [PlayerInfo]

    /// What a Canvas symbol stands for.
    private enum Symbol: Hashable {
        case avatar(PlayerID)
        case mark(PlayerID)
    }

    var body: some View {
        let myColor = players.first(where: { $0.id == me }).map { Color(player: $0) } ?? KitchenPalette.chalk.color
        let chalk = KitchenPalette.chalk.color
        Canvas { ctx, _ in
            for dot in dots {
                let p = dot.point
                let isMe = dot.id == me
                var shape = ctx
                if dot.isFinished { shape.opacity = 0.5 }
                shape.addFilter(.shadow(color: AppTheme.Shadow.warm.opacity(0.35), radius: 1.5, y: 1))
                if let symbol = ctx.resolveSymbol(id: isMe ? Symbol.avatar(dot.id) : Symbol.mark(dot.id)) {
                    shape.draw(symbol, at: p, anchor: .center)
                } else {
                    let r = RaceMinimap.mark / 2
                    let color = players.first(where: { $0.id == dot.id }).map { Color(player: $0) } ?? chalk
                    shape.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(color))
                }
                if isMe {
                    let r = RaceMinimap.myAvatar / 2
                    let ring = Path(ellipseIn: CGRect(x: p.x - r - 1.5, y: p.y - r - 1.5, width: r * 2 + 3, height: r * 2 + 3))
                    ctx.stroke(ring, with: .color(chalk), lineWidth: 3.5)
                    ctx.stroke(ring, with: .color(myColor), lineWidth: 2)
                }
            }
        } symbols: {
            ForEach(players) { player in
                if player.id == me {
                    PlayerAvatarView(player: player, size: RaceMinimap.myAvatar)
                        .tag(Symbol.avatar(player.id))
                } else {
                    MiniMark(colorIndex: player.colorIndex, size: RaceMinimap.mark)
                        .tag(Symbol.mark(player.id))
                }
            }
        }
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
