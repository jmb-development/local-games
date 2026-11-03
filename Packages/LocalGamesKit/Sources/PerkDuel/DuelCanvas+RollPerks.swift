#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

// MARK: - Package C: rolls: drawing
//
// Owned by its package. Implement `DuelCanvasLayer` hooks (DuelCanvas.swift) inside `RollCanvas`; it is already
// registered in `DuelRenderer.layers`. No emojis.
//
// Tablecloth yank (sliding stripes), Kitchen Timer bubble, Cookie Cutter decoys, the Plate Swap telegraph, the
// Close Shave spoon glow, and pops 6 yank, 20 blink, 21 shave, 29 swap.

enum RollCanvas: DuelCanvasLayer {
    static let cream = Color(red: 1.0, green: 0.96, blue: 0.82)

    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene) {
        switch layer {
        case .cloth: drawYank(&ctx, scene)
        case .ground: drawBubbles(&ctx, scene)
        case .summons: drawDecoys(&ctx, scene)
        case .afterShots: drawSwaps(&ctx, scene)
        default: break
        }
    }

    // MARK: Tablecloth Trick

    /// While a yank pop is up, the gingham slides along the yank direction.
    static func drawYank(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        guard let pop = scene.view.pops.last(where: { $0.kind == PerkDuel.PopKind.yank.rawValue }) else { return }
        let w = scene.view.arena.width, h = scene.view.arena.height
        let dir = Vec2(angle: Double(pop.data ?? 0) * .pi / 180)
        let band = 20.0, period = band * 2
        let slide = (scene.time * 220).truncatingRemainder(dividingBy: period)
        var c = ctx
        c.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: h)))
        c.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(DuelColors.cloth))
        let dx = (dir.x * slide).truncatingRemainder(dividingBy: period)
        let dy = (dir.y * slide).truncatingRemainder(dividingBy: period)
        var stripes = Path()
        var x = -period + dx
        while x < w + period {
            stripes.addRect(CGRect(x: x, y: 0, width: band, height: h))
            x += period
        }
        var y = -period + dy
        while y < h + period {
            stripes.addRect(CGRect(x: 0, y: y, width: w, height: band))
            y += period
        }
        c.fill(stripes, with: .color(DuelColors.check))
        // Skid streaks along the pull.
        let side = dir.perpendicular
        for k in 0..<5 {
            let base = Vec2(w / 2, h / 2) + side * (Double(k - 2) * 60) - dir * 90
            var streak = Path()
            streak.move(to: base.cgPoint)
            streak.addLine(to: (base + dir * 180).cgPoint)
            c.stroke(streak, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [14, 10],
                                                                                     dashPhase: CGFloat(-slide)))
        }
        DuelRenderer.drawZone(&c, view: scene.view)
    }

    // MARK: Kitchen Timer

    static func drawBubbles(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for (f, seat) in scene.seated where f.alive && f.has(PerkDuel.FighterFlag.timeBubble) {
            let r = PerkDuel.RollPerks.bubbleRadius
            let p = f.position
            let disc = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: disc), with: .color(cream.opacity(0.35)))
            ctx.stroke(Path(ellipseIn: disc), with: .color(scene.color(seat: seat).opacity(0.7)), lineWidth: 2)
            // Clock ticks round the rim and a sweeping hand.
            var ticks = Path()
            for k in 0..<12 {
                let a = Double(k) * .pi / 6
                ticks.move(to: (p + Vec2(angle: a, length: r - (k % 3 == 0 ? 10 : 6))).cgPoint)
                ticks.addLine(to: (p + Vec2(angle: a, length: r - 1)).cgPoint)
            }
            ctx.stroke(ticks, with: .color(Color(white: 0.35).opacity(0.6)), lineWidth: 1.5)
            var hand = Path()
            hand.move(to: p.cgPoint)
            hand.addLine(to: (p + Vec2(angle: scene.time * 3 - .pi / 2, length: r - 14)).cgPoint)
            ctx.stroke(hand, with: .color(Color(white: 0.3).opacity(0.5)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    // MARK: Cookie Cutter

    /// Decoys: the owner's avatar and ring at 65% opacity, no name or health bar.
    static func drawDecoys(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for o in scene.view.objects where o.objectKind == .decoy {
            let owner = scene.seated.first { $0.seat == o.seat }?.fighter
            let r = owner?.radius ?? PerkDuel.Tuning.fighterRadius
            let p = o.position
            let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            var c = ctx
            c.opacity = 0.65
            let color = scene.color(seat: o.seat)
            c.fill(Path(ellipseIn: body.offsetBy(dx: 2, dy: 3)), with: .color(DuelColors.shadow))
            let dir = Vec2(angle: owner?.aim ?? 0)
            let tip = p + dir * (r + 7)
            var spoon = Path()
            spoon.move(to: (p + dir * r * 0.4).cgPoint)
            spoon.addLine(to: tip.cgPoint)
            c.stroke(spoon, with: .color(Color(white: 0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            c.fill(Path(ellipseIn: CGRect(x: tip.x - 3.5, y: tip.y - 3.5, width: 7, height: 7)), with: .color(Color(white: 0.7)))
            c.fill(Path(ellipseIn: body), with: .color(color))
            let face = body.insetBy(dx: DuelRenderer.ringWidth, dy: DuelRenderer.ringWidth)
            if let id = owner?.id, face.width > 0, let avatar = ctx.resolveSymbol(id: id) { DuelRenderer.drawUpright(&c, avatar, in: face) }
            c.stroke(Path(ellipseIn: body), with: .color(.white), lineWidth: 1.5)
            c.stroke(Path(ellipseIn: body.insetBy(dx: -3, dy: -3)), with: .color(color.opacity(0.8)), lineWidth: 1.5)
        }
    }

    // MARK: Plate Swap

    /// The telegraph: a dashed line in the swapper's colour to the target with a plate sliding along it, and a
    /// spinning ring on the swapper.
    static func drawSwaps(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for (f, seat) in scene.seated where f.alive {
            guard let t = f.swapTarget, let target = scene.seated.first(where: { $0.seat == t })?.fighter else { continue }
            let color = scene.color(seat: seat)
            let a = f.position, b = target.position
            var line = Path()
            line.move(to: a.cgPoint)
            line.addLine(to: b.cgPoint)
            ctx.stroke(line, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [7, 5],
                                                                     dashPhase: CGFloat(-scene.time * 30)))
            let k = (scene.time * 2).truncatingRemainder(dividingBy: 1)
            let plate = a + (b - a) * k
            let rect = CGRect(x: plate.x - 6, y: plate.y - 4.5, width: 12, height: 9)
            ctx.fill(Path(ellipseIn: rect), with: .color(.white))
            ctx.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 1.5)
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 3, dy: 2.2)), with: .color(Color(white: 0.75)), lineWidth: 1)
            // Spin marks round the swapper.
            let r = f.radius + 5
            for n in 0..<3 {
                var arc = Path()
                let start = scene.time * 12 + Double(n) * 2 * .pi / 3
                arc.addArc(center: a.cgPoint, radius: r, startAngle: .radians(start), endAngle: .radians(start + 1.1),
                           clockwise: false)
                ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            // A ring on the target so they see it coming.
            let tr = target.radius + 6
            ctx.stroke(Path(ellipseIn: CGRect(x: b.x - tr, y: b.y - tr, width: tr * 2, height: tr * 2)),
                       with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        }
    }

    // MARK: On the figure

    /// Close Shave primed: the spoon tip glows white (one spoon indicator at most).
    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene) {
        guard PerkDuel.spoonIndicator(f.flags ?? 0) == PerkDuel.FighterFlag.shavePrimed else { return }
        let tip = f.position + Vec2(angle: f.aim) * (f.radius + 7)
        let pulse = 1 + 0.15 * sin(scene.time * 8)
        let g = 7 * pulse
        ctx.fill(Path(ellipseIn: CGRect(x: tip.x - g, y: tip.y - g, width: g * 2, height: g * 2)), with: .color(.white.opacity(0.45)))
        ctx.fill(Path(ellipseIn: CGRect(x: tip.x - 3.5, y: tip.y - 3.5, width: 7, height: 7)), with: .color(.white))
    }

    // MARK: Pops

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool {
        let p = pop.position
        func ring(_ r: Double, _ color: Color, _ width: Double) {
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                       with: .color(color), lineWidth: width)
        }
        switch PerkDuel.PopKind(rawValue: pop.kind) ?? .hit {
        case .yank:
            let dir = Vec2(angle: Double(pop.data ?? 0) * .pi / 180)
            var arrow = Path()
            let tip = p + dir * 26
            arrow.move(to: (p - dir * 6).cgPoint)
            arrow.addLine(to: tip.cgPoint)
            arrow.move(to: (tip + dir.rotated(by: 2.5) * 9).cgPoint)
            arrow.addLine(to: tip.cgPoint)
            arrow.addLine(to: (tip + dir.rotated(by: -2.5) * 9).cgPoint)
            ctx.stroke(arrow, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            return true
        case .blink:
            // A crumb puff.
            for k in 0..<6 {
                let q = p + Vec2(angle: Double(k) * .pi / 3 + 0.3, length: 9)
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 2.2, y: q.y - 2.2, width: 4.4, height: 4.4)),
                         with: .color(Color(red: 0.85, green: 0.65, blue: 0.35).opacity(0.85)))
            }
            ring(6, .white.opacity(0.7), 1.5)
            return true
        case .shave:
            ring(18, .white, 3)
            ring(11, .white.opacity(0.6), 1.5)
            return true
        case .swap:
            if pop.data == 0 {
                ring(10, Color(white: 0.6, opacity: 0.8), 2)   // fizzled
            } else {
                ring(16, .white, 3)
                let rect = CGRect(x: p.x - 7, y: p.y - 5, width: 14, height: 10)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.9)))
            }
            return true
        default:
            return false
        }
    }
}
#endif
