#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Colours of the circuit. Fixed (not adaptive): a race track looks the same day or night, and the HUD on top
/// uses glass so it reads in both colour schemes.
enum RaceColors {
    static let grass = Color(red: 0.36, green: 0.62, blue: 0.32)
    static let grassStripe = Color(red: 0.33, green: 0.58, blue: 0.29)
    static let asphalt = Color(red: 0.27, green: 0.28, blue: 0.31)
    static let kerbRed = Color(red: 0.86, green: 0.22, blue: 0.2)
    static let kerbWhite = Color(white: 0.96)
    static let laneDash = Color.white.opacity(0.55)
}

/// A closed `Path` through a track's centreline.
func centerlinePath(_ track: Track) -> Path {
    Path { p in
        p.addLines(track.centerline.points.map(\.cgPoint))
        p.closeSubpath()
    }
}

/// The race world for one frame: grass, road with kerbs and lane dashes, the chequered start line and the cars,
/// drawn around a chase camera (my car points up the screen) at a zoom that shows about a quarter of the lap.
struct RaceWorldView: View {
    let scene: RaceFrame
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        let scene = self.scene, me = self.me, players = self.players
        Canvas { ctx, size in
            RaceRenderer.draw(&ctx, size: size, scene: scene, me: me, players: players)
        }
        // Rasterise through Metal: the full-lap strokes are too heavy to redraw on the CPU every frame.
        .drawingGroup()
    }
}

/// Stateless drawing routines (no view state, no actor isolation) used by `RaceWorldView`'s `Canvas`.
enum RaceRenderer {
    /// The static paths for a circuit, built once per circuit instead of every frame.
    private struct TrackPaths: Sendable {
        let road: Path
        let stripes: Path
    }

    /// Paths of the circuits drawn recently (a match uses one; a few cover rematches and switching views).
    private static let pathCache = TrackCache<TrackPaths>(capacity: 4)

    private static func paths(_ id: RaceTrackID) -> TrackPaths {
        pathCache.value(for: id) { makePaths(RaceTracks.track(id)) }
    }

    private static func makePaths(_ track: Track) -> TrackPaths {
        // Mown stripes in the grass give a sense of speed.
        var stripes = Path()
        if let bounds = track.bounds?.expanded(by: 600) {
            var y = (bounds.min.y / 120).rounded(.down) * 120
            while y < bounds.max.y {
                stripes.addRect(CGRect(x: bounds.min.x, y: y, width: bounds.width, height: 60))
                y += 120
            }
        }
        return TrackPaths(road: centerlinePath(track), stripes: stripes)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, scene: RaceFrame, me: PlayerID, players: [PlayerInfo]) {
        let track = RaceTracks.track(scene.trackID)
        let viewSize = Vec2(size)
        let scale = RaceCamera.scale(viewSize: viewSize, trackLength: track.length)
        let rotation = RaceCamera.rotation(forHeading: scene.cameraHeading)
        drawWorld(&ctx, size: size, track: track, trackID: scene.trackID, camera: scene.camera, rotation: rotation,
                  scale: scale)
        let cars = scene.view.cars.sorted { a, b in a.id != me && b.id == me }   // mine on top
        for car in cars {
            let screen = RaceCamera.toScreen(car.position, camera: scene.camera, heading: scene.cameraHeading,
                                             scale: scale, viewSize: viewSize)
            guard screen.x > -60, screen.y > -60, screen.x < viewSize.x + 60, screen.y < viewSize.y + 60 else { continue }
            drawCar(&ctx, car: car, at: screen.cgPoint, screenHeading: car.heading + rotation, scale: scale,
                    player: players.first(where: { $0.id == car.id }), isMe: car.id == me)
        }
    }

