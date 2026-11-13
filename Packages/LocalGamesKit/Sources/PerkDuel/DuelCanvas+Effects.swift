#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// Everything that comes and goes: splats on surfaces (4.4) with a mark per trait, peas and their streaks (7.4),
// pops (12-lobe splat bursts and the rest), the hob rings and steam (6.2), perk objects (boards, vents,
// whirlpools, pepper clouds, tomatoes, rolling pins), the kettle's plume once it boils, and my aim arc (3.2).

extension DuelRenderer {
    // MARK: Splats (layer 5)

    /// Each patch as a soft blob of the owner's colour lying on its surface: lumps on the surface's face and
    /// lobes hanging over its front edge, built once per shape and placed along the surface. A trait mark on top
    /// so colour is not the only cue: sticky drips, hot tongues, a bouncy dome, a butter sheen.
    func drawPatches(_ w: inout GraphicsContext, _ s: DuelScene) {
        let world = s.world
        guard !world.patches.isEmpty else { return }
        let animated = s.detail.animatedTraits && !s.reduceMotion
        for patch in world.patches where patch.life > 0 {
            guard let at = world.point(on: patch.surface, along: patch.x), s.isVisible(at.point, margin: 30) else { continue }
            let key = DuelRenderer.patchKey(patch)
            let born: Double
            if let b = patchBorn[key] {
                born = b
            } else {
                patchBorn[key] = s.now
                born = s.now
            }
            let grow = s.reduceMotion ? 1 : DuelMotion.patchGrow(age: s.now - born)
            let n = at.normal.length > 0 ? at.normal.normalized : Vec2(0, -1)
            let t = Vec2(-n.y, n.x)
            var c = w
            c.concatenate(CGAffineTransform(a: t.x, b: t.y, c: -n.x, d: -n.y, tx: at.point.x, ty: at.point.y))
            let wide = patch.halfWidth / 14 * (patch.stacks >= 2 ? 1.15 : 1)
            c.scaleBy(x: wide * grow, y: grow)
            let palette = palette(patch.owner)
            let shape = patchShape(variant: key, lobes: s.detail.splatLobes, drips: s.detail.splatDrips)
            c.fill(shape, with: .color(DuelInk.bright(palette).opacity(0.85)))
            c.stroke(shape, with: .color(DuelInk.deep(palette).opacity(0.45)), lineWidth: 0.6)
            let traits = patch.traits
            if traits.contains(.sticky) {
                c.fill(dripShape(variant: key), with: .color(DuelInk.deep(palette).opacity(0.75)))
            }
            if traits.contains(.butter) {
                c.fill(Path(roundedRect: CGRect(x: -10, y: -3.4, width: 20, height: 2.2), cornerRadius: 1.1),
                       with: .color(DuelInk.butter.opacity(0.85)))
            } else {
                c.fill(Path(ellipseIn: CGRect(x: -8, y: -3.6, width: 7, height: 1.6)), with: .color(DuelInk.chalk.opacity(0.55)))
            }
            if traits.contains(.bouncy) {
                let dome = Path(ellipseIn: CGRect(x: -9, y: -10, width: 18, height: 10))
                c.fill(dome, with: .color(DuelInk.chalk.opacity(0.28)))
                c.stroke(dome, with: .color(DuelInk.bright(palette).opacity(0.8)), lineWidth: 0.7)
                c.fill(Path(ellipseIn: CGRect(x: -5, y: -8.5, width: 4, height: 2)), with: .color(DuelInk.chalk.opacity(0.85)))
            }
            if traits.contains(.hot) {
                for k in 0..<3 {
                    let x = Double(k - 1) * 7
                    let flicker = animated ? 0.75 + 0.3 * sin(s.now * 15 + Double(k * 3 + key % 5)) : 1
                    var fl = c
                    fl.translateBy(x: x, y: -3)
                    fl.scaleBy(x: 0.65, y: 0.75 * flicker)
                    fl.fill(DuelRenderer.flameShape, with: .linearGradient(DuelInk.flame, startPoint: CGPoint(x: 0, y: -7), endPoint: .zero))
                }
            }
        }
        if patchBorn.count > 40 { prunePatchAges(world.patches) }
    }

    static func patchKey(_ p: Patch) -> Int {
        (p.surface.code &* 4099 &+ Int((p.x * 2).rounded())) &* 17 &+ p.owner
    }

    func prunePatchAges(_ live: [Patch]) {
        var keep: [Int: Double] = [:]
        for p in live {
            let k = DuelRenderer.patchKey(p)
            if let b = patchBorn[k] { keep[k] = b }
        }
        patchBorn = keep
    }

