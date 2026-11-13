#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Fixed colours of the tabletop (a table looks the same day or night; the HUD sits on solid crockery). Kitchen
/// palette tones: linen, gingham, leaf-green peas, butter, cool duck-egg for bubbles and frost.
enum DuelColors {
    static let cloth = KitchenPalette.linen.color
    static let check = KitchenPalette.ginghamCheck.color.opacity(KitchenPalette.ginghamOpacity2D)
    static let pea = KitchenPalette.leaf.color
    static let butter = KitchenPalette.butter.color
    static let shadow = KitchenPalette.contact.color.opacity(0.2)
    static let bubble = HexColor(0x8CCFD8).color
    static let syrup = KitchenPalette.syrup.color
    static let burn = KitchenPalette.tomato.mixed(with: KitchenPalette.butter, amount: 0.35).color
    static let frost = HexColor(0xCFE7EC).color
    static let chalk = KitchenPalette.chalk.color
    static let ink = KitchenPalette.contact.color
}

/// Back-to-front drawing layers a perk package can draw into (spec §5.2).
enum DuelLayer {
    /// 1: over the cloth and zone (a sliding Tablecloth yank).
    case cloth
    /// 3: ground objects at low opacity (whirlpool, pepper cloud, mines, coaster) and my own auras.
    case ground
    /// 4: right after the clutter (cutting boards).
    case clutter
    /// 5: after the knocked-out figures (the toaster marker).
    case splats
    /// 6: decoys and the sous chef (owner ring, no name or bar).
    case summons
    /// 8: above the fighters (Lazy Susan orbiters).
    case aboveFighters
    /// 9: after the peas (the Plate Swap telegraph line).
    case afterShots
}

/// What a package draw hook gets, in world units (the context is already scaled to the table).
struct DuelScene {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let mySeat: Int?
    let players: [PlayerInfo]
    let seatColors: [Int: Color]
    /// Seconds (display clock), for wobbles and spins.
    let time: Double

    func color(seat: Int) -> Color { seatColors[seat] ?? DuelColors.pea }
    /// Fighters with their seats.
    var seated: [(fighter: PerkDuel.FighterView, seat: Int)] { Array(zip(view.fighters, view.seatList)) }
}

/// The drawing surface of one perk package (all hooks have empty defaults).
protocol DuelCanvasLayer {
    /// Draw into one of the shared layers.
    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene)
    /// Layer 7: on a living figure, after the body and Foundation statuses (rims, glints, potato, spoon glow).
    /// `ctx` already carries the figure's opacity.
    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene)
    /// Layer 9: a pea of a special kind. Return true when drawn (plain peas are Foundation's).
    static func drawShot(_ ctx: inout GraphicsContext, _ shot: PerkDuel.ShotView, color: Color, _ scene: DuelScene) -> Bool
    /// Layer 10: a pop kind Foundation doesn't draw. Return true when drawn.
    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool
}

extension DuelCanvasLayer {
    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene) {}
    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene) {}
    static func drawShot(_ ctx: inout GraphicsContext, _ shot: PerkDuel.ShotView, color: Color, _ scene: DuelScene) -> Bool { false }
    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool { false }
}

