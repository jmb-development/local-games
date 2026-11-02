#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

// MARK: - Package B: pea and hit behaviours: drawing
//
// Owned by its package. Implement `DuelCanvasLayer` hooks (DuelCanvas.swift) inside `PeaCanvas`; it is already
// registered in `DuelRenderer.layers`. No emojis.
//
// Everything here is worked out on the phone from data already sent: `fl` bits (pan ready, sitting, seasoning),
// hp/maxHP and ammo, cached perk lists, pea kinds 6 (thorn) and 7 (parried), and pops 22, 24, 26 (data 1), 27, 28.

enum PeaCanvas: DuelCanvasLayer {
    typealias Perk = PerkDuel.Perk
    typealias Flag = PerkDuel.FighterFlag

    static let pickleGreen = Color(red: 0.45, green: 0.78, blue: 0.25)
    static let ice = Color(red: 0.8, green: 0.94, blue: 1.0)
    static let iron = Color(white: 0.22)
    static let plate = Color(white: 0.98)
    static let steam = Color.white

    // MARK: Layers

    static func draw(_ layer: DuelLayer, _ ctx: inout GraphicsContext, _ scene: DuelScene) {
        switch layer {
        case .ground: drawPlates(&ctx, scene)
        case .afterShots: drawPeaHints(&ctx, scene)
        default: break
        }
    }

    /// Sit-Down Dinner: a small plate under a sitting figure, rimmed in its colour.
    static func drawPlates(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        for (f, seat) in scene.seated where f.alive && f.has(Flag.sitting) {
            let r = f.radius + 7
            let p = f.position
            let rect = CGRect(x: p.x - r, y: p.y - r * 0.72 + 3, width: r * 2, height: r * 1.44)
            var c = ctx
            if f.isHidden && f.id != scene.me { c.opacity = 0.15 }
            c.fill(Path(ellipseIn: rect), with: .color(plate.opacity(0.85)))
            c.stroke(Path(ellipseIn: rect), with: .color(scene.color(seat: seat).opacity(0.7)), lineWidth: 2)
            c.stroke(Path(ellipseIn: rect.insetBy(dx: 4, dy: 3)), with: .color(Color(white: 0.75)), lineWidth: 0.8)
        }
    }

    /// Steam Peas inside clutter look ghostly; Drying Rack peas that hang get a small steam ring.
    static func drawPeaHints(_ ctx: inout GraphicsContext, _ scene: DuelScene) {
        var steamSeats: [Int] = []
        var rackSeats: [Int] = []
        for (f, seat) in scene.seated {
            let build = f.build
            if build.contains(.steamPeas) { steamSeats.append(seat) }
            if build.contains(.dryingRack) { rackSeats.append(seat) }
        }
        let blockers = steamSeats.isEmpty ? [] : scene.view.blockers
        var hanging: [Int] = []
        for shot in scene.view.shots {
            let p = shot.position
            let r = max(shot.radius, 2)
            if steamSeats.contains(shot.owner),
               blockers.contains(where: { $0.contact(center: p, radius: r * 0.5) != nil }) {
                // A white veil over the pea reads as about 40% opacity on the clutter.
                let veil = CGRect(x: p.x - r - 1, y: p.y - r - 1, width: (r + 1) * 2, height: (r + 1) * 2)
                ctx.fill(Path(ellipseIn: veil), with: .color(steam.opacity(0.6)))
                ctx.stroke(Path(ellipseIn: veil.insetBy(dx: -2, dy: -2)), with: .color(steam.opacity(0.5)),
                           style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
            if rackSeats.contains(shot.owner) {
                let key = shot.id * 8 + shot.owner
                if HangTracker.shared.isHanging(key: key, at: p, time: scene.time) {
                    hanging.append(key)
                    let rr = r + 4 + 1.2 * sin(scene.time * 6)
                    let ring = CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)
                    ctx.stroke(Path(ellipseIn: ring), with: .color(steam.opacity(0.85)),
                               style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5], dashPhase: CGFloat(scene.time * 8)))
                    // Two wisps rising.
                    for k in 0..<2 {
                        let phase = (scene.time * 1.3 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                        let w = p + Vec2(Double(k) * 4 - 2, -(r + 3 + phase * 8))
                        let s = 1.6 * (1 - phase) + 0.4
                        ctx.fill(Path(ellipseIn: CGRect(x: w.x - s, y: w.y - s, width: s * 2, height: s * 2)),
                                 with: .color(steam.opacity(0.8 * (1 - phase))))
                    }
                }
            }
        }
        if !rackSeats.isEmpty { HangTracker.shared.prune(keeping: scene.view.shots.map { $0.id * 8 + $0.owner }) }
    }

