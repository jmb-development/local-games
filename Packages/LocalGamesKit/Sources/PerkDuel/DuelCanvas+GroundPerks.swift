#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

// MARK: - Package C: auras and ground objects: drawing
//
// Owned by its package. Implement `DuelCanvasLayer` hooks (DuelCanvas.swift) inside `GroundCanvas`; it is already
// registered in `DuelRenderer.layers`. No emojis.
//
// Garlic discs (inside any time bubble, which RollCanvas draws first), Cherry Bomb mines, coasters, Lazy Susan
// orbiters, and pops 23 slam, 25 boom, 26 coaster crack.

enum GroundCanvas: DuelCanvasLayer {
    static let garlic = Color(red: 0.93, green: 0.9, blue: 0.62)
    static let tomato = Color(red: 0.86, green: 0.16, blue: 0.13)
    static let cork = Color(red: 0.7, green: 0.5, blue: 0.3)

    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene) {
        switch layer {
        case .ground:
            drawGarlic(&ctx, scene)
            drawObjects(&ctx, scene)
        case .aboveFighters:
            drawOrbiters(&ctx, scene)
        default:
            break
        }
    }

    /// Hidden rivals' auras and orbiters fade with them.
    static func opacity(_ f: PerkDuel.FighterView, _ scene: DuelScene) -> Double {
        f.isHidden ? (f.id == scene.me ? 0.5 : 0.15) : 1
    }

    // MARK: Garlic Breath

    static func drawGarlic(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for (f, seat) in scene.seated where f.alive {
            let n = f.build.filter { $0 == .garlicBreath }.count
            guard n > 0 else { continue }
            let r = f.radius + PerkDuel.GroundPerks.level(n, PerkDuel.GroundPerks.garlicReach)
            let p = f.position
            let disc = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            var c = ctx
            c.opacity = opacity(f, scene) * (f.isDodging ? 0.4 : 1)
            let color = scene.color(seat: seat)
            c.fill(Path(ellipseIn: disc), with: .color(garlic.opacity(0.28)))
            c.fill(Path(ellipseIn: disc.insetBy(dx: r * 0.35, dy: r * 0.35)), with: .color(garlic.opacity(0.18)))
            c.stroke(Path(ellipseIn: disc), with: .color(color.opacity(0.45)),
                     style: StrokeStyle(lineWidth: 1.5, dash: [3, 4], dashPhase: CGFloat(scene.time * 6)))
        }
    }

    // MARK: Mines and coasters

    static func drawObjects(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for o in scene.view.objects {
            let p = o.position
            let color = scene.color(seat: o.seat)
            switch o.objectKind {
            case .mineArming, .mineArmed:
                let r = PerkDuel.GroundPerks.mineRadius
                let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: body.offsetBy(dx: 1, dy: 1.5)), with: .color(DuelColors.shadow))
                ctx.fill(Path(ellipseIn: body), with: .color(tomato.opacity(o.objectKind == .mineArmed ? 1 : 0.6)))
                ctx.stroke(Path(ellipseIn: body.insetBy(dx: -1.5, dy: -1.5)), with: .color(color), lineWidth: 2)
                // A little green stalk.
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - r - 1, width: 3, height: 3.5)),
                         with: .color(Color(red: 0.25, green: 0.6, blue: 0.2)))
                if o.objectKind == .mineArmed {
                    // Armed: a blinking white dot and a faint trigger ring.
                    if (scene.view.tick / 6) % 2 == 0 {
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(.white))
                    }
                    let t = PerkDuel.GroundPerks.mineTrigger
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - t, y: p.y - t, width: t * 2, height: t * 2)),
                               with: .color(tomato.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
            case .coaster:
                let r = PerkDuel.GroundPerks.coasterRadius
                let body = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: body.offsetBy(dx: 1.5, dy: 2)), with: .color(DuelColors.shadow))
                ctx.fill(Path(ellipseIn: body), with: .color(cork))
                ctx.stroke(Path(ellipseIn: body.insetBy(dx: 3, dy: 3)), with: .color(Color(red: 0.55, green: 0.37, blue: 0.2)),
                           lineWidth: 1)
                ctx.stroke(Path(ellipseIn: body), with: .color(color), lineWidth: 2.5)
            default:
                break
            }
        }
    }

    // MARK: Lazy Susan

    /// Orbiters at the host's angle (from the snapshot tick and `lz`): small peas in the owner's colour.
    static func drawOrbiters(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for (f, seat) in scene.seated where f.alive {
            let n = f.orbiters ?? 0
            let distance = f.radius + PerkDuel.GroundPerks.orbitGap
            var c = ctx
            c.opacity = opacity(f, scene) * (f.isDodging ? 0.4 : 1)
            if f.id == scene.me && f.build.contains(.lazySusan) {
                let ring = CGRect(x: f.x - distance, y: f.y - distance, width: distance * 2, height: distance * 2)
                c.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            }
            guard n > 0 else { continue }
            let color = scene.color(seat: seat)
            let r = PerkDuel.GroundPerks.orbiterRadius
            for q in PerkDuel.orbiterPositions(center: f.position, distance: distance, tick: scene.view.tick, n: n, seat: seat) {
                let rect = CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)
                c.fill(Path(ellipseIn: rect.offsetBy(dx: 1, dy: 1.5)), with: .color(DuelColors.shadow))
                c.fill(Path(ellipseIn: rect), with: .color(color))
                c.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1.2)
            }
        }
    }

    // MARK: Pops

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool {
        let p = pop.position
        switch PerkDuel.PopKind(rawValue: pop.kind) ?? .hit {
        case .slam:
            var star = Path()
            for k in 0..<10 {
                let q = p + Vec2(angle: Double(k) * .pi / 5, length: k.isMultiple(of: 2) ? 14 : 6)
                if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
            }
            star.closeSubpath()
            ctx.fill(star, with: .color(.white.opacity(0.95)))
            ctx.stroke(star, with: .color(Color(white: 0.4)), lineWidth: 1)
            return true
        case .boom:
            let r = PerkDuel.GroundPerks.mineSplash
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(DuelColors.burn.opacity(0.3)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(DuelColors.burn), lineWidth: 3)
            ctx.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.6, dy: r * 0.6)), with: .color(tomato.opacity(0.8)))
            return true
        case .crack:
            let r = PerkDuel.GroundPerks.coasterRadius
            for k in 0..<4 {
                let a = Double(k) * .pi / 2 + 0.4
                let q = p + Vec2(angle: a, length: r * 0.9)
                let s = CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)
                ctx.fill(Path(roundedRect: s, cornerRadius: 1.5), with: .color(cork))
            }
            var crack = Path()
            crack.move(to: (p + Vec2(-r, -2)).cgPoint)
            crack.addLine(to: (p + Vec2(-2, 2)).cgPoint)
            crack.addLine(to: (p + Vec2(3, -3)).cgPoint)
            crack.addLine(to: (p + Vec2(r, 1)).cgPoint)
            ctx.stroke(crack, with: .color(Color(red: 0.4, green: 0.25, blue: 0.12)), lineWidth: 2)
            return true
        default:
            return false
        }
    }
}
#endif