/// The tabletop, redrawn every display frame from the client's interpolated (and, for me, predicted) scene,
/// through the follow camera: the table is bigger than the screen, so this is a window onto it that glides with
/// my figure. Every figure wears its player's avatar: the avatars are `Canvas` symbols (laid out once, tagged by
/// player id), so a frame only stamps them.
struct DuelArenaView: View {
    let client: DuelClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    /// The screen's safe-area insets (the canvas itself runs edge to edge), so edge markers stay clear of the
    /// Dynamic Island and the rounded corners.
    var safeInsets = EdgeInsets()
    /// HUD boxes on top of the canvas (Leave, scores, minimap, the dodge cluster), in the canvas's own points:
    /// edge markers slide off them.
    var keepOut: [CGRect] = []
    /// How much the table draws on this phone (from the app's graphics tier, read once by the screen).
    var detail = DuelDetail(tier: .standard)

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let now = clock.now()
                guard let frame = client.frame(at: now) else {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(TablePaint.wood))
                    return
                }
                let camera = client.cameraFrame(frame, screen: Vec2(size), at: now)
                DuelRenderer.draw(&ctx, size: size, view: frame, me: me, players: players, time: time,
                                  aimGuide: client.showsAimGuide, camera: camera, stains: client.stains.items,
                                  stainTime: now, flash: { client.flash(seat: $0, at: now) }, safeInsets: safeInsets,
                                  keepOut: keepOut, detail: detail,
                                  drop: frame.phase == .countdown ? client.dropElapsed(round: frame.round, at: now) : nil,
                                  shotVelocity: client.shotVelocity)
            } symbols: {
                ForEach(players) { player in
                    PlayerAvatarView(player: player, size: DuelRenderer.avatarSymbolSize)
                        .tag(player.id)
                    DuelNameTag(name: player.name)
                        .tag(DuelSymbol.name(player.id))
                }
            }
        }
        .onAppear { DuelTextures.prewarm(pixels: detail.textureSize) }
    }
}

/// Stateless drawing routines for the arena `Canvas`.
enum DuelRenderer {
    /// Point size the avatar symbols are laid out at (a little over a figure's size on a large phone).
    static let avatarSymbolSize: CGFloat = 40
    /// World-unit width of the player-colour ring round the avatar.
    static let ringWidth: Double = 2.5

