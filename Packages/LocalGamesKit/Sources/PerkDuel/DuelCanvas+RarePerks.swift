#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

// MARK: - Package D: rare and legendary specials: drawing
//
// Whirlpools and pepper clouds on the ground, cutting boards with the clutter, the salt mill and the sous chef with
// the summons, the toaster / potato / melon ring on figures, special peas and the rewind, chain and boom pops.
// Every object carries an owner-colour ring. No emojis.

enum RareCanvas: DuelCanvasLayer {
    static let navy = Color(red: 0.12, green: 0.18, blue: 0.38)
    static let wood = Color(red: 0.80, green: 0.62, blue: 0.40)
    static let woodGrain = Color(red: 0.62, green: 0.44, blue: 0.26)
    static let melonGreen = Color(red: 0.22, green: 0.58, blue: 0.24)
    static let melonDark = Color(red: 0.10, green: 0.36, blue: 0.14)
    static let chrome = Color(white: 0.82)
    static let potato = Color(red: 0.72, green: 0.52, blue: 0.30)

    static func circle(_ c: Vec2, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    // MARK: Layers

    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene) {
        switch layer {
        case .ground:
            for o in scene.view.objects {
                switch o.objectKind {
                case .whirlpool: drawWhirlpool(&ctx, o, scene)
                case .pepperCloud: drawCloud(&ctx, o, scene)
                default: break
                }
            }
        case .clutter:
            for o in scene.view.objects where o.objectKind?.isBoard == true { drawBoard(&ctx, o, scene) }
        case .summons:
            for o in scene.view.objects {
                switch o.objectKind {
                case .saltMill: drawMill(&ctx, o, scene)
                case .sousChef: drawChef(&ctx, o, scene)
                default: break
                }
            }
        default:
            break
        }
    }

