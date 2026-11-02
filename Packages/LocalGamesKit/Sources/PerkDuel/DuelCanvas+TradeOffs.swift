#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

// MARK: - Package A: trade-offs: drawing
//
// Everything here is derived from the cached perk lists and the public view (zero snapshot bytes): the Cast Iron
// rim, the Greased glint, the Double Espresso pulse, the Ghost Pepper puff at the spoon, the Sour Grapes leader
// outline (holder's phone only) and the timing ring for Crock Pot / Appetizer (my figure only). No emojis.

enum TradeOffCanvas: DuelCanvasLayer {
    static let iron = Color(white: 0.2)
    static let pepper = Color(red: 0.86, green: 0.16, blue: 0.12)
    static let warm = Color(red: 1.0, green: 0.55, blue: 0.15)
    static let crown = Color(red: 0.89, green: 0.64, blue: 0.1)

    static func ring(_ p: Vec2, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }

    static func arc(_ p: Vec2, _ r: Double, from a: Double, to b: Double) -> Path {
        var path = Path()
        path.addArc(center: p.cgPoint, radius: CGFloat(r), startAngle: .radians(a), endAngle: .radians(b),
                    clockwise: false)
        return path
    }

    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene) {
        let build = PerkDuel.PerkCounts(f.build)
        let p = f.position
        let r = f.radius
        let t = scene.time

        // Cast Iron Pan: a dark iron rim with a dull highlight.
        if build.has(.castIronPan) {
            ctx.stroke(ring(p, r + 1.5), with: .color(iron.opacity(0.9)), lineWidth: 2.5)
            ctx.stroke(arc(p, r + 1.5, from: -2.6, to: -1.6), with: .color(Color(white: 0.6).opacity(0.7)), lineWidth: 1)
        }
        // Greased Pan: a glint that slides round the figure.
        if build.has(.greasedPan) {
            let a = t * 2.4
            ctx.stroke(arc(p, r - 2.5, from: a, to: a + 0.7), with: .color(.white.opacity(0.85)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        // Double Espresso: a faint red pulse on the body ring.
        if build.has(.doubleEspresso) {
            let pulse = 0.2 + 0.2 * (0.5 + 0.5 * sin(t * 9))
            ctx.stroke(ring(p, r + 0.5), with: .color(pepper.opacity(pulse)), lineWidth: 1.5)
        }
        // Ghost Pepper: a red puff at the spoon while a fresh pea leaves it.
        if build.has(.ghostPepper) {
            let dir = Vec2(angle: f.aim)
            let fresh = scene.view.shots.contains { s in
                s.owner == seat && s.position.distance(to: p) < r + 26 && (s.position - p).normalized.dot(dir) > 0.6
            }
            if fresh {
                let tip = p + dir * (r + 8)
                for k in 0..<3 {
                    let q = tip + Vec2(angle: f.aim + Double(k - 1) * 1.1, length: 2.5)
                    ctx.fill(ring(q, 2.2), with: .color(pepper.opacity(0.55)))
                }
            }
        }

        guard let mySeat = scene.mySeat, let mine = scene.view.fighter(scene.me) else { return }
        // Sour Grapes: a thin outline on the leader I'm after (my phone only).
        if seat != mySeat, PerkDuel.PerkCounts(mine.build).has(.sourGrapes) {
            let top = scene.view.fighters.map(\.wins).max() ?? 0
            if f.wins == top && f.wins > mine.wins {
                ctx.stroke(ring(p, r + 4), with: .color(crown.opacity(0.9)), lineWidth: 1)
            }
        }
        // Crock Pot / Appetizer: a timing ring round my own figure (it warms when the bonus is on).
        if seat == mySeat {
            let rt = scene.view.roundTime
            let rr = r + 9
            if build.has(.crockPot) {
                let window = PerkDuel.TradeOffPerks.crockPotTime
                if rt >= window {
                    ctx.stroke(ring(p, rr), with: .color(warm.opacity(0.75)), lineWidth: 1.5)
                } else {
                    ctx.stroke(ring(p, rr), with: .color(Color(white: 0.5).opacity(0.25)), lineWidth: 1)
                    ctx.stroke(arc(p, rr, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * rt / window),
                               with: .color(Color(white: 0.45).opacity(0.7)), lineWidth: 1.5)
                }
            } else if build.has(.appetizer) {
                let window = PerkDuel.TradeOffPerks.appetizerTime
                if rt < window {
                    ctx.stroke(arc(p, rr, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * (1 - rt / window)),
                               with: .color(warm.opacity(0.8)), lineWidth: 1.5)
                }
            }
        }
    }
}
#endif