    // MARK: On the figure

    static func drawOnFighter(_ ctx: inout GraphicsContext, _ f: PerkDuel.FighterView, seat: Int, _ scene: DuelScene) {
        let counts = PerkDuel.PerkCounts(f.build)
        let r = f.radius
        let p = f.position
        let flags = f.flags ?? 0

        // Hangry: the ring pulses red while it's on.
        let n = counts[.hangry]
        if n > 0, f.maxHP > 0, Double(f.hp) < PerkDuel.PeaPerks.hangryLine(n) * Double(f.maxHP) {
            let pulse = 0.5 + 0.5 * sin(scene.time * 9)
            let rr = r + 2 + pulse * 1.5
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)),
                       with: .color(Color.red.opacity(0.45 + 0.45 * pulse)), lineWidth: 2.5)
        }

        // Spoon indicators (one at most): pan > shave > melon > bottom scoop > seasoning.
        let dir = Vec2(angle: f.aim)
        let tip = p + dir * (r + 7)
        if PerkDuel.spoonIndicator(flags) == Flag.panReady {
            let c = tip + dir * 1.5
            let pan = CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11)
            ctx.fill(Path(ellipseIn: pan), with: .color(iron))
            ctx.stroke(Path(ellipseIn: pan), with: .color(Color(white: 0.6)), lineWidth: 1.2)
            ctx.fill(Path(ellipseIn: pan.insetBy(dx: 3, dy: 3).offsetBy(dx: -0.8, dy: -0.8)),
                     with: .color(.white.opacity(0.25)))
            return
        }
        guard PerkDuel.spoonIndicator(flags) == nil else { return }
        let scoop = counts[.bottomOfTheBowl]
        if scoop > 0, f.reload == nil, f.ammo > 0, f.ammo <= PerkDuel.PeaPerks.scoopAmmo(scoop) {
            let pr = 4.6
            let c = tip + dir * 1
            let pea = CGRect(x: c.x - pr, y: c.y - pr, width: pr * 2, height: pr * 2)
            ctx.fill(Path(ellipseIn: pea), with: .color(scene.color(seat: seat)))
            ctx.stroke(Path(ellipseIn: pea), with: .color(.white), lineWidth: 1.2)
            return
        }
        let level = f.seasoning
        if level > 0 {
            // Salt dots in an arc round the spoon tip, one per level.
            for k in 0..<level {
                let a = f.aim + (Double(k) - Double(level - 1) / 2) * 0.55
                let d = tip + Vec2(angle: a, length: 6)
                ctx.fill(Path(ellipseIn: CGRect(x: d.x - 1.6, y: d.y - 1.6, width: 3.2, height: 3.2)), with: .color(.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: d.x - 1.6, y: d.y - 1.6, width: 3.2, height: 3.2)),
                           with: .color(Color(white: 0.45)), lineWidth: 0.6)
            }
        }
    }

    // MARK: Peas

    static func drawShot(_ ctx: inout GraphicsContext, _ shot: PerkDuel.ShotView, color: Color, _ scene: DuelScene) -> Bool {
        let p = shot.position
        switch shot.shotKind {
        case .thorn:
            // A small green-tipped spike in the owner's colour.
            let r = max(shot.radius, 2)
            var star = Path()
            for k in 0..<8 {
                let q = p + Vec2(angle: Double(k) * .pi / 4, length: k.isMultiple(of: 2) ? r + 1.8 : r * 0.6)
                if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
            }
            star.closeSubpath()
            ctx.fill(star, with: .color(color))
            ctx.stroke(star, with: .color(pickleGreen.opacity(0.9)), lineWidth: 0.8)
            return true
        case .parried:
            // A pea knocked back: owner colour with a dark iron rim and a white streak.
            let r = max(shot.radius, 2)
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect.offsetBy(dx: 1, dy: 1.5)), with: .color(DuelColors.shadow))
            ctx.fill(Path(ellipseIn: rect), with: .color(color))
            ctx.stroke(Path(ellipseIn: rect), with: .color(iron), lineWidth: 1.6)
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5)), with: .color(.white.opacity(0.8)), lineWidth: 1)
            return true
        default:
            return false
        }
    }

    // MARK: Pops

    static func drawPop(_ ctx: inout GraphicsContext, _ pop: PerkDuel.Mark, _ scene: DuelScene) -> Bool {
        let p = pop.position
        func ring(_ r: Double, _ color: Color, _ width: Double, dash: [CGFloat] = []) {
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                       with: .color(color), style: StrokeStyle(lineWidth: width, dash: dash))
        }
        switch PerkDuel.PopKind(rawValue: pop.kind) ?? .hit {
        case .pickle:
            if pop.data == 1 {
                // Clean Plate: a small green ring on the eater.
                ring(20, pickleGreen.opacity(0.9), 3)
                ring(13, .white.opacity(0.8), 1.5)
            } else {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 60, y: p.y - 60, width: 120, height: 120)),
                         with: .color(pickleGreen.opacity(0.18)))
                ring(60, pickleGreen.opacity(0.95), 4)
                ring(40, .white.opacity(0.7), 2, dash: [6, 4])
            }
            return true
        case .drop:
            // A pea tumbling out of the bowl.
            let c = p + Vec2(9, 10)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(DuelColors.pea))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(.white), lineWidth: 1)
            var trail = Path()
            trail.move(to: (p + Vec2(3, 1)).cgPoint)
            trail.addLine(to: (c + Vec2(-2.5, -2.5)).cgPoint)
            ctx.stroke(trail, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 2]))
            return true
        case .crack where pop.data == 1:
            // Ice Cube: ice shards bursting off the figure.
            var shards = Path()
            for k in 0..<6 {
                let a = Double(k) * .pi / 3 + 0.3
                shards.move(to: (p + Vec2(angle: a, length: 8)).cgPoint)
                shards.addLine(to: (p + Vec2(angle: a, length: 19)).cgPoint)
            }
            ctx.stroke(shards, with: .color(ice), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            ring(13, .white.opacity(0.9), 1.5)
            return true
        case .parry:
            // A bright clang arc.
            ring(11, .white, 3)
            ring(16, iron.opacity(0.6), 1.5, dash: [3, 3])
            return true
        case .crumble:
            for k in 0..<5 {
                let q = p + Vec2(angle: Double(k) * 1.26, length: 5)
                ctx.fill(Path(CGRect(x: q.x - 1.5, y: q.y - 1.5, width: 3, height: 3)),
                         with: .color(Color(red: 0.85, green: 0.65, blue: 0.35)))
            }
            return true
        default:
            return false
        }
    }
}

/// Remembers where each Drying Rack pea was last drawn, so a pea that stopped can be told apart (the host doesn't
/// send a hanging flag). Drawing happens on one thread at a time; the lock keeps it safe anyway.
final class HangTracker: @unchecked Sendable {
    static let shared = HangTracker()
    private let lock = NSLock()
    private var seen: [Int: (pos: Vec2, since: Double)] = [:]

    /// True when the pea `key` has stayed put for a short while.
    func isHanging(key: Int, at pos: Vec2, time: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let old = seen[key], old.pos.distance(to: pos) < 0.75 {
            return time - old.since > 0.1
        }
        seen[key] = (pos, time)
        return false
    }

    func prune(keeping keys: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        guard seen.count > keys.count + 16 else { return }
        let keep = Set(keys)
        seen = seen.filter { keep.contains($0.key) }
    }
}
#endif
