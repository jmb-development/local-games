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

/// Fixed colours of the karting world (themes add the per-circuit road, kerb and ground colours). Fixed, not
/// adaptive: a race track looks the same day or night, and the HUD on top uses glass so it reads in both schemes.
enum RaceColors {
    static let laneDash = Color.white.opacity(0.55)
    static let pad = Color(red: 1, green: 0.55, blue: 0.12)
    static let padArrow = Color(red: 1, green: 0.95, blue: 0.6)
    static let gift = Color(red: 0.98, green: 0.42, blue: 0.62)
    static let ribbon = Color.white
    static let marble = Color(red: 0.35, green: 0.6, blue: 0.98)
    static let cork = Color(red: 0.78, green: 0.58, blue: 0.36)
    static let syrup = Color(red: 0.86, green: 0.52, blue: 0.12)
    static let shield = Color(red: 0.45, green: 0.95, blue: 0.85)
    static let flame = Color(red: 1, green: 0.55, blue: 0.1)
    static let flameCore = Color(red: 1, green: 0.93, blue: 0.5)
    static let rocketFlame = Color(red: 1, green: 0.3, blue: 0.15)

    /// Drift spark colour for a charge tier (0 = still charging).
    static func spark(tier: Int) -> Color {
        switch tier {
        case 0: return Color.white.opacity(0.8)
        case 1: return Color(red: 0.3, green: 0.65, blue: 1)
        case 2: return Color(red: 1, green: 0.6, blue: 0.15)
        default: return Color(red: 0.8, green: 0.4, blue: 1)
        }
    }
}

/// A closed `Path` through a track's centreline.
func centerlinePath(_ track: Track) -> Path {
    Path { p in
        p.addLines(track.centerline.points.map(\.cgPoint))
        p.closeSubpath()
    }
}