    /// A lumpy splat in surface space: x along the surface (half width 14), y into the surface (negative: on its
    /// face, positive: hanging over its front edge). Eight variants per tier, built once.
    func patchShape(variant: Int, lobes: Int, drips: Bool) -> Path {
        let v = ((variant % 8) + 8) % 8
        let cacheKey = lobes * 100 + v * 2 + (drips ? 1 : 0)
        if let hit = patchShapes[cacheKey] { return hit }
        var pts: [CGPoint] = [CGPoint(x: -14, y: 0.5)]
        let n = max(lobes, 4)
        for k in 1..<n {
            let x = -14 + 28 * Double(k) / Double(n)
            let r = DuelPaint.noise(v * 31 + k, 7)
            pts.append(CGPoint(x: x, y: -2.2 - 2.6 * r))
        }
        pts.append(CGPoint(x: 14, y: 0.5))
        for k in stride(from: n - 1, to: 0, by: -1) {
            let x = -14 + 28 * Double(k) / Double(n)
            let r = DuelPaint.noise(v * 31 + k, 11)
            let long = drips && r > 0.68
            pts.append(CGPoint(x: x, y: long ? 4 + 5 * r : 1.6 + 2.4 * r))
        }
        var path = Path()
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        let m = pts.count
        path.move(to: mid(pts[m - 1], pts[0]))
        for k in 0..<m { path.addQuadCurve(to: mid(pts[k], pts[(k + 1) % m]), control: pts[k]) }
        path.closeSubpath()
        patchShapes[cacheKey] = path
        return path
    }

    /// Sticky drips: a few long tongues hanging off the front edge.
    func dripShape(variant: Int) -> Path {
        let v = ((variant % 8) + 8) % 8
        let cacheKey = -1 - v
        if let hit = patchShapes[cacheKey] { return hit }
        var path = Path()
        for k in 0..<3 {
            let x = -9 + Double(k) * 8 + DuelPaint.noise(v * 5 + k, 19) * 3
            let len = 5 + DuelPaint.noise(v * 5 + k, 23) * 6
            path.addRoundedRect(in: CGRect(x: x - 1.1, y: 0, width: 2.2, height: len), cornerSize: CGSize(width: 1.1, height: 1.1))
            path.addEllipse(in: CGRect(x: x - 1.7, y: len - 2, width: 3.4, height: 3.4))
        }
        patchShapes[cacheKey] = path
        return path
    }

    // MARK: Peas (layer 10)

    func drawPeas(_ w: inout GraphicsContext, _ s: DuelScene, shots: [DrawnShot]) {
        let segments = s.detail.peaStreakSegments
        for shot in shots where s.isVisible(shot.pos, margin: 30) {
            let palette = palette(shot.owner)
            let r = DuelSizes.peaRadius(shot.radius, scale: s.scale)
            var c = w
            if shot.ghost { c.opacity *= 0.85 }
            let speed = shot.vel.length
            switch shot.kind {
            case .watermelon:
                streak(&c, shot, r: r, speed: speed, segments: segments, colour: DuelInk.melon)
                melon(&c, at: shot.pos, r: r, s: s)
            case .pin:
                pinShot(&c, shot, r: r)
            case .seed:
                let a = speed > 1 ? shot.vel.angle : 0
                var sc = c
                sc.translateBy(x: shot.pos.x, y: shot.pos.y)
                sc.rotate(by: .radians(a))
                let seed = Path(ellipseIn: CGRect(x: -r * 1.2, y: -r * 0.7, width: r * 2.4, height: r * 1.4))
                sc.fill(seed, with: .color(DuelInk.seed))
                sc.fill(Path(ellipseIn: CGRect(x: -r * 0.6, y: -r * 0.5, width: r * 0.8, height: r * 0.35)),
                        with: .color(DuelInk.chalk.opacity(0.5)))
            default:
                if !shot.stuck { streak(&c, shot, r: r, speed: speed, segments: segments, colour: DuelInk.bright(palette)) }
                var radius = r
                if shot.kind == .timed && !s.reduceMotion {
                    radius *= 1 + 0.12 * sin(s.now * (shot.stuck ? 22 : 13))
                }
                bead(&c, at: shot.pos, r: radius, palette: palette)
                if shot.kind == .timed {
                    let ring = Path(ellipseIn: CGRect(x: shot.pos.x - radius * 1.7, y: shot.pos.y - radius * 1.7,
                                                      width: radius * 3.4, height: radius * 3.4))
                    c.stroke(ring, with: .color(DuelInk.chalk.opacity(0.9)), style: StrokeStyle(lineWidth: 0.9, dash: [1.6, 1.6]))
                }
                if shot.kind == .parried {
                    let ring = Path(ellipseIn: CGRect(x: shot.pos.x - r * 1.5, y: shot.pos.y - r * 1.5, width: r * 3, height: r * 3))
                    c.stroke(ring, with: .color(DuelInk.chalk), lineWidth: 0.9)
                }
            }
        }
    }