    static func drawWorld(_ ctx: inout GraphicsContext, size: CGSize, track: Track, trackID: RaceTrackID, camera: Vec2,
                          rotation: Double, scale: Double) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(RaceColors.grass))
        var world = ctx
        world.translateBy(x: size.width * RaceCamera.anchor.x, y: size.height * RaceCamera.anchor.y)
        world.scaleBy(x: scale, y: scale)
        world.rotate(by: .radians(rotation))
        world.translateBy(x: -camera.x, y: -camera.y)
        let cached = paths(trackID)
        world.fill(cached.stripes, with: .color(RaceColors.grassStripe))

        let road = cached.road
        let width = track.halfWidth * 2
        world.stroke(road, with: .color(RaceColors.kerbWhite), style: StrokeStyle(lineWidth: width + 16, lineJoin: .round))
        world.stroke(road, with: .color(RaceColors.kerbRed),
                     style: StrokeStyle(lineWidth: width + 16, lineJoin: .round, dash: [22, 22]))
        world.stroke(road, with: .color(RaceColors.asphalt), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        world.stroke(road, with: .color(RaceColors.laneDash),
                     style: StrokeStyle(lineWidth: 4, lineCap: .butt, lineJoin: .round, dash: [30, 30]))
        drawStartLine(&world, track: track)
    }

    /// A two-row chequered strip across the road at the start/finish line.
    static func drawStartLine(_ world: inout GraphicsContext, track: Track) {
        let pose = track.pose(atDistance: 0)
        var line = world
        line.translateBy(x: pose.position.x, y: pose.position.y)
        line.rotate(by: .radians(pose.heading))
        let square = 10.0
        let columns = Int((track.halfWidth * 2 / square).rounded())
        var black = Path(), white = Path()
        for row in 0..<2 {
            for col in 0..<columns {
                let rect = CGRect(x: Double(row) * square - square, y: -track.halfWidth + Double(col) * square,
                                  width: square, height: square)
                if (row + col).isMultiple(of: 2) { black.addRect(rect) } else { white.addRect(rect) }
            }
        }
        line.fill(white, with: .color(.white))
        line.fill(black, with: .color(.black))
    }

    static func drawCar(_ ctx: inout GraphicsContext, car: Racing.CarView, at point: CGPoint, screenHeading: Double,
                        scale: Double, player: PlayerInfo?, isMe: Bool) {
        let color = player.map { Color(player: $0) } ?? .gray
        let length = CGFloat(max(26 * scale, 20)), width = CGFloat(max(15 * scale, 12))
        let body = Path(roundedRect: CGRect(x: -length / 2, y: -width / 2, width: length, height: width),
                        cornerRadius: width / 2)

        var carCtx = ctx
        if car.isFinished { carCtx.opacity = 0.55 }   // finished cars are ghosts
        carCtx.translateBy(x: point.x, y: point.y)
        carCtx.rotate(by: .radians(screenHeading))
        var shadow = carCtx
        shadow.translateBy(x: 2, y: 3)
        shadow.fill(body, with: .color(.black.opacity(0.3)))
        carCtx.fill(body, with: .color(color))
        carCtx.stroke(body, with: .color(.white.opacity(0.85)), lineWidth: isMe ? 2.5 : 1.5)
        let windscreen = Path(roundedRect: CGRect(x: length * 0.08, y: -width * 0.32, width: length * 0.2, height: width * 0.64),
                              cornerRadius: 2)
        carCtx.fill(windscreen, with: .color(.black.opacity(0.5)))

        // The name stays upright. My car always points up the screen, so a label on it would cover the road ahead.
        guard !isMe, let label = player?.name, !label.isEmpty else { return }
        let text = ctx.resolve(Text(label).font(.caption2.weight(.bold)).foregroundStyle(.white))
        let textSize = text.measure(in: CGSize(width: 120, height: 30))
        let labelCenter = CGPoint(x: point.x, y: point.y - length / 2 - 12)
        let pill = CGRect(x: labelCenter.x - textSize.width / 2 - 6, y: labelCenter.y - textSize.height / 2 - 2,
                          width: textSize.width + 12, height: textSize.height + 4)
        ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(color.opacity(0.9)))
        ctx.draw(text, at: labelCenter, anchor: .center)
    }
}

/// Bird's-eye view of the whole circuit with a dot per car, for the HUD corner.
struct RaceMinimap: View {
    let view: Racing.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    var side: CGFloat = 104

    var body: some View {
        Canvas { ctx, size in
            let track = RaceTracks.track(view.trackID)
            guard let bounds = track.bounds else { return }
            let fit = RaceCamera.fit(bounds: bounds, side: Double(min(size.width, size.height)), padding: 6)
            func toMini(_ p: Vec2) -> CGPoint { ((p - fit.origin) * fit.scale + fit.inset).cgPoint }
            let road = Path { p in
                p.addLines(track.centerline.points.map(toMini))
                p.closeSubpath()
            }
            ctx.stroke(road, with: .color(.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
            let start = toMini(track.point(atDistance: 0))
            ctx.fill(Path(ellipseIn: CGRect(x: start.x - 3, y: start.y - 3, width: 6, height: 6)), with: .color(.primary))
            for car in view.cars.sorted(by: { a, b in a.id != me && b.id == me }) {
                let p = toMini(car.position)
                let r: CGFloat = car.id == me ? 6 : 4
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                let color = players.first(where: { $0.id == car.id }).map { Color(player: $0) } ?? Color.gray
                ctx.fill(dot, with: .color(color))
                if car.id == me { ctx.stroke(dot, with: .color(.white), lineWidth: 2) }
            }
        }
        .frame(width: side, height: side)
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .accessibilityHidden(true)
    }
}
#endif
