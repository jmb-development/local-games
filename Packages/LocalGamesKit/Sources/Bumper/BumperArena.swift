#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Fixed colours of the kitchen: a gingham tablecloth, a cast-iron pan whose outer ring glows hot as the safe
/// middle shrinks, a pat of butter. Fixed (not adaptive): the pan looks the same day or night; the HUD on top is
/// glass and reads in both colour schemes.
enum BumperColors {
    static let cloth = Color(red: 0.98, green: 0.95, blue: 0.88)
    static let check = Color(red: 0.86, green: 0.32, blue: 0.30).opacity(0.16)
    static let handle = Color(red: 0.16, green: 0.15, blue: 0.16)
    static let handleWood = Color(red: 0.55, green: 0.34, blue: 0.20)
    static let rim = Color(red: 0.20, green: 0.20, blue: 0.23)
    static let hot = Color(red: 0.93, green: 0.38, blue: 0.16)
    static let hotDeep = Color(red: 0.70, green: 0.16, blue: 0.10)
    static let surface = Color(red: 0.47, green: 0.49, blue: 0.53)
    static let surfaceLight = Color(red: 0.60, green: 0.62, blue: 0.66)
    static let butter = Color(red: 1.0, green: 0.88, blue: 0.42)
    static let butterLight = Color(red: 1.0, green: 0.95, blue: 0.70)
    static let iron = Color(red: 0.25, green: 0.26, blue: 0.29)
    static let jelly = Color(red: 0.96, green: 0.42, blue: 0.62)
}

/// The arena for one frame: tablecloth, pan with its hot rim and shrink warning, butter, pickup and the pucks.
/// Each puck carries its player's avatar: the avatars are `Canvas` symbols (laid out once, tagged by player id)
/// so a frame only stamps them, it never rebuilds them.
struct BumperArenaView: View {
    let frame: BumperFrame
    let me: PlayerID
    let players: [PlayerInfo]
    /// Display time (seconds) for little idle animations (the pickup's bob).
    let time: Double

    var body: some View {
        let frame = self.frame, me = self.me, players = self.players, time = self.time
        Canvas { ctx, size in
            BumperRenderer.draw(&ctx, size: size, frame: frame, me: me, players: players, time: time)
        } symbols: {
            ForEach(players) { player in
                PlayerAvatarView(player: player, size: BumperRenderer.avatarSymbolSize)
                    .tag(player.id)
            }
        }
    }
}