    /// A glossy bead in the shooter's colour with a deep edge and a highlight.
    func bead(_ c: inout GraphicsContext, at p: Vec2, r: Double, palette: Int?) {
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        let circle = Path(ellipseIn: rect)
        if let palette {
            let i = PlayerTint.wrappedIndex(palette)
            c.fill(circle, with: .radialGradient(DuelInk.bead[i], center: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.4),
                                                 startRadius: 0, endRadius: r * 1.45))
        } else {
            c.fill(circle, with: .color(DuelInk.fallback))
        }
        c.stroke(circle, with: .color(DuelInk.deep(palette)), lineWidth: max(0.7, r * 0.18))
        c.fill(Path(ellipseIn: CGRect(x: p.x - r * 0.62, y: p.y - r * 0.66, width: r * 0.62, height: r * 0.42)),
               with: .color(DuelInk.chalk.opacity(0.8)))
    }

    /// A tapering streak of fading copies behind a fast pea.
    func streak(_ c: inout GraphicsContext, _ shot: DrawnShot, r: Double, speed: Double, segments: Int, colour: Color) {
        guard segments > 0, speed > 80 else { return }
        let dir = shot.vel / speed
        let spacing = max(r * 0.95, speed * 0.011)
        for k in 1...segments {
            let q = shot.pos - dir * (spacing * Double(k))
            let rr = r * (1 - 0.24 * Double(k))
            c.fill(Path(ellipseIn: CGRect(x: q.x - rr, y: q.y - rr, width: rr * 2, height: rr * 2)),
                   with: .color(colour.opacity(0.5 - 0.13 * Double(k))))
        }
    }

    /// The watermelon: a striped green ball with a pale rind line, turning as it flies.
    func melon(_ c: inout GraphicsContext, at p: Vec2, r: Double, s: DuelScene) {
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        let ball = Path(ellipseIn: rect)
        c.fill(ball, with: .color(DuelInk.melon))
        var m = c
        m.clip(to: ball)
        m.translateBy(x: p.x, y: p.y)
        m.rotate(by: .radians(s.reduceMotion ? 0.3 : s.now * 3))
        for k in -2...2 {
            var stripe = Path()
            let x = Double(k) * r * 0.42
            stripe.move(to: CGPoint(x: x, y: -r))
            stripe.addQuadCurve(to: CGPoint(x: x, y: r), control: CGPoint(x: x + r * 0.35, y: 0))
            m.stroke(stripe, with: .color(DuelInk.melonStripe), lineWidth: r * 0.16)
        }
        c.stroke(ball, with: .color(DuelInk.melonStripe), lineWidth: max(0.8, r * 0.08))
        c.fill(Path(ellipseIn: CGRect(x: p.x - r * 0.6, y: p.y - r * 0.68, width: r * 0.6, height: r * 0.36)),
               with: .color(DuelInk.chalk.opacity(0.55)))
    }

    /// The rolling pin in flight: a wooden capsule with handles, along its path.
    func pinShot(_ c: inout GraphicsContext, _ shot: DrawnShot, r: Double) {
        var p = c
        p.translateBy(x: shot.pos.x, y: shot.pos.y)
        p.rotate(by: .radians(shot.vel.length > 1 ? shot.vel.angle : 0))
        let body = Path(roundedRect: CGRect(x: -r * 1.6, y: -r, width: r * 3.2, height: r * 2), cornerRadius: r * 0.9)
        let handles = Path(roundedRect: CGRect(x: -r * 2.5, y: -r * 0.35, width: r * 5, height: r * 0.7), cornerRadius: r * 0.35)
        p.fill(handles, with: .color(DuelInk.wood))
        p.stroke(handles, with: .color(DuelInk.woodEdge), lineWidth: 0.7)
        p.fill(body, with: .color(DuelInk.woodPale))
        p.stroke(body, with: .color(DuelInk.woodEdge), lineWidth: 0.9)
        p.fill(Path(roundedRect: CGRect(x: -r * 1.3, y: -r * 0.75, width: r * 2.4, height: r * 0.4), cornerRadius: r * 0.2),
               with: .color(DuelInk.chalk.opacity(0.45)))
    }

    // MARK: Pops (layer 10)

    /// Each pop plays over nine steps from when this phone first saw it.
    func drawPops(_ w: inout GraphicsContext, _ s: DuelScene) {
        popKeysNext.removeAll(keepingCapacity: true)
        popBornNext.removeAll(keepingCapacity: true)
        for pop in s.view.pops {
            let key = DuelRenderer.popKey(pop)
            var born = s.now
            if let k = popKeys.firstIndex(of: key) { born = popBorn[k] }
            popKeysNext.append(key)
            popBornNext.append(born)
            guard let t = DuelMotion.popProgress(age: s.now - born), s.isVisible(pop.position, margin: 60) else { continue }
            drawPop(&w, s, pop, t: t)
        }
        (popKeys, popKeysNext) = (popKeysNext, popKeys)
        (popBorn, popBornNext) = (popBornNext, popBorn)
    }

    func drawPop(_ w: inout GraphicsContext, _ s: DuelScene, _ pop: PerkDuel.PopView, t: Double) {
        let p = pop.position
        let ease = 1 - (1 - t) * (1 - t)
        let fade = 1 - t
        let seatColour = pop.data.flatMap { palette($0) }
        switch pop.kind {
        case .hit:
            splatBurst(&w, s, at: p, size: 10, t: t, colour: DuelInk.bright(seatColour), seed: pop.data ?? 0)
            star(&w, at: p, inner: 3 + 3 * ease, outer: 6 + 8 * ease, points: 6, colour: DuelInk.chalk.opacity(0.95 * fade))
        case .splat:
            splatBurst(&w, s, at: p, size: 7, t: t, colour: DuelInk.bright(seatColour), seed: Int(p.x))
        case .bounce:
            // A pea glancing off something: a small spark, not an outline (a thin ring read as a stray circle).
            star(&w, at: p, inner: 1, outer: 2.5 + 4 * ease, points: 4, colour: DuelInk.chalk.opacity(0.9 * fade))
        case .burst:
            let radius = Double(pop.data ?? 34)
            ring(&w, at: p, r: radius * (0.4 + 0.6 * ease), colour: DuelInk.chalk.opacity(0.9 * fade), width: 3 * fade + 0.6)
            ring(&w, at: p, r: radius * (0.3 + 0.5 * ease), colour: DuelInk.butter.opacity(0.6 * fade), width: 2)
            splatBurst(&w, s, at: p, size: radius * 0.25, t: t, colour: DuelInk.butter, seed: Int(p.y))
        case .shield:
            ring(&w, at: p, r: 16 + 12 * ease, colour: DuelInk.bubble.opacity(fade), width: 2)
            for k in 0..<5 {
                let a = Double(k) * 1.26 + 0.3
                let q = p + Vec2(angle: a, length: 16 + 18 * ease)
                ring(&w, at: q, r: 2.2 * fade + 0.5, colour: DuelInk.bubble.opacity(fade), width: 0.8)
            }
        case .parry:
            star(&w, at: p, inner: 2, outer: 6 + 10 * ease, points: 4, colour: DuelInk.chalk.opacity(fade))
            ring(&w, at: p, r: 8 + 6 * ease, colour: DuelInk.frostEdge.opacity(0.8 * fade), width: 1.2)
        case .knockout:
            splatBurst(&w, s, at: p, size: 16, t: t, colour: DuelInk.bright(seatColour), seed: 7)
            star(&w, at: p, inner: 9 * ease, outer: 12 + 14 * ease, points: 6, colour: DuelInk.chalk.opacity(0.9 * fade))
            ring(&w, at: p, r: 14 + 16 * ease, colour: DuelInk.ink.opacity(0.3 * fade), width: 2)
        case .fall:
            // Where someone left the map (the simulation clamps it to the map's bottom edge, often open air under
            // the counter): a short streak and drops of their colour falling away, no outline in mid-air.
            speedLines(&w, at: p - Vec2(0, 18), dir: Vec2(0, 1), length: 16, count: 3, t: t)
            for k in 0..<3 {
                let q = p + Vec2(Double(k - 1) * 7, -6 + 22 * ease + Double(k % 2) * 4)
                let r = 2.6 * fade + 0.6
                w.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)),
                       with: .color(DuelInk.bright(seatColour).opacity(fade)))
            }
        case .setBack:
            // Back on a counter after a fall: a puff at the feet and two glints, no ring round the figure.
            dust(&w, at: p + Vec2(0, 13), spread: 16, t: t, count: s.detail.particles(4))
            star(&w, at: p + Vec2(-11, -18 + 4 * ease), inner: 1.2, outer: 3 + 3 * ease, points: 4, colour: DuelInk.chalk.opacity(fade))
            star(&w, at: p + Vec2(10, -22 + 4 * ease), inner: 1, outer: 2 + 2.5 * ease, points: 4, colour: DuelInk.chalk.opacity(0.8 * fade))
        case .stomp:
            dust(&w, at: p + Vec2(0, 14), spread: 34, t: t, count: s.detail.particles(8))
            ring(&w, at: p + Vec2(0, 14), r: 10 + 30 * ease, colour: DuelInk.chalk.opacity(0.7 * fade), width: 1.5, squash: 0.3)
        case .crumb, .breakPiece:
            shards(&w, at: p, t: t, count: pop.kind == .breakPiece ? s.detail.particles(10) : s.detail.particles(5),
                   reach: pop.kind == .breakPiece ? 30 : 16)
            if pop.kind == .breakPiece { dust(&w, at: p, spread: 22, t: t, count: s.detail.particles(6)) }
        case .eat:
            star(&w, at: p + Vec2(0, -6 - 8 * ease), inner: 1.4, outer: 3 + 3 * ease, points: 4, colour: DuelInk.chalk.opacity(fade))
            for k in 0..<3 {
                let q = p + Vec2(Double(k - 1) * 5, -2 - 6 * ease - Double(k % 2) * 3)
                w.fill(Path(ellipseIn: CGRect(x: q.x - 1.4, y: q.y - 1.4, width: 2.8, height: 2.8)), with: .color(DuelInk.leaf.opacity(fade)))
            }
        case .launch, .catapult:
            let big = pop.kind == .catapult
            dust(&w, at: p + Vec2(0, 14), spread: big ? 30 : 20, t: t, count: s.detail.particles(6))
            speedLines(&w, at: p + Vec2(0, 18), dir: Vec2(0, 1), length: big ? 22 : 14, count: big ? 4 : 3, t: t)
        case .steamStart:
            for k in 0..<3 {
                let q = p + Vec2(Double(k - 1) * 6, -14 * ease - Double(k) * 3)
                w.fill(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 4, width: 10, height: 8)), with: .color(DuelInk.steam.opacity(0.7 * fade)))
            }
        case .sneeze:
            w.fill(Path(ellipseIn: CGRect(x: p.x - 8 - 10 * ease, y: p.y - 6 - 6 * ease, width: 16 + 20 * ease, height: 12 + 12 * ease)),
                   with: .color(DuelInk.pepper.opacity(0.35 * fade)))
            for k in 0..<s.detail.particles(8) {
                let q = p + Vec2(angle: Double(k) * 0.8, length: 4 + 16 * ease)
                w.fill(Path(ellipseIn: CGRect(x: q.x - 0.8, y: q.y - 0.8, width: 1.6, height: 1.6)), with: .color(DuelInk.ink.opacity(fade)))
            }
        case .freeze:
            var lines = Path()
            for k in 0..<6 {
                let d = Vec2(angle: Double(k) * .pi / 3, length: 6 + 12 * ease)
                lines.move(to: p.cgPoint)
                lines.addLine(to: (p + d).cgPoint)
            }
            w.stroke(lines, with: .color(DuelInk.frostEdge.opacity(fade)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            ring(&w, at: p, r: 10 + 10 * ease, colour: DuelInk.frost.opacity(fade), width: 2)
        case .swap:
            var arcs = Path()
            arcs.addArc(center: p.cgPoint, radius: 12 + 4 * ease, startAngle: .radians(t * 4), endAngle: .radians(t * 4 + 2.2), clockwise: false)
            arcs.addArc(center: p.cgPoint, radius: 12 + 4 * ease, startAngle: .radians(t * 4 + .pi), endAngle: .radians(t * 4 + .pi + 2.2), clockwise: false)
            w.stroke(arcs, with: .color(DuelInk.chalk.opacity(fade)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        case .yank:
            speedLines(&w, at: p, dir: Vec2(1, 0), length: 16, count: 3, t: t)
            speedLines(&w, at: p, dir: Vec2(-1, 0), length: 16, count: 3, t: t)
        case .panic:
            ring(&w, at: p, r: 16 + 84 * ease, colour: DuelInk.chalk.opacity(0.85 * fade), width: 3 * fade + 0.6)
            ring(&w, at: p, r: 10 + 70 * ease, colour: DuelInk.butter.opacity(0.5 * fade), width: 2)
        case .whirl:
            var spiral = Path()
            for k in 0...24 {
                let a = Double(k) * 0.4 + t * 6
                let q = p + Vec2(angle: a, length: 3 + Double(k) * (0.6 + 0.6 * ease))
                if k == 0 { spiral.move(to: q.cgPoint) } else { spiral.addLine(to: q.cgPoint) }
            }
            w.stroke(spiral, with: .color(DuelInk.bright(seatColour).opacity(0.8 * fade)), lineWidth: 1.4)
        case .kettle:
            break   // the plume from the backdrop kettle says it
        }
    }

    /// The 12-lobe splat burst: a star of paint that springs out and settles, with droplets thrown up and falling.
    func splatBurst(_ w: inout GraphicsContext, _ s: DuelScene, at p: Vec2, size: Double, t: Double, colour: Color, seed: Int) {
        let ease = 1 - (1 - t) * (1 - t) * (1 - t)
        let lobes = DuelMotion.burstLobes
        var star = Path()
        for k in 0..<(lobes * 2) {
            let wob = 0.75 + 0.5 * DuelPaint.noise(seed &* 13 &+ k, 3)
            let len = (k.isMultiple(of: 2) ? size * wob : size * 0.45) * (0.35 + 0.65 * ease)
            let q = p + Vec2(angle: Double(k) * .pi / Double(lobes), length: len)
            if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
        }
        star.closeSubpath()
        w.fill(star, with: .color(colour.opacity(0.9 * (1 - t * t))))
        let drops = s.detail.burstDroplets
        for k in 0..<drops {
            let a = -Double.pi * (0.1 + 0.8 * Double(k) / Double(max(drops - 1, 1)))
            let speed = size * (1.6 + 1.2 * DuelPaint.noise(seed &+ k, 9))
            let q = p + Vec2(cos(a) * speed * ease, sin(a) * speed * ease + 26 * t * t)
            let r = max(0.8, size * 0.14 * (1 - t))
            w.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)), with: .color(colour.opacity(1 - t)))
        }
    }

    func ring(_ w: inout GraphicsContext, at p: Vec2, r: Double, colour: Color, width: Double, squash: Double = 1) {
        guard r > 0 else { return }
        w.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r * squash, width: r * 2, height: r * 2 * squash)),
                 with: .color(colour), lineWidth: width)
    }

    func star(_ w: inout GraphicsContext, at p: Vec2, inner: Double, outer: Double, points: Int, colour: Color) {
        guard outer > 0 else { return }
        var path = Path()
        for k in 0..<(points * 2) {
            let len = k.isMultiple(of: 2) ? outer : inner
            let q = p + Vec2(angle: Double(k) * .pi / Double(points) + 0.2, length: len)
            if k == 0 { path.move(to: q.cgPoint) } else { path.addLine(to: q.cgPoint) }
        }
        path.closeSubpath()
        w.fill(path, with: .color(colour))
    }

    func dust(_ w: inout GraphicsContext, at p: Vec2, spread: Double, t: Double, count: Int) {
        let ease = 1 - (1 - t) * (1 - t)
        for k in 0..<max(count, 2) {
            let side: Double = k.isMultiple(of: 2) ? 1 : -1
            let lane = Double(k / 2) + 1
            let q = p + Vec2(side * spread * ease * (0.5 + 0.25 * lane), -4 * lane * ease)
            let r = 2.5 + 3 * ease
            w.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r * 0.8, width: r * 2, height: r * 1.6)),
                   with: .color(DuelInk.chalk.opacity(0.75 * (1 - t))))
        }
    }

    func shards(_ w: inout GraphicsContext, at p: Vec2, t: Double, count: Int, reach: Double) {
        let ease = 1 - (1 - t) * (1 - t)
        for k in 0..<max(count, 2) {
            let a = -Double.pi * (0.05 + 0.9 * Double(k) / Double(max(count - 1, 1)))
            let q = p + Vec2(cos(a) * reach * ease, sin(a) * reach * ease + 30 * t * t)
            var c = w
            c.translateBy(x: q.x, y: q.y)
            c.rotate(by: .radians(Double(k) + t * 6))
            c.fill(Path(CGRect(x: -1.8, y: -1.2, width: 3.6, height: 2.4)), with: .color(DuelInk.cookie.opacity(1 - t * 0.6)))
        }
    }

    func speedLines(_ w: inout GraphicsContext, at p: Vec2, dir: Vec2, length: Double, count: Int, t: Double) {
        var lines = Path()
        let side = Vec2(-dir.y, dir.x)
        for k in 0..<count {
            let offset = side * (Double(k) - Double(count - 1) / 2) * 6
            let start = p + offset + dir * (4 + 10 * t)
            lines.move(to: start.cgPoint)
            lines.addLine(to: (start + dir * length * (1 - t * 0.5)).cgPoint)
        }
        w.stroke(lines, with: .color(DuelInk.chalk.opacity(0.9 * (1 - t))), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    // MARK: Hazards and perk objects (layer 7)

    func drawHazards(_ w: inout GraphicsContext, _ s: DuelScene) {
        let map = s.map
        for (i, h) in map.hazards.enumerated() {
            let state = s.world.hazardState(i)
            switch h.kind {
            case .hobRing:
                guard state != .off, s.isVisible(Vec2((h.x0 + h.x1) / 2, h.y0), margin: 80) else { continue }
                hobGlow(&w, s, h, hot: state == .on)
            case .steamVent:
                guard state != .off else { continue }
                steam(&w, s, base: Vec2((h.x0 + h.x1) / 2, h.y1), width: h.x1 - h.x0, height: h.y1 - h.y0, on: state == .on, seed: i)
            default:
                break
            }
        }
    }

    /// A ring warming (a dull glow) or hot (bright, with heat rising and the pan on it glowing along its top).
    func hobGlow(_ w: inout GraphicsContext, _ s: DuelScene, _ h: Hazard, hot: Bool) {
        let cx = (h.x0 + h.x1) / 2, width = h.x1 - h.x0
        let pulse = s.reduceMotion ? 1 : 0.85 + 0.15 * sin(s.now * (hot ? 9 : 4))
        var g = w
        g.opacity *= (hot ? 1 : 0.45) * pulse
        g.translateBy(x: cx, y: h.y0)
        g.scaleBy(x: 1, y: 0.32)
        let r = width * 0.62
        g.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
               with: .radialGradient(DuelInk.heatGlow, center: .zero, startRadius: 0, endRadius: r))
        w.fill(Path(roundedRect: CGRect(x: h.x0 + 4, y: h.y0 - 3, width: width - 8, height: 4), cornerRadius: 2),
               with: .color(DuelInk.heat.opacity(hot ? 0.95 : 0.45)))
        guard hot else { return }
        // Pans on the ring glow along their top.
        for (i, b) in s.map.boxes.enumerated() where s.map.boxKinds[i] == .pan && b.max.x > h.x0 && b.min.x < h.x1 {
            w.fill(Path(roundedRect: CGRect(x: b.min.x + 2, y: b.min.y - 1.5, width: b.width - 4, height: 3), cornerRadius: 1.5),
                   with: .color(DuelInk.heat.opacity(0.75 * pulse)))
        }
        guard s.detail.transparency, !s.reduceMotion else { return }
        var shimmer = Path()
        for k in 0..<3 {
            let x = h.x0 + width * (0.25 + 0.25 * Double(k))
            let phase = s.now * 2.2 + Double(k)
            shimmer.move(to: CGPoint(x: x, y: h.y0 - 8))
            for j in 1...6 {
                let y = h.y0 - 8 - Double(j) * 6
                shimmer.addLine(to: CGPoint(x: x + sin(phase * 3 + Double(j)) * 2.2, y: y))
            }
        }
        w.stroke(shimmer, with: .color(DuelInk.heat.opacity(0.25)), lineWidth: 1)
    }

    /// A steam column of rising puffs: a few faint wisps while warming, a full column while on. Low tier (no
    /// transparency): fewer flat chalk puffs.
    func steam(_ w: inout GraphicsContext, _ s: DuelScene, base: Vec2, width: Double, height: Double, on: Bool, seed: Int) {
        guard s.isVisible(base - Vec2(0, height / 2), margin: height) else { return }
        let count = on ? s.detail.steamPuffs : max(2, s.detail.steamPuffs / 4)
        let flat = !s.detail.transparency
        let time = s.reduceMotion ? 0.4 : s.now
        for k in 0..<count {
            var phase = (time * (on ? 1.1 : 0.7) + Double(k) / Double(count) + Double(seed) * 0.13).truncatingRemainder(dividingBy: 1)
            if phase < 0 { phase += 1 }
            let rise = on ? height : height * 0.22
            let y = base.y - phase * rise
            let x = base.x + sin(time * 2 + Double(k) * 1.7) * width * 0.22 * phase
            let r = width * (0.22 + 0.3 * phase)
            let alpha = (1 - phase) * (on ? 0.5 : 0.3)
            let rect = CGRect(x: x - r, y: y - r * 0.85, width: r * 2, height: r * 1.7)
            if flat {
                guard k.isMultiple(of: 2) else { continue }
                w.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.2, dy: r * 0.2)), with: .color(DuelInk.chalk))
                w.stroke(Path(ellipseIn: rect.insetBy(dx: r * 0.2, dy: r * 0.2)), with: .color(DuelInk.steam), lineWidth: 0.8)
            } else {
                w.fill(Path(ellipseIn: rect), with: .color(DuelInk.steam.opacity(alpha)))
            }
        }
    }

    /// The backdrop kettle's plume once the kettle boils: puffs rising from its spout, on its parallax layer.
    func drawKettleSteam(_ w: inout GraphicsContext, _ s: DuelScene) {
        let parallax = DuelBackdrop.kettleParallax(s.detail)
        let spout = DuelBackdrop.kettleSpout(s.map) + DuelBackdrop.shift(cameraCenter: s.camera.center, map: s.map, parallax: parallax)
        let count = s.detail.particles(10)
        let time = s.reduceMotion ? 0.5 : s.now
        for k in 0..<count {
            var phase = (time * 0.8 + Double(k) / Double(count)).truncatingRemainder(dividingBy: 1)
            if phase < 0 { phase += 1 }
            let q = spout + Vec2(-26 * phase + sin(time * 1.6 + Double(k)) * 6 * phase, -90 * phase)
            let r = 4 + 14 * phase
            let colour = s.detail.transparency ? DuelInk.steam.opacity((1 - phase) * 0.6) : DuelInk.chalk
            w.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r * 0.8, width: r * 2, height: r * 1.6)), with: .color(colour))
        }
    }

    func drawObjects(_ w: inout GraphicsContext, _ s: DuelScene) {
        let ppu = s.detail.pixelsPerUnit
        for o in s.view.objects where s.isVisible(o.position, margin: 140) {
            let palette = palette(o.owner)
            switch o.kind {
            case .board:
                stamp(&w, DuelSpriteKey(kind: .board, pixelsPerUnit: ppu), at: o.position, angle: 0)
                ring(&w, at: o.position + Vec2(WorldObject.boardHalfLength - 6, 3), r: 1.6, colour: DuelInk.deep(palette), width: 1.2)
            case .perkTomato:
                stamp(&w, DuelSpriteKey(kind: .tomato, pixelsPerUnit: ppu), at: o.position, angle: o.position.x / WorldObject.tomatoRadius)
            case .pinRoller:
                stamp(&w, DuelSpriteKey(kind: .pin, pixelsPerUnit: ppu), at: o.position, angle: o.position.x / 9)
            case .ventWarning:
                ring(&w, at: o.position, r: 10 + 3 * sin(s.now * 10), colour: DuelInk.deep(palette).opacity(0.8), width: 1.4, squash: 0.3)
                steam(&w, s, base: o.position, width: 30, height: 150, on: false, seed: o.serial)
            case .vent:
                ring(&w, at: o.position, r: 12, colour: DuelInk.deep(palette).opacity(0.8), width: 1.4, squash: 0.3)
                steam(&w, s, base: o.position, width: 30, height: 150, on: true, seed: o.serial)
            case .whirlpool:
                whirlpool(&w, s, at: o.position, palette: palette)
            case .pepperCloud:
                pepperCloud(&w, s, at: o.position, seed: o.serial)
            }
        }
    }

    /// The drain whirlpool: three spiral arms in the owner's colour turning inward, a dark eddy in the middle.
    func whirlpool(_ w: inout GraphicsContext, _ s: DuelScene, at p: Vec2, palette: Int?) {
        let radius = 130.0
        let turn = s.reduceMotion ? 0 : s.now * 2.4
        if s.detail.transparency {
            w.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                   with: .color(DuelInk.bright(palette).opacity(0.06)))
        }
        var arms = Path()
        for arm in 0..<3 {
            let start = Double(arm) * 2 * .pi / 3 + turn
            for k in 0...26 {
                let f = Double(k) / 26
                let q = p + Vec2(angle: start + f * 4.2, length: radius * (1 - f) + 14 * f)
                if k == 0 { arms.move(to: q.cgPoint) } else { arms.addLine(to: q.cgPoint) }
            }
        }
        w.stroke(arms, with: .color(DuelInk.bright(palette).opacity(0.55)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        w.stroke(arms, with: .color(DuelInk.chalk.opacity(0.4)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        w.fill(Path(ellipseIn: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)), with: .color(DuelInk.ink.opacity(0.22)))
        ring(&w, at: p, r: 14, colour: DuelInk.deep(palette).opacity(0.7), width: 1.2)
    }

    /// A pepper cloud: soft grey-brown puffs with dark specks. Low tier: flat chalk puffs with a pepper edge.
    func pepperCloud(_ w: inout GraphicsContext, _ s: DuelScene, at p: Vec2, seed: Int) {
        let flat = !s.detail.transparency
        let time = s.reduceMotion ? 0 : s.now
        for k in 0..<6 {
            let a = Double(k) * 1.047 + Double(seed % 7) * 0.3
            let q = p + Vec2(angle: a + sin(time * 0.8 + Double(k)) * 0.15, length: 30)
            let r = 30 + 6 * sin(time * 1.3 + Double(k) * 2)
            let rect = CGRect(x: q.x - r, y: q.y - r * 0.8, width: r * 2, height: r * 1.6)
            if flat {
                w.fill(Path(ellipseIn: rect), with: .color(DuelInk.chalk))
                w.stroke(Path(ellipseIn: rect), with: .color(DuelInk.pepper), lineWidth: 1)
            } else {
                w.fill(Path(ellipseIn: rect), with: .color(DuelInk.pepper.opacity(0.16)))
            }
        }
        for k in 0..<s.detail.particles(16) {
            let a = DuelPaint.noise(seed &* 3 &+ k, 5) * 2 * .pi + time * 0.4
            let d = 8 + DuelPaint.noise(seed &* 3 &+ k, 6) * 50
            let q = p + Vec2(angle: a, length: d)
            w.fill(Path(ellipseIn: CGRect(x: q.x - 1, y: q.y - 1, width: 2, height: 2)), with: .color(DuelInk.ink.opacity(0.7)))
        }
    }

    // MARK: Aim arc (layer 11)

    /// Chalk dots with a 1 pt ink edge, 3 pt across, fading along the path.
    func drawAimArc(_ w: inout GraphicsContext, _ s: DuelScene, arc: [Vec2]?) {
        guard let arc, arc.count > 1 else { return }
        let r = 1.5 / s.scale, edge = 1 / s.scale
        for (k, p) in arc.enumerated() {
            let alpha = 1 - 0.7 * Double(k) / Double(arc.count - 1)
            let outer = CGRect(x: p.x - r - edge, y: p.y - r - edge, width: (r + edge) * 2, height: (r + edge) * 2)
            w.fill(Path(ellipseIn: outer), with: .color(DuelInk.ink.opacity(0.75 * alpha)))
            w.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(DuelInk.chalk.opacity(alpha)))
        }
    }
}
#endif