    /// A navy spiral with three turning arms and a rim in the owner's colour.
    static func drawWhirlpool(_ ctx: inout GraphicsContext, _ o: PerkDuel.Mark, _ scene: DuelScene) {
        let c = o.position
        let r = PerkDuel.RarePerks.whirlpoolRadius
        ctx.fill(circle(c, r), with: .color(navy.opacity(0.16)))
        ctx.fill(circle(c, PerkDuel.RarePerks.whirlpoolCore), with: .color(navy.opacity(0.45)))
        let spin = scene.time * 3
        for arm in 0..<3 {
            var p = Path()
            for k in 0...24 {
                let t = Double(k) / 24
                let q = c + Vec2(angle: spin + Double(arm) * 2 * .pi / 3 + t * 3.4, length: r * (1 - t) * 0.95)
                if k == 0 { p.move(to: q.cgPoint) } else { p.addLine(to: q.cgPoint) }
            }
            ctx.stroke(p, with: .color(navy.opacity(0.55)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        ctx.stroke(circle(c, r), with: .color(scene.color(seat: o.seat).opacity(0.7)), lineWidth: 2)
    }

    /// A grey speckled cloud with drifting pepper dots and a dashed owner ring.
    static func drawCloud(_ ctx: inout GraphicsContext, _ o: PerkDuel.Mark, _ scene: DuelScene) {
        let c = o.position
        let r = PerkDuel.RarePerks.cloudRadius
        ctx.fill(circle(c, r), with: .color(Color(white: 0.45).opacity(0.22)))
        for k in 0..<12 {
            let a = Double(k) * 2.4 + scene.time * (k.isMultiple(of: 2) ? 0.5 : -0.4)
            let d = r * (0.25 + 0.65 * Double((k * 7) % 10) / 10)
            ctx.fill(circle(c + Vec2(angle: a, length: d), 1.6), with: .color(Color(white: 0.2).opacity(0.7)))
        }
        ctx.stroke(circle(c, r), with: .color(scene.color(seat: o.seat).opacity(0.6)),
                   style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
    }

    /// A wooden board (44 x 8) with grain lines and an owner-colour edge.
    static func drawBoard(_ ctx: inout GraphicsContext, _ o: PerkDuel.Mark, _ scene: DuelScene) {
        guard let kind = o.objectKind else { return }
        let angle = Double(kind.rawValue - 4) * .pi / 4
        let t = CGAffineTransform(translationX: o.x, y: o.y).rotated(by: angle)
        let shape = Path(roundedRect: CGRect(x: -22, y: -4, width: 44, height: 8), cornerRadius: 4)
        ctx.fill(shape.applying(t.translatedBy(x: 2, y: 3)), with: .color(DuelColors.shadow))
        ctx.fill(shape.applying(t), with: .color(wood))
        var grain = Path()
        for y in [-1.5, 1.5] {
            grain.move(to: CGPoint(x: -16, y: y))
            grain.addLine(to: CGPoint(x: 16, y: y))
        }
        ctx.stroke(grain.applying(t), with: .color(woodGrain.opacity(0.7)), lineWidth: 0.8)
        ctx.stroke(shape.applying(t), with: .color(scene.color(seat: o.seat)), lineWidth: 1.5)
    }

    /// A grey mill with a cap in the owner's colour.
    static func drawMill(_ ctx: inout GraphicsContext, _ o: PerkDuel.Mark, _ scene: DuelScene) {
        let c = o.position
        let r = PerkDuel.RarePerks.millRadius
        let color = scene.color(seat: o.seat)
        ctx.fill(circle(c + Vec2(1.5, 2), r), with: .color(DuelColors.shadow))
        ctx.fill(circle(c, r), with: .color(Color(white: 0.6)))
        ctx.fill(circle(c, r * 0.55), with: .color(color))
        ctx.fill(circle(c, 1.5), with: .color(.white))
        ctx.stroke(circle(c, r + 2), with: .color(color.opacity(0.8)), lineWidth: 1.5)
    }

    /// A small figure in the owner's colour with a white chef hat.
    static func drawChef(_ ctx: inout GraphicsContext, _ o: PerkDuel.Mark, _ scene: DuelScene) {
        let c = o.position
        let r = PerkDuel.RarePerks.chefRadius
        let color = scene.color(seat: o.seat)
        ctx.fill(circle(c + Vec2(1.5, 2), r), with: .color(DuelColors.shadow))
        ctx.fill(circle(c, r), with: .color(color))
        ctx.stroke(circle(c, r), with: .color(.white), lineWidth: 1.2)
        let band = CGRect(x: c.x - r * 0.6, y: c.y - r - 2, width: r * 1.2, height: 3)
        ctx.fill(Path(band), with: .color(.white))
        for dx in [-0.45, 0.0, 0.45] {
            ctx.fill(circle(Vec2(c.x + dx * r, c.y - r - 3.5), 2.6), with: .color(.white))
        }
        ctx.stroke(circle(c, r + 3), with: .color(color.opacity(0.7)), lineWidth: 1.2)
    }

    // MARK: On figures

    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene) {
        let p = f.position
        let r = f.radius
        let flags = f.flags ?? 0
        if f.has(PerkDuel.FighterFlag.toasting) {
            // A chrome toaster where the figure went down; the lever bobs.
            let box = CGRect(x: p.x - r * 1.25, y: p.y - r * 0.9, width: r * 2.5, height: r * 1.9)
            ctx.fill(Path(roundedRect: box.offsetBy(dx: 2, dy: 3), cornerRadius: 5), with: .color(DuelColors.shadow))
            ctx.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(chrome))
            ctx.stroke(Path(roundedRect: box, cornerRadius: 5), with: .color(scene.color(seat: seat)), lineWidth: 2)
            for dx in [-0.45, 0.45] {
                let slot = CGRect(x: p.x + dx * r - r * 0.3, y: box.minY + 2, width: r * 0.6, height: 2.5)
                ctx.fill(Path(roundedRect: slot, cornerRadius: 1), with: .color(Color(white: 0.3)))
            }
            let lever = (sin(scene.time * 6) + 1) * 0.5 * r * 0.6
            let knob = CGRect(x: box.maxX - 1, y: p.y - r * 0.3 + lever, width: 4, height: 3)
            ctx.fill(Path(knob), with: .color(Color(white: 0.25)))
        }
        if f.has(PerkDuel.FighterFlag.hotPotato) {
            // A potato above the head with a pulsing fuse ring.
            let c = p + Vec2(0, -r - 11)
            let pulse = 0.5 + 0.5 * sin(scene.time * 10)
            ctx.stroke(circle(c, 7 + pulse * 2.5), with: .color(DuelColors.burn.opacity(0.5 + 0.5 * pulse)), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 4.5, width: 12, height: 9)), with: .color(potato))
            for d in [Vec2(-2.5, -1), Vec2(2, 1.5), Vec2(1, -2)] {
                ctx.fill(circle(c + d, 0.8), with: .color(Color(red: 0.45, green: 0.3, blue: 0.15)))
            }
        }
        if PerkDuel.spoonIndicator(flags) == PerkDuel.FighterFlag.melonReady {
            // A green striped ring on the spoon tip: the melon is loaded.
            let tip = p + Vec2(angle: f.aim, length: r + 7)
            ctx.stroke(circle(tip, 6), with: .color(melonGreen), lineWidth: 2.5)
            ctx.stroke(circle(tip, 6), with: .color(melonDark),
                       style: StrokeStyle(lineWidth: 2.5, dash: [2, 3], dashPhase: CGFloat(scene.time * 6)))
        }
    }