/// The race world for one frame: the themed ground, road with kerbs and lane dashes, boost pads, item boxes, the
/// chequered start line, marbles, flying items and the karts (with drift sparks, boost flames and shields), drawn
/// around a chase camera (my kart points up the screen) at a zoom that shows about a quarter of the lap.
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
        /// The ground pattern (stripes, checks or tile grout), filled or stroked in the theme's second colour.
        let pattern: Path
        let patternIsStroked: Bool
    }

    /// Paths of the circuits drawn recently (a match uses one; a few cover rematches and switching views).
    private static let pathCache = TrackCache<TrackPaths>(capacity: 4)

    private static func paths(_ id: RaceTrackID) -> TrackPaths {
        pathCache.value(for: id) { makePaths(RaceTracks.info(id)) }
    }

    private static func makePaths(_ info: RaceTrackInfo) -> TrackPaths {
        var pattern = Path()
        var stroked = false
        if let bounds = info.track.bounds?.expanded(by: 600) {
            switch info.theme.pattern {
            case .stripes:
                // Mown stripes in the grass (or a carpet's pile) give a sense of speed.
                var y = (bounds.min.y / 120).rounded(.down) * 120
                while y < bounds.max.y {
                    pattern.addRect(CGRect(x: bounds.min.x, y: y, width: bounds.width, height: 60))
                    y += 120
                }
            case .checks:
                let cell = 90.0
                var row = Int((bounds.min.y / cell).rounded(.down))
                while Double(row) * cell < bounds.max.y {
                    var col = Int((bounds.min.x / cell).rounded(.down))
                    while Double(col) * cell < bounds.max.x {
                        if (row + col).isMultiple(of: 2) {
                            pattern.addRect(CGRect(x: Double(col) * cell, y: Double(row) * cell, width: cell, height: cell))
                        }
                        col += 1
                    }
                    row += 1
                }
            case .tiles:
                stroked = true
                let cell = 110.0
                var x = (bounds.min.x / cell).rounded(.down) * cell
                while x < bounds.max.x {
                    pattern.move(to: CGPoint(x: x, y: bounds.min.y))
                    pattern.addLine(to: CGPoint(x: x, y: bounds.max.y))
                    x += cell
                }
                var y = (bounds.min.y / cell).rounded(.down) * cell
                while y < bounds.max.y {
                    pattern.move(to: CGPoint(x: bounds.min.x, y: y))
                    pattern.addLine(to: CGPoint(x: bounds.max.x, y: y))
                    y += cell
                }
            }
        }
        return TrackPaths(road: centerlinePath(info.track), pattern: pattern, patternIsStroked: stroked)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, scene: RaceFrame, me: PlayerID, players: [PlayerInfo]) {
        let info = RaceTracks.info(scene.trackID)
        let course = RaceCourse.course(scene.trackID)
        let track = info.track
        let viewSize = Vec2(size)
        let scale = RaceCamera.scale(viewSize: viewSize, trackLength: track.length)
        let rotation = RaceCamera.rotation(forHeading: scene.cameraHeading)
        let time = scene.view.raceTime
        var world = drawWorld(&ctx, size: size, info: info, camera: scene.camera, rotation: rotation, scale: scale)
        drawPads(&world, course: course, time: time)
        drawBoxes(&world, course: course, view: scene.view, time: time)
        for trap in scene.view.traps ?? [] { drawMarble(&world, at: trap.position) }
        for shot in scene.view.shots ?? [] { drawShot(&world, shot: shot, time: time) }
        let cars = scene.view.cars.sorted { a, b in a.id != me && b.id == me }   // mine on top
        for car in cars {
            let screen = RaceCamera.toScreen(car.position, camera: scene.camera, heading: scene.cameraHeading,
                                             scale: scale, viewSize: viewSize)
            guard screen.x > -60, screen.y > -60, screen.x < viewSize.x + 60, screen.y < viewSize.y + 60 else { continue }
            drawCar(&ctx, car: car, at: screen.cgPoint, screenHeading: car.heading + rotation, scale: scale,
                    player: players.first(where: { $0.id == car.id }), isMe: car.id == me, time: time)
        }
    }

    /// Draws the ground, road and start line and returns the world-space context (for the things on the road).
    static func drawWorld(_ ctx: inout GraphicsContext, size: CGSize, info: RaceTrackInfo, camera: Vec2,
                          rotation: Double, scale: Double) -> GraphicsContext {
        let theme = info.theme
        let track = info.track
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(race: theme.ground)))
        var world = ctx
        world.translateBy(x: size.width * RaceCamera.anchor.x, y: size.height * RaceCamera.anchor.y)
        world.scaleBy(x: scale, y: scale)
        world.rotate(by: .radians(rotation))
        world.translateBy(x: -camera.x, y: -camera.y)
        let cached = paths(info.id)
        if cached.patternIsStroked {
            world.stroke(cached.pattern, with: .color(Color(race: theme.groundAlt)), lineWidth: 5)
        } else {
            world.fill(cached.pattern, with: .color(Color(race: theme.groundAlt)))
        }

        let road = cached.road
        let width = track.halfWidth * 2
        world.stroke(road, with: .color(Color(race: theme.kerbAlt)), style: StrokeStyle(lineWidth: width + 16, lineJoin: .round))
        world.stroke(road, with: .color(Color(race: theme.kerb)),
                     style: StrokeStyle(lineWidth: width + 16, lineJoin: .round, dash: [22, 22]))
        world.stroke(road, with: .color(Color(race: theme.road)), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        world.stroke(road, with: .color(RaceColors.laneDash),
                     style: StrokeStyle(lineWidth: 4, lineCap: .butt, lineJoin: .round, dash: [30, 30]))
        drawStartLine(&world, track: track)
        return world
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

    /// Glowing orange pads with three arrows pointing the way, gently pulsing.
    static func drawPads(_ world: inout GraphicsContext, course: RaceCourse, time: Double) {
        let pulse = 0.75 + 0.25 * sin(time * 6)
        for pad in course.pads {
            var p = world
            p.translateBy(x: pad.center.x, y: pad.center.y)
            p.rotate(by: .radians(pad.heading))
            let l = BoostPad.halfLength, w = BoostPad.halfWidth
            let body = Path(roundedRect: CGRect(x: -l, y: -w, width: l * 2, height: w * 2), cornerRadius: 6)
            p.fill(body, with: .color(RaceColors.pad.opacity(pulse)))
            var arrows = Path()
            for k in 0..<3 {
                let x = -l + 10 + Double(k) * 16
                arrows.move(to: CGPoint(x: x, y: -w + 6))
                arrows.addLine(to: CGPoint(x: x + 10, y: 0))
                arrows.addLine(to: CGPoint(x: x, y: w - 6))
            }
            p.stroke(arrows, with: .color(RaceColors.padArrow), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
    }

    /// Gift-wrapped sugar cubes, slowly turning; a taken box is simply not drawn until it comes back.
    static func drawBoxes(_ world: inout GraphicsContext, course: RaceCourse, view: Racing.PublicView, time: Double) {
        for (i, box) in course.boxes.enumerated() where view.hasBox(i) {
            var b = world
            b.translateBy(x: box.center.x, y: box.center.y)
            b.rotate(by: .radians(time * 1.6 + Double(i)))
            let s = 9.0
            let cube = Path(roundedRect: CGRect(x: -s, y: -s, width: s * 2, height: s * 2), cornerRadius: 3)
            var shadow = b
            shadow.translateBy(x: 2, y: 3)
            shadow.fill(cube, with: .color(.black.opacity(0.25)))
            b.fill(cube, with: .color(RaceColors.gift))
            b.fill(Path(CGRect(x: -2, y: -s, width: 4, height: s * 2)), with: .color(RaceColors.ribbon))
            b.fill(Path(CGRect(x: -s, y: -2, width: s * 2, height: 4)), with: .color(RaceColors.ribbon))
            b.stroke(cube, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
        }
    }

    static func drawMarble(_ world: inout GraphicsContext, at p: Vec2) {
        let r = 7.0
        world.fill(Path(ellipseIn: CGRect(x: p.x - r + 2, y: p.y - r + 3, width: r * 2, height: r * 2)),
                   with: .color(.black.opacity(0.25)))
        world.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(RaceColors.marble))
        world.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 4, width: 3.5, height: 3.5)), with: .color(.white.opacity(0.85)))
    }

    static func drawShot(_ world: inout GraphicsContext, shot: Racing.ShotView, time: Double) {
        switch shot.kind {
        case .cork:
            var c = world
            c.translateBy(x: shot.x, y: shot.y)
            c.rotate(by: .radians(shot.heading))
            c.fill(Path(roundedRect: CGRect(x: -8, y: -5, width: 16, height: 10), cornerRadius: 4), with: .color(RaceColors.cork))
            c.fill(Path(roundedRect: CGRect(x: 4, y: -5, width: 4, height: 10), cornerRadius: 2),
                   with: .color(RaceColors.cork.opacity(0.6)))
        case .syrup:
            // A shrinking warning ring round the target, then the drop lands.
            let left = Double(shot.landsIn ?? 0) / Double(RaceItems.syrupFallSteps)
            let r = 14 + 26 * left
            world.stroke(Path(ellipseIn: CGRect(x: shot.x - r, y: shot.y - r, width: r * 2, height: r * 2)),
                         with: .color(RaceColors.syrup.opacity(0.9)), lineWidth: 3)
            world.fill(Path(ellipseIn: CGRect(x: shot.x - r, y: shot.y - r, width: r * 2, height: r * 2)),
                       with: .color(RaceColors.syrup.opacity(0.18)))
        }
    }

    static func drawCar(_ ctx: inout GraphicsContext, car: Racing.CarView, at point: CGPoint, screenHeading: Double,
                        scale: Double, player: PlayerInfo?, isMe: Bool, time: Double) {
        let color = player.map { Color(player: $0) } ?? .gray
        let kart = car.kart
        let length = CGFloat(max(26 * scale, 20)), width = CGFloat(max(15 * scale, 12))
        let body = Path(roundedRect: CGRect(x: -length / 2, y: -width / 2, width: length, height: width),
                        cornerRadius: width / 2)
        // Purely visual: a drifting kart turns its nose into the bend, and a spun-out one twirls round once.
        var visual = screenHeading + Double(kart.driftSide) * 0.3
        if kart.spin > 0 {
            visual += 2 * .pi * (1 - Double(kart.spin) / Double(RaceKart.spinSteps))
        }

        if car.isShielded {
            let r = length * 0.85
            let bubble = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
            ctx.fill(bubble, with: .color(RaceColors.shield.opacity(0.22)))
            ctx.stroke(bubble, with: .color(RaceColors.shield.opacity(0.85)), lineWidth: 2.5)
        }

        var carCtx = ctx
        if car.isFinished { carCtx.opacity = 0.55 }   // finished karts are ghosts
        carCtx.translateBy(x: point.x, y: point.y)
        carCtx.rotate(by: .radians(visual))
        if kart.isBoosting {
            // Flame out of the back, flickering.
            let flicker = 0.8 + 0.2 * sin(time * 40 + Double(point.x))
            let big = kart.rocket > 0 ? 1.6 : 1.0
            let flameLength = length * 0.7 * big * flicker
            var flame = Path()
            flame.move(to: CGPoint(x: -length / 2, y: -width * 0.35))
            flame.addLine(to: CGPoint(x: -length / 2 - flameLength, y: 0))
            flame.addLine(to: CGPoint(x: -length / 2, y: width * 0.35))
            flame.closeSubpath()
            carCtx.fill(flame, with: .color(kart.rocket > 0 ? RaceColors.rocketFlame : RaceColors.flame))
            var core = Path()
            core.move(to: CGPoint(x: -length / 2, y: -width * 0.18))
            core.addLine(to: CGPoint(x: -length / 2 - flameLength * 0.55, y: 0))
            core.addLine(to: CGPoint(x: -length / 2, y: width * 0.18))
            core.closeSubpath()
            carCtx.fill(core, with: .color(RaceColors.flameCore))
        }
        if kart.driftSide != 0 {
            // Sparks from both back wheels, coloured by the charge built so far.
            let spark = RaceColors.spark(tier: kart.driftTier)
            let r = max(2.5, Double(width) * (kart.driftTier > 0 ? 0.28 : 0.18))
            for side in [-1.0, 1.0] {
                for k in 0..<3 {
                    let jitter = sin(time * 31 + Double(k) * 2.1 + side) * 3
                    let x = -Double(length) / 2 - Double(k) * r * 1.4 - 2
                    let y = side * Double(width) / 2 + jitter
                    carCtx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                with: .color(spark.opacity(1 - Double(k) * 0.28)))
                }
            }
        }
        var shadow = carCtx
        shadow.translateBy(x: 2, y: 3)
        shadow.fill(body, with: .color(.black.opacity(0.3)))
        carCtx.fill(body, with: .color(color))
        carCtx.stroke(body, with: .color(.white.opacity(0.85)), lineWidth: isMe ? 2.5 : 1.5)
        let windscreen = Path(roundedRect: CGRect(x: length * 0.08, y: -width * 0.32, width: length * 0.2, height: width * 0.64),
                              cornerRadius: 2)
        carCtx.fill(windscreen, with: .color(.black.opacity(0.5)))
        if kart.sticky > 0 {
            // Syrup dripping over the kart.
            carCtx.fill(Path(ellipseIn: CGRect(x: -length * 0.3, y: -width * 0.45, width: length * 0.6, height: width * 0.9)),
                        with: .color(RaceColors.syrup.opacity(0.7)))
        }

        // The name stays upright. My kart always points up the screen, so a label on it would cover the road ahead.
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

/// Bird's-eye view of the whole circuit with a dot per kart, for the HUD corner.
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
