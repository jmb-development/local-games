#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Fixed colours of the tabletop (a table looks the same day or night; the HUD uses glass on top).
enum DuelColors {
    static let cloth = Color(red: 0.98, green: 0.95, blue: 0.88)
    static let check = Color(red: 0.89, green: 0.33, blue: 0.30).opacity(0.16)
    static let pea = Color(red: 0.42, green: 0.75, blue: 0.27)
    static let butter = Color(red: 1.0, green: 0.86, blue: 0.35)
    static let shadow = Color.black.opacity(0.18)
    static let bubble = Color(red: 0.55, green: 0.85, blue: 1.0)
    static let syrup = Color(red: 0.65, green: 0.38, blue: 0.12)
    static let burn = Color(red: 1.0, green: 0.48, blue: 0.1)
    static let frost = Color(red: 0.75, green: 0.9, blue: 1.0)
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

/// The tabletop, redrawn every display frame from the client's interpolated (and, for me, predicted) scene.
/// Every figure wears its player's avatar: the avatars are `Canvas` symbols (laid out once, tagged by player id),
/// so a frame only stamps them.
struct DuelArenaView: View {
    let client: DuelClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    /// Drawn a quarter turn clockwise (landscape; see `DuelTableLayout`).
    var quarterTurn = false

    var body: some View {
        let quarterTurn = self.quarterTurn
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                guard let frame = client.frame(at: clock.now()) else {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(DuelColors.cloth))
                    return
                }
                DuelRenderer.draw(&ctx, size: size, view: frame, me: me, players: players, time: time,
                                  aimGuide: client.showsAimGuide, quarterTurn: quarterTurn)
            } symbols: {
                ForEach(players) { player in
                    PlayerAvatarView(player: player, size: DuelRenderer.avatarSymbolSize)
                        .tag(player.id)
                }
            }
        }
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
                     players: [PlayerInfo], time: Double, aimGuide: Bool = false, quarterTurn: Bool = false) {
        let layout = DuelTableLayout(arena: Vec2(view.arena.width, view.arena.height), quarterTurn: quarterTurn)
        let scale = layout.scale(drawnWidth: Double(size.width))
        var world = ctx
        if quarterTurn {
            // World (x, y) lands at ((H - y) * scale, x * scale): the table turned a quarter clockwise.
            world.translateBy(x: size.width, y: 0)
            world.rotate(by: .radians(layout.rotation))
        }
        world.scaleBy(x: scale, y: scale)
        let colors = seatColors(view: view, players: players)
        let scene = DuelScene(view: view, me: me, mySeat: view.seat(of: me), players: players, seatColors: colors,
                              time: time)
        func layer(_ l: DuelLayer) { for p in layers { p.draw(l, &world, scene) } }

        drawCloth(&world, arena: view.arena)
        drawZone(&world, view: view)
        layer(.cloth)
        for slick in view.slicks {
            let r = PerkDuel.Tuning.slickRadius
            world.fill(Path(ellipseIn: CGRect(x: slick.x - r, y: slick.y - r * 0.8, width: r * 2, height: r * 1.6)),
                       with: .color(DuelColors.butter.opacity(0.55)))
        }
        layer(.ground)
        for obstacle in view.obstacles { drawObstacle(&world, obstacle) }
        layer(.clutter)

        func colorOf(_ f: PerkDuel.FighterView) -> Color {
            players.first(where: { $0.id == f.id }).map { Color(player: $0) } ?? .gray
        }
        // Splats under the living, me on top.
        for f in view.fighters where !f.alive {
            drawFighter(&world, f, color: colorOf(f), avatar: nil, isMe: f.id == me, time: time)
        }
        layer(.splats)
        layer(.summons)
        if aimGuide, let mine = view.fighter(me), mine.alive, view.phase == .combat {
            drawAimGuide(&world, mine, color: colorOf(mine), arena: view.arena, blockers: view.blockers)
        }
        let living = scene.seated.filter { $0.fighter.alive }.sorted { a, b in a.fighter.id != me && b.fighter.id == me }
        for (f, seat) in living {
            let isMe = f.id == me
            // Hidden fighters are a faint shimmer on rivals' phones (and half-faded on mine).
            let opacity = f.isHidden ? (isMe ? 0.5 : 0.15) : 1
            var c = world
            c.opacity = opacity
            drawFighter(&c, f, color: colorOf(f), avatar: world.resolveSymbol(id: f.id), isMe: isMe, time: time)
            drawStatuses(&c, f, time: time)
            for p in layers { p.drawOnFighter(&c, f, seat: seat, scene) }
        }
        layer(.aboveFighters)
        for shot in view.shots {
            let color = colors[shot.owner] ?? DuelColors.pea
            if shot.kind != 0, layers.contains(where: { $0.drawShot(&world, shot, color: color, scene) }) { continue }
            let r = shot.radius
            let rect = CGRect(x: shot.x - r, y: shot.y - r, width: r * 2, height: r * 2)
            world.fill(Path(ellipseIn: rect.offsetBy(dx: 1, dy: 1.5)), with: .color(DuelColors.shadow))
            world.fill(Path(ellipseIn: rect), with: .color(shot.shotKind == .soggy ? color.opacity(0.45) : color))
            world.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
        layer(.afterShots)
        for pop in view.pops {
            if pop.kind <= PerkDuel.PopKind.knockout.rawValue {
                drawPop(&world, pop)
            } else if !layers.contains(where: { $0.drawPop(&world, pop, scene) }) {
                drawPop(&world, PerkDuel.Mark(x: pop.x, y: pop.y, kind: PerkDuel.PopKind.hit.rawValue))
            }
        }

        // Names and health bars stay upright in screen space (none for hidden rivals).
        for f in view.fighters where f.alive && !(f.isHidden && f.id != me) {
            let player = players.first(where: { $0.id == f.id })
            let centre = layout.toScreen(f.position, scale: scale)
            drawLabel(&ctx, f, at: centre.cgPoint, scale: scale, name: f.id == me ? nil : player?.name)
        }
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

    /// Seat number → player colour, for peas.
    static func seatColors(view: PerkDuel.PublicView, players: [PlayerInfo]) -> [Int: Color] {
        var out: [Int: Color] = [:]
        for (f, seat) in zip(view.fighters, view.seatList) {
            if let p = players.first(where: { $0.id == f.id }) { out[seat] = Color(player: p) }
        }
        return out
    }

    /// A gingham tablecloth.
    static func drawCloth(_ ctx: inout GraphicsContext, arena: PerkDuel.Arena) {
        let w = arena.width, h = arena.height
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(DuelColors.cloth))
        var stripes = Path()
        let band = 20.0
        var x = 0.0
        while x < w {
            stripes.addRect(CGRect(x: x, y: 0, width: band, height: h))
            x += band * 2
        }
        var y = 0.0
        while y < h {
            stripes.addRect(CGRect(x: 0, y: y, width: w, height: band))
            y += band * 2
        }
        ctx.fill(stripes, with: .color(DuelColors.check))
    }

    /// Outside the safe circle the cloth darkens; a dashed ring marks the edge.
    static func drawZone(_ ctx: inout GraphicsContext, view: PerkDuel.PublicView) {
        guard let r = view.zone else { return }
        let c = view.arena.center
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        var outside = Path(CGRect(x: 0, y: 0, width: view.arena.width, height: view.arena.height))
        outside.addEllipse(in: circle)
        let wilting = view.roundTime >= PerkDuel.Tuning.zoneEnd
        ctx.fill(outside, with: .color(Color(red: 0.25, green: 0.15, blue: 0.3).opacity(0.35)), style: FillStyle(eoFill: true))
        ctx.stroke(Path(ellipseIn: circle), with: .color(wilting ? .red.opacity(0.8) : .white.opacity(0.9)),
                   style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
    }

    static func drawObstacle(_ ctx: inout GraphicsContext, _ o: PerkDuel.Obstacle) {
        let c = o.center
        if o.isCircle {
            let r = o.radius
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect.offsetBy(dx: 3, dy: 4)), with: .color(DuelColors.shadow))
            switch o.kind {
            case .saltShaker:
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.97)))
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color(white: 0.7)), lineWidth: 1.5)
                for k in 0..<5 {
                    let p = c + Vec2(angle: Double(k) * 2 * .pi / 5, length: r * 0.45)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4)),
                             with: .color(Color(white: 0.45)))
                }
            case .pepperMill:
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.36, green: 0.22, blue: 0.13)))
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.45, dy: r * 0.45)),
                         with: .color(Color(red: 0.75, green: 0.6, blue: 0.4)))
            case .mug:
                let handle = CGRect(x: c.x + r * 0.7, y: c.y - r * 0.35, width: r * 0.7, height: r * 0.7)
                ctx.stroke(Path(ellipseIn: handle), with: .color(Color(red: 0.25, green: 0.55, blue: 0.85)), lineWidth: 4)
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.25, green: 0.55, blue: 0.85)))
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: 3.5, dy: 3.5)), with: .color(Color(red: 0.45, green: 0.28, blue: 0.16)))
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.55, dy: r * 0.55).offsetBy(dx: -r * 0.2, dy: -r * 0.2)),
                         with: .color(.white.opacity(0.35)))
            case .sugarBowl:
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.8, green: 0.9, blue: 0.98)))
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: 3, dy: 3)), with: .color(.white))
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color(red: 0.45, green: 0.6, blue: 0.85)), lineWidth: 2)
            default:
                ctx.fill(Path(ellipseIn: rect), with: .color(.gray))
            }
        } else {
            let rect = CGRect(x: c.x - o.half.x, y: c.y - o.half.y, width: o.half.x * 2, height: o.half.y * 2)
            let shape = Path(roundedRect: rect, cornerRadius: 3)
            ctx.fill(Path(roundedRect: rect.offsetBy(dx: 3, dy: 4), cornerRadius: 3), with: .color(DuelColors.shadow))
            switch o.kind {
            case .cerealBox:
                ctx.fill(shape, with: .color(Color(red: 0.98, green: 0.62, blue: 0.15)))
                let band = rect.insetBy(dx: rect.width * 0.18, dy: rect.height * 0.3)
                ctx.fill(Path(roundedRect: band, cornerRadius: 3), with: .color(Color(red: 0.9, green: 0.2, blue: 0.25)))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.yellow))
            case .butterDish:
                ctx.fill(Path(roundedRect: rect.insetBy(dx: -4, dy: -4), cornerRadius: 8), with: .color(.white))
                ctx.fill(shape, with: .color(DuelColors.butter))
            case .juiceCarton:
                ctx.fill(shape, with: .color(.white))
                ctx.fill(Path(rect.insetBy(dx: 0, dy: rect.height * 0.3)), with: .color(Color(red: 0.3, green: 0.75, blue: 0.3)))
                ctx.stroke(shape, with: .color(Color(white: 0.75)), lineWidth: 1)
            case .napkinHolder:
                ctx.fill(shape, with: .color(Color(red: 0.62, green: 0.42, blue: 0.24)))
                ctx.fill(Path(rect.insetBy(dx: rect.width * 0.3, dy: 3)), with: .color(.white))
            default:
                ctx.fill(shape, with: .color(.gray))
            }
        }
    }

    /// While my aim thumb is down: a dashed line from my figure along my aim, out to my peas' range or the first
    /// piece of clutter, so the aim reads on the table rather than under the thumb.
    static func drawAimGuide(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, color: Color,
                             arena: PerkDuel.Arena, blockers: [PerkDuel.Obstacle]) {
        let stats = PerkDuel.Stats(perks: f.build)
        let dir = Vec2(angle: f.aim)
        let start = f.position + dir * (f.radius + 9)
        let reach = min(stats.shotSpeed * stats.shotLife, 170)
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
        ctx.stroke(line, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 5]))
        let end = start + dir * length
        ctx.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(color.opacity(0.75)))
    }

    /// A figure: the player's avatar (upright) in a ring of their colour, a spoon pointing along the aim, and
    /// rings for syrup, soap bubbles and (mine) a ground ring. Rolling fades it; a knocked-out figure is a splat.
    static func drawFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, color: Color,
                            avatar: GraphicsContext.ResolvedSymbol?, isMe: Bool, time: Double) {
        let r = f.radius
        let p = f.position
        let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        guard f.alive else {
            // A flat splat where the figure was knocked over.
            var splat = Path()
            for k in 0..<8 {
                let a = Double(k) * .pi / 4
                let len = r * (k.isMultiple(of: 2) ? 1.3 : 0.8)
                let q = p + Vec2(angle: a, length: len)
                if k == 0 { splat.move(to: q.cgPoint) } else { splat.addLine(to: q.cgPoint) }
            }
            splat.closeSubpath()
            ctx.fill(splat, with: .color(color.opacity(0.35)))
            return
        }
        var c = ctx
        if f.isDodging { c.opacity = 0.55 }
        c.fill(Path(ellipseIn: body.offsetBy(dx: 2, dy: 3)), with: .color(DuelColors.shadow))

        // The flicker: a little spoon pointing along the aim.
        let dir = Vec2(angle: f.aim)
        let tip = p + dir * (r + 7)
        var spoon = Path()
        spoon.move(to: (p + dir * r * 0.4).cgPoint)
        spoon.addLine(to: tip.cgPoint)
        c.stroke(spoon, with: .color(Color(white: 0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        c.fill(Path(ellipseIn: CGRect(x: tip.x - 3.5, y: tip.y - 3.5, width: 7, height: 7)), with: .color(Color(white: 0.7)))

        c.fill(Path(ellipseIn: body), with: .color(color))
        let face = body.insetBy(dx: ringWidth, dy: ringWidth)
        if let avatar, face.width > 0 { drawUpright(&c, avatar, in: face) }
        c.stroke(Path(ellipseIn: body), with: .color(.white), lineWidth: isMe ? 3 : 1.5)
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
        if isMe {
            // A soft ground ring so I can always find myself.
            c.stroke(Path(ellipseIn: body.insetBy(dx: -5, dy: -5)), with: .color(color.opacity(0.45)), lineWidth: 2)
        }
    }

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark) {
        let p = pop.position
        func ring(_ r: Double, _ color: Color, _ width: Double) {
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                       with: .color(color), lineWidth: width)
        }
        switch PerkDuel.PopKind(rawValue: pop.kind) ?? .hit {
        case .hit:
            ring(7, .white, 2.5)
        case .splash:
            ring(30, Color.yellow.opacity(0.8), 3)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(.white.opacity(0.7)))
        case .shield:
            ring(14, DuelColors.bubble, 3)
        case .wall:
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Color(white: 0.6, opacity: 0.6)))
        case .knockout:
            var star = Path()
            for k in 0..<12 {
                let len = k.isMultiple(of: 2) ? 22.0 : 9.0
                let q = p + Vec2(angle: Double(k) * .pi / 6, length: len)
                if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
            }
            star.closeSubpath()
            ctx.fill(star, with: .color(.white.opacity(0.85)))
        default:
            ring(7, .white, 2.5)   // perk pops are drawn by their package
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
    /// upright whichever way the table is drawn.
    static func drawLabel(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, at centre: CGPoint, scale: Double,
                          name: String?) {
        let top = CGPoint(x: centre.x, y: centre.y - CGFloat((f.radius + 8) * scale))
        let width: CGFloat = 34, height: CGFloat = 5
        let frac = f.maxHP > 0 ? min(max(Double(f.hp) / Double(f.maxHP), 0), 1) : 0
        let back = CGRect(x: top.x - width / 2, y: top.y - height, width: width, height: height)
        ctx.fill(Path(roundedRect: back, cornerRadius: 2.5), with: .color(.black.opacity(0.35)))
        let barColor: Color = frac > 0.5 ? .green : (frac > 0.25 ? .yellow : .red)
        ctx.fill(Path(roundedRect: CGRect(x: back.minX, y: back.minY, width: width * CGFloat(frac), height: height), cornerRadius: 2.5),
                 with: .color(barColor))
        guard let name, !name.isEmpty else { return }
        let text = ctx.resolve(Text(name).font(.caption2.weight(.bold)).foregroundStyle(Color.black.opacity(0.75)))
        ctx.draw(text, at: CGPoint(x: top.x, y: back.minY - 8), anchor: .center)
    }
}
#endif
