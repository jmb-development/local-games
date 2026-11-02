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
}

/// The tabletop, redrawn every display frame from the client's interpolated (and, for me, predicted) scene.
/// Every figure wears its player's avatar: the avatars are `Canvas` symbols (laid out once, tagged by player id),
/// so a frame only stamps them.
struct DuelArenaView: View {
    let client: DuelClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                guard let frame = client.frame(at: clock.now()) else {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(DuelColors.cloth))
                    return
                }
                DuelRenderer.draw(&ctx, size: size, view: frame, me: me, players: players, time: time)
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

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, view: PerkDuel.PublicView, me: PlayerID,
                     players: [PlayerInfo], time: Double) {
        let scale = Double(size.width) / PerkDuel.Arena.width
        var world = ctx
        world.scaleBy(x: scale, y: scale)
        drawCloth(&world)
        drawZone(&world, view: view)
        for slick in view.slicks {
            let r = PerkDuel.Tuning.slickRadius
            world.fill(Path(ellipseIn: CGRect(x: slick.x - r, y: slick.y - r * 0.8, width: r * 2, height: r * 1.6)),
                       with: .color(DuelColors.butter.opacity(0.55)))
        }
        for obstacle in view.obstacles { drawObstacle(&world, obstacle) }

        let colors = seatColors(view: view, players: players)
        // Splats under the living, me on top.
        let order = view.fighters.sorted { a, b in
            if a.alive != b.alive { return !a.alive }
            return a.id != me && b.id == me
        }
        for f in order {
            let player = players.first(where: { $0.id == f.id })
            drawFighter(&world, f, color: player.map { Color(player: $0) } ?? .gray,
                        avatar: world.resolveSymbol(id: f.id), isMe: f.id == me, time: time)
        }
        for shot in view.shots {
            let color = colors[shot.owner] ?? DuelColors.pea
            let r = shot.radius
            let rect = CGRect(x: shot.x - r, y: shot.y - r, width: r * 2, height: r * 2)
            world.fill(Path(ellipseIn: rect.offsetBy(dx: 1, dy: 1.5)), with: .color(DuelColors.shadow))
            world.fill(Path(ellipseIn: rect), with: .color(color))
            world.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
        for pop in view.pops { drawPop(&world, pop) }

        // Names and health bars stay upright in screen space.
        for f in view.fighters where f.alive {
            let player = players.first(where: { $0.id == f.id })
            drawLabel(&ctx, f, scale: scale, name: f.id == me ? nil : player?.name)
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
    static func drawCloth(_ ctx: inout GraphicsContext) {
        let w = PerkDuel.Arena.width, h = PerkDuel.Arena.height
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
        let c = PerkDuel.Arena.center
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        var outside = Path(CGRect(x: 0, y: 0, width: PerkDuel.Arena.width, height: PerkDuel.Arena.height))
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
        if let avatar, face.width > 0 { c.draw(avatar, in: face) }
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
        }
    }

    /// Health bar (and name for rivals) above a fighter, drawn in screen points so it stays crisp.
    static func drawLabel(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, scale: Double, name: String?) {
        let top = CGPoint(x: f.x * scale, y: (f.y - f.radius - 8) * scale)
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