/// Stateless drawing routines (no view state, no actor isolation) used by `BumperArenaView`'s `Canvas`.
enum BumperRenderer {
    /// Point size the avatar symbols are laid out at (about what a puck measures on a large phone).
    static let avatarSymbolSize: CGFloat = 48
    /// World-unit width of the player-colour ring round the avatar.
    static let ringWidth: Double = 4.5

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, frame: BumperFrame, me: PlayerID,
                     players: [PlayerInfo], time: Double) {
        let viewSize = Vec2(size)
        let scale = BumperCamera.scale(viewSize: viewSize)
        let center = BumperCamera.center(viewSize: viewSize).cgPoint
        let view = frame.view
        drawCloth(&ctx, size: size)

        var world = ctx
        world.translateBy(x: center.x, y: center.y)
        world.scaleBy(x: scale, y: scale)
        drawPan(&world, view: view)
        drawButter(&world, at: view.butter)
        if let pickup = view.pickup { drawPickup(&world, pickup, time: time) }

        // Falling pucks under the ones still on the pan, mine on top.
        let order = view.pucks.sorted { a, b in
            if a.isActive != b.isActive { return !a.isActive }
            return a.id != me && b.id == me
        }
        for puck in order where puck.status != .out {
            let player = players.first { $0.id == puck.id }
            drawPuck(&world, puck, player: player, avatar: world.resolveSymbol(id: puck.id), isMe: puck.id == me,
                     cooldown: puck.id == me ? frame.cooldown : 0)
        }
        // Names stay upright and screen-sized.
        for puck in view.pucks where puck.isActive && puck.id != me {
            guard let player = players.first(where: { $0.id == puck.id }) else { continue }
            let p = BumperCamera.toScreen(puck.position, viewSize: viewSize)
            drawLabel(&ctx, text: player.name, color: Color(player: player),
                      at: CGPoint(x: p.x, y: p.y - (Bumper.puckRadius * scale) - 12))
        }
        if let mine = view.puck(me), mine.isActive {
            let p = BumperCamera.toScreen(mine.position, viewSize: viewSize)
            let color = players.first { $0.id == me }.map { Color(player: $0) } ?? .gray
            drawLabel(&ctx, text: "You", color: color, at: CGPoint(x: p.x, y: p.y - (Bumper.puckRadius * scale) - 12))
        }
    }

    /// Gingham: two sets of translucent stripes.
    static func drawCloth(_ ctx: inout GraphicsContext, size: CGSize) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BumperColors.cloth))
        let band: CGFloat = 28
        var stripes = Path()
        var x: CGFloat = 0
        while x < size.width {
            stripes.addRect(CGRect(x: x, y: 0, width: band, height: size.height))
            x += band * 2
        }
        var y: CGFloat = 0
        while y < size.height {
            stripes.addRect(CGRect(x: 0, y: y, width: size.width, height: band))
            y += band * 2
        }
        ctx.fill(stripes, with: .color(BumperColors.check))
    }

    static func circle(_ c: Vec2, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// Handle, rim, the hot outer ring beyond the current edge, the safe surface and a dashed warning where the
    /// edge goes next.
    static func drawPan(_ ctx: inout GraphicsContext, view: Bumper.PublicView) {
        let full = Bumper.panRadius
        // Handle toward the lower right, under the pan.
        var handle = ctx
        handle.rotate(by: .radians(0.62))
        let grip = CGRect(x: full + 4, y: -18, width: 190, height: 36)
        handle.fill(Path(roundedRect: CGRect(x: full - 20, y: -14, width: 60, height: 28), cornerRadius: 8),
                    with: .color(BumperColors.handle))
        handle.fill(Path(roundedRect: grip.offsetBy(dx: 40, dy: 0), cornerRadius: 18),
                    with: .color(BumperColors.handleWood))
        // Shadow, rim, hot ring.
        ctx.fill(circle(Vec2(6, 10), full + 18), with: .color(.black.opacity(0.18)))
        ctx.fill(circle(.zero, full + 16), with: .color(BumperColors.rim))
        ctx.fill(circle(.zero, full), with: .radialGradient(
            Gradient(colors: [BumperColors.hot, BumperColors.hotDeep]),
            center: .zero, startRadius: 0, endRadius: full))
        // Safe surface.
        let r = max(view.radius, 1)
        ctx.fill(circle(.zero, r), with: .radialGradient(
            Gradient(colors: [BumperColors.surfaceLight, BumperColors.surface]),
            center: CGPoint(x: -r * 0.3, y: -r * 0.3), startRadius: 0, endRadius: r * 1.3))
        ctx.stroke(circle(.zero, r), with: .color(.white.opacity(0.55)), lineWidth: 3)
        // Where the edge will be in about a second and a half.
        if view.phase == .fight, let left = view.timeLeft {
            let fightSteps = Bumper.roundTimeLimitSteps - Int((left / Bumper.dt).rounded())
            let soon = BumperPhysics.radius(atFightStep: fightSteps + 45)
            if soon < r - 0.5 {
                ctx.stroke(circle(.zero, soon), with: .color(.white.opacity(0.7)),
                           style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
            }
        }
    }

    /// A pat of butter in a glossy melted puddle (the slippery area).
    static func drawButter(_ ctx: inout GraphicsContext, at c: Vec2) {
        let r = Bumper.butterRadius
        ctx.fill(circle(c, r), with: .color(BumperColors.butter.opacity(0.35)))
        ctx.fill(circle(c + Vec2(6, -4), r * 0.7), with: .color(BumperColors.butterLight.opacity(0.35)))
        var pat = ctx
        pat.translateBy(x: c.x, y: c.y)
        pat.rotate(by: .radians(0.35))
        let rect = CGRect(x: -r * 0.42, y: -r * 0.3, width: r * 0.84, height: r * 0.6)
        pat.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(BumperColors.butter))
        pat.fill(Path(roundedRect: rect.insetBy(dx: 5, dy: 5).offsetBy(dx: -2, dy: -2), cornerRadius: 4),
                 with: .color(BumperColors.butterLight))
    }

    static func drawPickup(_ ctx: inout GraphicsContext, _ pickup: Bumper.PickupView, time: Double) {
        let bob = 1 + 0.08 * sin(time * 5)
        let r = Bumper.pickupRadius * 1.3 * bob
        let c = pickup.position
        let fill = pickup.kind == .iron ? BumperColors.iron : BumperColors.jelly
        ctx.fill(circle(c + Vec2(2, 3), r), with: .color(.black.opacity(0.25)))
        ctx.fill(circle(c, r), with: .color(fill))
        ctx.stroke(circle(c, r), with: .color(.white), lineWidth: 2.5)
        var symbol = ctx.resolve(Image(systemName: pickup.kind == .iron ? "scalemass.fill" : "drop.fill"))
        symbol.shading = .color(.white)
        let s = r * 1.1
        ctx.draw(symbol, in: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s))
    }

    /// A round wind-up toy seen from above: the player's avatar in a ring of their colour, a winding key on its
    /// back and a little nose pointing where it is heading. Dashing leaves a streak, a hard hit flashes the face
    /// and a ring, falling shrinks, spins and fades.
    static func drawPuck(_ ctx: inout GraphicsContext, _ puck: Bumper.PuckView, player: PlayerInfo?,
                         avatar: GraphicsContext.ResolvedSymbol?, isMe: Bool, cooldown: Double) {
        let color = player.map { Color(player: $0) } ?? .gray
        let r = Bumper.puckRadius
        var p = ctx
        p.translateBy(x: puck.x, y: puck.y)
        if let f = puck.fall {
            let shrink = 1 - 0.75 * min(max(f, 0), 1)
            p.opacity = max(0, 1 - f)
            p.scaleBy(x: shrink, y: shrink)
            p.rotate(by: .radians(f * 4))
        }
        let speed = puck.velocity.length
        if puck.isDashing && speed > 1 {
            let back = puck.velocity / speed
            for k in 1...3 {
                let offset = back * (-Double(k) * r * 0.55)
                p.fill(circle(offset, r * (1 - 0.15 * Double(k))), with: .color(color.opacity(0.28 - 0.07 * Double(k))))
            }
        }
        if puck.isActive { p.fill(circle(Vec2(3, 5), r), with: .color(.black.opacity(0.28))) }
        if puck.effect == .jelly {
            p.fill(circle(.zero, r + 7), with: .color(BumperColors.jelly.opacity(0.35)))
        }
        // The winding key sticks out of the back.
        var key = p
        key.rotate(by: .radians(puck.heading + .pi))
        key.fill(Path(CGRect(x: r - 3, y: -2.5, width: 9, height: 5)), with: .color(BumperColors.rim))
        key.fill(Path(ellipseIn: CGRect(x: r + 4, y: -9, width: 7, height: 8)), with: .color(BumperColors.rim))
        key.fill(Path(ellipseIn: CGRect(x: r + 4, y: 1, width: 7, height: 8)), with: .color(BumperColors.rim))
        // Nose: a small point on the rim showing where it is heading (under the body, so only the tip shows).
        var nose = p
        nose.rotate(by: .radians(puck.heading))
        var tip = Path()
        tip.move(to: CGPoint(x: r + 7, y: 0))
        tip.addLine(to: CGPoint(x: r - 4, y: -7))
        tip.addLine(to: CGPoint(x: r - 4, y: 7))
        tip.closeSubpath()
        nose.fill(tip, with: .color(.white))
        nose.stroke(tip, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        // Body: a ring of the player's colour (cast iron darkens it) round their avatar, which stays upright.
        p.fill(circle(.zero, r), with: .color(puck.effect == .iron ? BumperColors.iron : color))
        let face = r - ringWidth
        if let avatar {
            p.draw(avatar, in: CGRect(x: -face, y: -face, width: face * 2, height: face * 2))
        } else {
            p.fill(circle(.zero, face), with: .color(color.opacity(0.7)))
        }
        if puck.effect == .iron {
            p.stroke(circle(.zero, r - ringWidth / 2), with: .color(color), lineWidth: 1.5)
        }
        if puck.hit == true {
            p.fill(circle(.zero, face), with: .color(.white.opacity(0.45)))   // the face flashes on a hard hit
        }
        p.stroke(circle(.zero, r), with: .color(.white.opacity(0.9)), lineWidth: isMe ? 3.5 : 2)
        if puck.hit == true {
            p.stroke(circle(.zero, r + 9), with: .color(.white.opacity(0.85)),
                     style: StrokeStyle(lineWidth: 3, dash: [5, 6]))
        }
        // My Bonk recharging: an arc filling up round my puck.
        if isMe && puck.isActive && cooldown > 0 {
            var arc = Path()
            arc.addArc(center: .zero, radius: r + 6, startAngle: .degrees(-90),
                       endAngle: .degrees(-90 + 360 * (1 - cooldown)), clockwise: false)
            p.stroke(arc, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    /// A small upright name pill above a puck.
    static func drawLabel(_ ctx: inout GraphicsContext, text: String, color: Color, at point: CGPoint) {
        guard !text.isEmpty else { return }
        let label = ctx.resolve(Text(text).font(.caption2.weight(.bold)).foregroundStyle(.white))
        let size = label.measure(in: CGSize(width: 120, height: 30))
        let pill = CGRect(x: point.x - size.width / 2 - 6, y: point.y - size.height / 2 - 2,
                          width: size.width + 12, height: size.height + 4)
        ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(color.opacity(0.9)))
        ctx.draw(label, at: point, anchor: .center)
    }
}
#endif