    /// Every package's drawing, in call order. Already complete: packages never edit this list.
    static let layers: [any DuelCanvasLayer.Type] = [TradeOffCanvas.self, PeaCanvas.self, RollCanvas.self,
                                                      GroundCanvas.self, RareCanvas.self]

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, view: PerkDuel.PublicView, me: PlayerID,
                     players: [PlayerInfo], time: Double, aimGuide: Bool = false, camera: DuelCamera,
                     stains: [DuelStains.Stain] = [], stainTime: Double = 0, flash: (Int) -> Double = { _ in 0 },
                     safeInsets: EdgeInsets = EdgeInsets(), keepOut: [CGRect] = [],
                     detail: DuelDetail = DuelDetail(tier: .standard), drop: Double? = nil,
                     shotVelocity: [Int: Vec2] = [:]) {
        let screen = Vec2(size)
        let scale = camera.scale
        var world = ctx
        world.translateBy(x: size.width / 2, y: size.height / 2)
        world.scaleBy(x: scale, y: scale)
        world.translateBy(x: -camera.center.x, y: -camera.center.y)
        let visible = camera.visibleRect(screen: screen, pad: 8)
        // Seat -> palette index and colour, worked out once a frame.
        var paletteOf: [Int: Int] = [:]
        var colors: [Int: Color] = [:]
        for (f, seat) in zip(view.fighters, view.seatList) {
            if let p = players.first(where: { $0.id == f.id }) {
                paletteOf[seat] = p.colorIndex
                colors[seat] = DuelLook.bright[PlayerTint.wrappedIndex(p.colorIndex)]
            }
        }
        let scene = DuelScene(view: view, me: me, mySeat: view.seat(of: me), players: players, seatColors: colors,
                              time: time)
        func layer(_ l: DuelLayer) { for p in layers { p.draw(l, &world, scene) } }
        let theme = PerkDuel.Arena.theme(layout: view.layout)

        drawWoodSurface(&world, visible: visible, detail: detail)
        drawEdgeProps(&world, arena: view.arena, theme: theme, visible: visible, detail: detail)
        drawCloth(&world, arena: view.arena, theme: theme, visible: visible, detail: detail)
        drawSplats(&world, stains, paletteOf: paletteOf, time: stainTime, visible: visible, detail: detail)
        drawZone(&world, view: view)
        layer(.cloth)
        for slick in view.slicks {
            let r = PerkDuel.Tuning.slickRadius
            let rect = CGRect(x: slick.x - r, y: slick.y - r * 0.8, width: r * 2, height: r * 1.6)
            world.fill(Path(ellipseIn: rect), with: .color(DuelColors.butter.opacity(0.6)))
            world.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.5, dy: r * 0.45).offsetBy(dx: -r * 0.2, dy: -r * 0.2)),
                       with: .color(.white.opacity(0.35)))
        }
        layer(.ground)
        for obstacle in view.obstacles where obstacle.center.x > visible.min.x - 80 && obstacle.center.x < visible.max.x + 80
            && obstacle.center.y > visible.min.y - 80 && obstacle.center.y < visible.max.y + 80 {
            drawObstacle(&world, obstacle, detail: detail)
        }
        layer(.clutter)

        func playerOf(_ f: PerkDuel.FighterView) -> PlayerInfo? { players.first(where: { $0.id == f.id }) }
        func colorOf(_ f: PerkDuel.FighterView) -> Color {
            playerOf(f).map { DuelLook.bright[PlayerTint.wrappedIndex($0.colorIndex)] } ?? DuelColors.pea
        }
        func deepOf(_ f: PerkDuel.FighterView) -> Color {
            playerOf(f).map { DuelLook.deep[PlayerTint.wrappedIndex($0.colorIndex)] } ?? DuelColors.ink
        }
        // Splats under the living, me on top.
        for (f, seat) in scene.seated where !f.alive {
            drawFighter(&world, f, color: colorOf(f), deep: deepOf(f), avatar: nil, isMe: f.id == me, time: time,
                        motion: FigureMotion(seat: seat))
        }
        layer(.splats)
        layer(.summons)
        if aimGuide, let mine = view.fighter(me), mine.alive, view.phase == .combat {
            drawAimGuide(&world, mine, color: colorOf(mine), arena: view.arena, blockers: view.blockers)
        }
        // Each living figure's toy motion (hop, lean, the round's drop), kept for its label too.
        var lifts: [Int: Double] = [:]
        var mineLast: (PerkDuel.FighterView, Int)?
        func drawLiving(_ f: PerkDuel.FighterView, _ seat: Int) {
            let isMe = f.id == me
            let motion = FigureMotion(f, seat: seat, time: stainTime, drop: drop)
            lifts[seat] = motion.lift
            // Hidden fighters are a faint shimmer on rivals' phones (and half-faded on mine).
            let opacity = f.isHidden ? (isMe ? 0.5 : 0.15) : 1
            var ground = world
            ground.opacity = opacity
            drawGround(&ground, f, color: colorOf(f), isMe: isMe, lift: motion.lift, detail: detail)
            var c = world
            c.opacity = opacity
            if motion.lift > 0.01 { c.translateBy(x: 0, y: -motion.lift) }
            drawFighter(&c, f, color: colorOf(f), deep: deepOf(f), avatar: world.resolveSymbol(id: f.id), isMe: isMe,
                        time: time, flash: flash(seat), motion: motion)
            drawStatuses(&c, f, time: time)
            for p in layers { p.drawOnFighter(&c, f, seat: seat, scene) }
        }
        for (f, seat) in scene.seated where f.alive {
            if f.id == me { mineLast = (f, seat) } else { drawLiving(f, seat) }
        }
        if let mine = mineLast { drawLiving(mine.0, mine.1) }
        layer(.aboveFighters)
        for shot in view.shots {
            guard shot.x > visible.min.x - 20, shot.x < visible.max.x + 20,
                  shot.y > visible.min.y - 20, shot.y < visible.max.y + 20 else { continue }
            let color = colors[shot.owner] ?? DuelColors.pea
            if shot.kind != 0, layers.contains(where: { $0.drawShot(&world, shot, color: color, scene) }) { continue }
            drawPea(&world, shot, color: color, palette: paletteOf[shot.owner],
                    velocity: shotVelocity[DuelClient.shotKey(shot)], detail: detail)
        }
        layer(.afterShots)
        // Pops (hits and perk moments) are mostly chalk and white: a thin warm-ink halo keeps them readable on the
        // light cloth. They are few and brief, so the filter is cheap enough on every tier.
        var pops = world
        if !view.pops.isEmpty {
            pops.addFilter(.shadow(color: KitchenPalette.contact.color.opacity(0.5), radius: 1.2, x: 0, y: 0.6))
        }
        for pop in view.pops {
            if pop.kind <= PerkDuel.PopKind.knockout.rawValue {
                drawPop(&pops, pop)
            } else if !layers.contains(where: { $0.drawPop(&pops, pop, scene) }) {
                drawPop(&pops, PerkDuel.Mark(x: pop.x, y: pop.y, kind: PerkDuel.PopKind.hit.rawValue))
            }
        }

        // Names and health bars stay crisp in screen space (none for hidden rivals).
        for (f, seat) in scene.seated where f.alive && !(f.isHidden && f.id != me) {
            let centre = camera.toScreen(f.position - Vec2(0, lifts[seat] ?? 0), screen: screen)
            guard centre.x > -60, centre.y > -60, centre.x < screen.x + 60, centre.y < screen.y + 60 else { continue }
            drawLabel(&ctx, f, at: centre.cgPoint, scale: scale,
                      name: f.id == me ? nil : ctx.resolveSymbol(id: DuelSymbol.name(f.id)))
        }
        // Rivals off the screen: a small marker on the edge pointing their way, placed inside the safe area so
        // the Dynamic Island and the corners never hide it.
        let safeOrigin = Vec2(Double(safeInsets.leading), Double(safeInsets.top))
        let safeSize = Vec2(max(screen.x - Double(safeInsets.leading + safeInsets.trailing), 1),
                            max(screen.y - Double(safeInsets.top + safeInsets.bottom), 1))
        let bounds = AABB(min: safeOrigin + Vec2(22, 22), max: safeOrigin + safeSize - Vec2(22, 22))
        // HUD boxes, plus each marker already placed, so two rivals' markers never land on the same spot.
        var boxes = keepOut.map { AABB(min: Vec2(Double($0.minX), Double($0.minY)),
                                       max: Vec2(Double($0.maxX), Double($0.maxY))) }
        for f in view.fighters where f.alive && f.id != me && !f.isHidden {
            let at = camera.toScreen(f.position, screen: screen)
            guard DuelCamera.edgeMarker(screenPoint: at, screen: screen, inset: 26,
                                        slack: f.radius * scale * 0.5) != nil,
                  let placed = DuelCamera.edgeMarker(screenPoint: at - safeOrigin, screen: safeSize, inset: 22)
            else { continue }
            let spot = DuelCamera.avoiding(placed.position + safeOrigin, radius: edgeMarkerRadius, keepOut: boxes,
                                           bounds: bounds)
            let half = Vec2(placedMarkerHalf, placedMarkerHalf)
            boxes.append(AABB(min: spot - half, max: spot + half))
            let marker = (position: spot, angle: (at - spot).angle)
            drawEdgeMarker(&ctx, marker, color: colorOf(f), deep: deepOf(f), avatar: ctx.resolveSymbol(id: f.id))
        }
    }

    /// A pea: a lacquered toy bead in the shooter's colour (cream highlight to deep edge), flying a little above
    /// the cloth so its shadow falls further off, with a short streak behind it on the richer tiers.
    static func drawPea(_ ctx: inout GraphicsContext, _ shot: PerkDuel.ShotView, color: Color, palette: Int? = nil,
                        velocity: Vec2? = nil, detail: DuelDetail = DuelDetail(tier: .standard)) {
        let r = shot.radius
        let rect = CGRect(x: shot.x - r, y: shot.y - r, width: r * 2, height: r * 2)
        let soggy = shot.shotKind == .soggy
        // The shadow on the cloth, down and to the right of a pea in flight.
        ctx.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.12, dy: r * 0.2).offsetBy(dx: 2, dy: 4.5)),
                 with: .color(KitchenPalette.contact.color.opacity(soggy ? 0.1 : 0.2)))
        if detail.peaStreaks, !soggy, let v = velocity {
            let speed = v.length
            let length = min(speed * 0.04, r * 4.5)
            if length > r * 0.8 {
                let dir = v / speed
                let side = Vec2(-dir.y, dir.x) * (r * 0.78)
                let p = shot.position
                var streak = Path()
                streak.move(to: (p + side).cgPoint)
                streak.addLine(to: (p - dir * (r + length)).cgPoint)
                streak.addLine(to: (p - side).cgPoint)
                streak.closeSubpath()
                ctx.fill(streak, with: .color(color.opacity(0.32)))
            }
        }
        if soggy {
            ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.45)))
        } else {
            ctx.fill(Path(ellipseIn: rect),
                     with: .radialGradient(DuelLook.bead(palette), center: CGPoint(x: shot.x - r * 0.35, y: shot.y - r * 0.4),
                                           startRadius: 0, endRadius: r * 1.7))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: shot.x - r * 0.5, y: shot.y - r * 0.62, width: r * 0.55, height: r * 0.4)),
                 with: .color(.white.opacity(0.7)))
        ctx.stroke(Path(ellipseIn: rect), with: .color(DuelColors.chalk.opacity(0.9)), lineWidth: 1)
    }

    /// Room an edge marker needs round its centre (disc plus chevron), in points.
    static let edgeMarkerRadius: Double = 22
    /// A placed marker's own keep-out half-size: with `edgeMarkerRadius` it keeps the next marker's centre 30 points
    /// away, so the 26-point discs sit side by side rather than on top of each other.
    static let placedMarkerHalf: Double = 8

    /// An off-screen rival: a cream disc with their avatar and a coloured ring, and a chevron toward them.
    static func drawEdgeMarker(_ ctx: inout GraphicsContext, _ marker: (position: Vec2, angle: Double), color: Color,
                               deep: Color, avatar: GraphicsContext.ResolvedSymbol?) {
        let p = marker.position
        let r = 13.0
        var arrow = Path()
        let tip = p + Vec2(angle: marker.angle, length: r + 9)
        arrow.move(to: tip.cgPoint)
        arrow.addLine(to: (p + Vec2(angle: marker.angle + 0.55, length: r + 1)).cgPoint)
        arrow.addLine(to: (p + Vec2(angle: marker.angle - 0.55, length: r + 1)).cgPoint)
        arrow.closeSubpath()
        ctx.fill(arrow, with: .color(deep))
        let disc = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.fill(Path(ellipseIn: disc.offsetBy(dx: 0, dy: 2)), with: .color(DuelColors.shadow))
        ctx.fill(Path(ellipseIn: disc), with: .color(color))
        if let avatar { ctx.draw(avatar, in: disc.insetBy(dx: 2.5, dy: 2.5)) }
        ctx.stroke(Path(ellipseIn: disc), with: .color(deep), lineWidth: 2)
    }

    /// Foundation statuses on a figure: burn (orange ring and embers), frozen (pale blue rounded square),
    /// marked (a turning dashed white ring).
    static func drawStatuses(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, time: Double) {
        let r = f.radius
        let p = f.position
        let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        if f.has(PerkDuel.FighterFlag.burning) {
            ctx.stroke(Path(ellipseIn: body.insetBy(dx: -2.5, dy: -2.5)), with: .color(DuelColors.burn.opacity(0.9)),
                       lineWidth: 2.5)
            for k in 0..<3 {
                let phase = (time * 1.6 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                let e = p + Vec2(angle: Double(k) * 2.1 + time, length: r * 0.6) + Vec2(0, -r * (0.6 + phase * 0.9))
                let s = 2.2 * (1 - phase)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - s, y: e.y - s, width: s * 2, height: s * 2)),
                         with: .color(DuelColors.burn.opacity(1 - phase)))
            }
        }
        if f.has(PerkDuel.FighterFlag.frozen) {
            let box = body.insetBy(dx: -4, dy: -4)
            ctx.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(DuelColors.frost.opacity(0.45)))
            ctx.stroke(Path(roundedRect: box, cornerRadius: 5), with: .color(.white.opacity(0.9)), lineWidth: 1.5)
        }
        if f.has(PerkDuel.FighterFlag.marked) {
            ctx.stroke(Path(ellipseIn: body.insetBy(dx: -5.5, dy: -5.5)), with: .color(.white.opacity(0.95)),
                       style: StrokeStyle(lineWidth: 1.5, dash: [4, 3], dashPhase: CGFloat(time * 12)))
        }
    }

    /// Outside the safe circle the cloth darkens; a dashed chalk ring marks the edge (tomato once everyone wilts).
    static func drawZone(_ ctx: inout GraphicsContext, view: PerkDuel.PublicView) {
        guard let r = view.zone else { return }
        let c = view.arena.center
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        var outside = Path(CGRect(x: 0, y: 0, width: view.arena.width, height: view.arena.height))
        outside.addEllipse(in: circle)
        let wilting = view.roundTime >= PerkDuel.Tuning.zoneEnd
        ctx.fill(outside, with: .color(DuelColors.ink.opacity(0.3)), style: FillStyle(eoFill: true))
        ctx.stroke(Path(ellipseIn: circle), with: .color(wilting ? KitchenPalette.tomato.color : DuelColors.chalk),
                   style: StrokeStyle(lineWidth: AppTheme.Stroke.chalk + 1, lineCap: .round, dash: [10, 7]))
    }

    /// While my aim thumb is down: a chalk-dashed line from my figure along my aim, out to my peas' range or the
    /// first piece of clutter, so the aim reads on the table rather than under the thumb.
    static func drawAimGuide(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, color: Color,
                             arena: PerkDuel.Arena, blockers: [PerkDuel.Obstacle]) {
        let stats = PerkDuel.Stats(perks: f.build)
        let dir = Vec2(angle: f.aim)
        let start = f.position + dir * (f.radius + 9)
        // The real flick range (no cap), so the guide's end is where a plain pea stops.
        // (the pea leaves from just past the figure's edge, the guide from 9 past it).
        let reach = min(max(stats.reach + stats.shotRadius - 8, 0), arena.width + arena.height)
        var length = 0.0
        while length < reach {
            let next = min(length + 6, reach)
            let probe = start + dir * next
            if !arena.bounds.contains(probe)
                || !PerkDuel.Arena.clearLine(start + dir * length, probe, inflate: 1, obstacles: blockers) { break }
            length = next
        }
        guard length > 4 else { return }
        var line = Path()
        line.move(to: start.cgPoint)
        line.addLine(to: (start + dir * length).cgPoint)
        ctx.stroke(line, with: .color(DuelColors.chalk.opacity(0.9)),
                   style: StrokeStyle(lineWidth: 4.5, lineCap: .round, dash: [6, 7]))
        ctx.stroke(line, with: .color(color.opacity(0.85)),
                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 7]))
        let end = start + dir * length
        ctx.fill(Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(DuelColors.chalk))
        ctx.fill(Path(ellipseIn: CGRect(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5)), with: .color(color))
    }

    /// How a figure moves as a toy this frame: off the cloth (a walking hop, or the drop at the round's start),
    /// stretched along its run, and squashed on landing.
    struct FigureMotion {
        /// Height above the cloth, table units.
        var lift: Double = 0
        /// Length scale along `heading` (1 = round).
        var stretch: Double = 1
        /// Direction of the run, radians.
        var heading: Double = 0
        /// Height scale from a landing (1 = round); the width grows to keep the volume.
        var squash: Double = 1
        /// The seat, for shapes seeded per figure.
        var seat: Int = 0

        init(seat: Int) { self.seat = seat }

        init(_ f: PerkDuel.FighterView, seat: Int, time: Double, drop: Double?) {
            self.seat = seat
            if let drop {
                let d = DuelMotion.dropIn(elapsed: drop)
                lift = d.lift
                squash = d.squash
                return
            }
            guard !f.isDodging else { return }
            let speed = f.velocity.length
            lift = DuelMotion.hop(speed: speed, time: time, phase: Double(seat) * 0.37)
            stretch = DuelMotion.stretch(speed: speed)
            heading = speed > 1 ? f.velocity.angle : 0
        }
    }

    /// What a living figure leaves on the cloth under it: a soft shadow that shrinks and fades as the figure
    /// lifts, and (mine) a chalk ring so I can always find myself.
    static func drawGround(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, color: Color, isMe: Bool,
                           lift: Double, detail: DuelDetail) {
        let p = f.position
        let r = f.radius
        let up = min(max(lift / DuelMotion.dropHeight, 0), 1)
        softShadow(&ctx, centre: p, radius: r * (1.02 - 0.3 * up), drop: 3 + lift * 0.25,
                   strength: (f.isDodging ? 0.55 : 1) * (1 - 0.6 * up), detail: detail)
        if isMe {
            let ring = CGRect(x: p.x - r - 6, y: p.y - r - 6, width: (r + 6) * 2, height: (r + 6) * 2)
            ctx.stroke(Path(ellipseIn: ring), with: .color(DuelColors.chalk.opacity(0.95)), lineWidth: 4)
            ctx.stroke(Path(ellipseIn: ring), with: .color(color.opacity(0.7)), lineWidth: 2)
        }
    }

    /// A figure: a lacquered toy peg in the player's colour (a deep base under a glossy top) with their avatar
    /// upright on it and a wooden spoon pointing along the aim, plus rings for syrup and soap bubbles. It leans
    /// into its run and squashes on landing (`FigureMotion`; the caller lifts the context for the hop). Rolling
    /// fades it; a hit flashes it cream and puffs it up for a moment; a knocked-out figure is a flat splat.
    static func drawFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, color: Color, deep: Color,
                            avatar: GraphicsContext.ResolvedSymbol?, isMe: Bool, time: Double, flash: Double = 0,
                            motion: FigureMotion = FigureMotion(seat: 0)) {
        let p = f.position
        let r = f.radius * (1 + 0.1 * flash)
        let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        guard f.alive else {
            // A flat splat where the figure was knocked over: a soft blob with a deeper rim and pool.
            let splat = DuelLook.blob(center: p, radius: f.radius * 1.25, seed: motion.seat &* 977 &+ 41, lobes: 10)
            ctx.fill(splat, with: .color(color.opacity(0.55)))
            ctx.stroke(splat, with: .color(deep.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            let pool = f.radius * 0.55
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - pool, y: p.y - pool * 0.8, width: pool * 2, height: pool * 1.6)),
                     with: .color(deep.opacity(0.3)))
            return
        }
        var c = ctx
        if f.isDodging { c.opacity *= 0.55 }

        // The flicker: a little wooden spoon pointing along the aim.
        let dir = Vec2(angle: f.aim)
        let tip = p + dir * (r + 7)
        var handle = Path()
        handle.move(to: (p + dir * r * 0.4).cgPoint)
        handle.addLine(to: tip.cgPoint)
        c.stroke(handle, with: .color(TablePaint.woodEdge), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        c.stroke(handle, with: .color(TablePaint.wood), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        let bowl = CGRect(x: tip.x - 4, y: tip.y - 4, width: 8, height: 8)
        c.fill(Path(ellipseIn: bowl), with: .color(TablePaint.wood))
        c.stroke(Path(ellipseIn: bowl), with: .color(TablePaint.woodEdge), lineWidth: 1)

        // The peg's body: an ellipse stretched along the run (or squashed by a landing), round when standing.
        let squashX = 1 + (1 - motion.squash) * 0.6
        let shape: Path
        if motion.stretch != 1 || motion.squash != 1 {
            let along = motion.stretch * squashX, across = motion.squash / motion.stretch
            let local = CGRect(x: -r * along, y: -r * across, width: r * along * 2, height: r * across * 2)
            let turn = motion.squash != 1 ? 0 : motion.heading
            shape = Path(ellipseIn: local).applying(CGAffineTransform(rotationAngle: CGFloat(turn))
                .concatenating(CGAffineTransform(translationX: p.x, y: p.y)))
        } else {
            shape = Path(ellipseIn: body)
        }
        // The base: the peg's side seen from above, a deep rim showing under the top.
        c.fill(shape.offsetBy(dx: 0, dy: 2.4), with: .color(deep))
        c.toyFill(shape, colour: color, deep: deep, lift: 0)
        let face = body.insetBy(dx: ringWidth, dy: ringWidth)
        if let avatar, face.width > 0 { drawUpright(&c, avatar, in: face) }
        c.stroke(shape, with: .color(deep), lineWidth: isMe ? 2.5 : 1.5)
        if flash > 0 {
            c.fill(shape, with: .color(DuelColors.chalk.opacity(0.75 * flash)))
        }
        if f.isSlowed {
            c.stroke(Path(ellipseIn: body.insetBy(dx: -2, dy: -2)), with: .color(DuelColors.syrup.opacity(0.8)),
                     style: StrokeStyle(lineWidth: 2.5, dash: [3, 3]))
        }
        if f.shields > 0 {
            let wobble = 1 + 0.04 * sin(time * 5)
            let rr = (r + 6) * wobble
            let bubble = CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)
            c.fill(Path(ellipseIn: bubble), with: .color(DuelColors.bubble.opacity(0.18)))
            c.stroke(Path(ellipseIn: bubble), with: .color(DuelColors.bubble.opacity(0.9)), lineWidth: 1.5)
        }
    }

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark) {
        let p = pop.position
        func ring(_ r: Double, _ color: Color, _ width: Double) {
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                       with: .color(color), lineWidth: width)
        }
        func burst(_ inner: Double, _ outer: Double, _ points: Int, _ color: Color) {
            var star = Path()
            for k in 0..<(points * 2) {
                let len = k.isMultiple(of: 2) ? outer : inner
                let q = p + Vec2(angle: Double(k) * .pi / Double(points) + 0.2, length: len)
                if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
            }
            star.closeSubpath()
            ctx.fill(star, with: .color(color))
        }
        switch PerkDuel.PopKind(rawValue: pop.kind) ?? .hit {
        case .hit:
            // A clear hit: a chalk burst with an ink edge, readable on any cloth or figure.
            burst(5, 12, 6, DuelColors.chalk.opacity(0.95))
            ring(12, DuelColors.ink.opacity(0.35), 1.5)
        case .splash:
            ring(30, DuelColors.butter.opacity(0.9), 3)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)),
                     with: .color(DuelColors.chalk.opacity(0.7)))
        case .shield:
            ring(14, DuelColors.bubble, 3)
        case .wall:
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)),
                     with: .color(DuelColors.chalk.opacity(0.8)))
        case .knockout:
            burst(9, 24, 6, DuelColors.chalk.opacity(0.9))
            ring(26, DuelColors.ink.opacity(0.3), 2)
        default:
            ring(7, DuelColors.chalk, 2.5)   // perk pops are drawn by their package
        }
    }

    /// Draws an avatar upright in `rect` (world units) even when the table is drawn turned: the context's own
    /// rotation is undone about the rect's centre.
    static func drawUpright(_ ctx: inout GraphicsContext, _ symbol: GraphicsContext.ResolvedSymbol, in rect: CGRect) {
        let t = ctx.transform
        let angle = atan2(Double(t.b), Double(t.a))
        guard abs(angle) > 1e-3 else {
            ctx.draw(symbol, in: rect)
            return
        }
        var c = ctx
        c.translateBy(x: rect.midX, y: rect.midY)
        c.rotate(by: .radians(-angle))
        c.draw(symbol, in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
    }

    /// Health bar (and name for rivals) above a fighter drawn at `centre` (screen points), so it stays crisp and
    /// upright: a cream pill with a hairline, the bar in leaf, butter or tomato as health drops.
    static func drawLabel(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, at centre: CGPoint, scale: Double,
                          name: GraphicsContext.ResolvedSymbol?) {
        let top = CGPoint(x: centre.x, y: centre.y - CGFloat((f.radius + 9) * scale))
        let width: CGFloat = 36, height: CGFloat = 6
        let frac = f.maxHP > 0 ? min(max(Double(f.hp) / Double(f.maxHP), 0), 1) : 0
        let back = CGRect(x: top.x - width / 2, y: top.y - height, width: width, height: height)
        ctx.fill(Path(roundedRect: back.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 4.5), with: .color(DuelColors.chalk))
        ctx.fill(Path(roundedRect: back, cornerRadius: 3), with: .color(KitchenPalette.contact.color.opacity(0.18)))
        let barColor = frac > 0.5 ? KitchenPalette.leaf.color : (frac > 0.25 ? KitchenPalette.butter.color : KitchenPalette.tomato.color)
        ctx.fill(Path(roundedRect: CGRect(x: back.minX, y: back.minY, width: width * CGFloat(frac), height: height), cornerRadius: 3),
                 with: .color(barColor))
        // The name pill is a canvas symbol (laid out once), so a frame only stamps it.
        guard let name else { return }
        ctx.draw(name, at: CGPoint(x: top.x, y: back.minY - 4), anchor: .bottom)
    }
}
#endif