    // MARK: Peas

    static func drawShot(_ ctx: inout GraphicsContext, _ shot: PerkDuel.ShotView, color: Color, _ scene: DuelScene) -> Bool {
        let c = shot.position
        let r = shot.radius
        switch shot.shotKind {
        case .plughole:
            ctx.fill(circle(c + Vec2(1, 1.5), r), with: .color(DuelColors.shadow))
            ctx.fill(circle(c, r), with: .color(navy))
            var swirl = Path()
            for k in 0...10 {
                let t = Double(k) / 10
                let q = c + Vec2(angle: scene.time * 8 + t * 4, length: r * 0.8 * t)
                if k == 0 { swirl.move(to: q.cgPoint) } else { swirl.addLine(to: q.cgPoint) }
            }
            ctx.stroke(swirl, with: .color(.white), lineWidth: 1.2)
            ctx.stroke(circle(c, r), with: .color(color), lineWidth: 1.5)
            return true
        case .watermelon:
            ctx.fill(circle(c + Vec2(2, 3), r), with: .color(DuelColors.shadow))
            ctx.fill(circle(c, r), with: .color(melonGreen))
            var stripes = Path()
            for k in -2...2 {
                let x = c.x + Double(k) * r * 0.38
                let h = (r * r - pow(Double(k) * r * 0.38, 2)).squareRoot()
                stripes.move(to: CGPoint(x: x, y: c.y - h))
                stripes.addQuadCurve(to: CGPoint(x: x, y: c.y + h), control: CGPoint(x: x + r * 0.25, y: c.y))
            }
            ctx.stroke(stripes, with: .color(melonDark), lineWidth: 2)
            ctx.stroke(circle(c, r), with: .color(color), lineWidth: 2)
            return true
        case .seed:
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.7, width: r * 2, height: r * 1.4)),
                     with: .color(Color(white: 0.08)))
            return true
        case .salt:
            let s = max(r, 2.5)
            let sq = CGRect(x: c.x - s, y: c.y - s, width: s * 2, height: s * 2)
            ctx.fill(Path(sq), with: .color(.white))
            ctx.stroke(Path(sq), with: .color(color), lineWidth: 1)
            return true
        default:
            return false
        }
    }

    // MARK: Pops

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool {
        let p = pop.position
        guard let kind = PerkDuel.PopKind(rawValue: pop.kind) else { return false }
        switch kind {
        case .rewind:
            // A dotted line to the other spot, and a circular arrow.
            if let data = pop.data {
                var line = Path()
                line.move(to: p.cgPoint)
                line.addLine(to: PerkDuel.RarePerks.unpacked(data).cgPoint)
                ctx.stroke(line, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
            }
            var arc = Path()
            arc.addArc(center: p.cgPoint, radius: 14, startAngle: .degrees(-60), endAngle: .degrees(240), clockwise: false)
            ctx.stroke(arc, with: .color(Color(red: 1, green: 0.85, blue: 0.4)), lineWidth: 3)
            let head = p + Vec2(angle: -60 * .pi / 180, length: 14)
            ctx.fill(circle(head, 3), with: .color(Color(red: 1, green: 0.85, blue: 0.4)))
            return true
        case .chain0, .chain1, .chain2, .chain3:
            // A crinkly cling-film line to the rival the hit jumped to.
            let seat = kind.rawValue - PerkDuel.PopKind.chain0.rawValue
            guard let to = scene.seated.first(where: { $0.seat == seat })?.fighter.position else { return true }
            let d = to - p
            let n = max(4, Int(d.length / 10))
            var line = Path()
            line.move(to: p.cgPoint)
            for k in 1...n {
                let t = Double(k) / Double(n)
                let wiggle = k == n ? 0 : (k.isMultiple(of: 2) ? 3.0 : -3.0)
                line.addLine(to: (p + d * t + d.normalized.perpendicular * wiggle).cgPoint)
            }
            ctx.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 2)
            ctx.stroke(line, with: .color(DuelColors.bubble.opacity(0.6)), lineWidth: 0.8)
            return true
        case .boom:
            let r = PerkDuel.RarePerks.potatoRadius
            ctx.fill(circle(p, r), with: .color(DuelColors.burn.opacity(0.3)))
            ctx.stroke(circle(p, r), with: .color(DuelColors.burn), lineWidth: 3)
            return true
        default:
            return false
        }
    }
}
#endif
