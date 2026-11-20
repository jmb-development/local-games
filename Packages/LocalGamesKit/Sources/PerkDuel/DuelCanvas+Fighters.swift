#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The figures (spec 7.4): side-on toy pegs, 20 x 28 u. A deep base disc, a lacquered capsule body in the
// player's colour with their mark on the chest, a round head wearing their avatar, and a wooden spoon held out
// along the aim that snaps forward on a flick. They squash on landing, stretch when fast, lean into a run, turn
// over in a roll and tilt back when stunned (`DuelMotion.pose`). Statuses are drawn on the figure so colour is
// never the only cue: a frost block, flames, syrup drips, a soap bubble, a napkin, a pepper puff. Health bars,
// ammo pips, name tags and my chevron are drawn afterwards in screen points.

extension DuelRenderer {
    // Shapes in figure space: feet at the origin, up is negative y. Built once.
    static let baseDisc = Path(ellipseIn: CGRect(x: -10, y: -3, width: 20, height: 5))
    static let bodyShape = Path(roundedRect: CGRect(x: -7.5, y: -20, width: 15, height: 18.5), cornerRadius: 6.5)
    static let bodyBand = Path(roundedRect: CGRect(x: -7.5, y: -7, width: 15, height: 3), cornerRadius: 1.2)
    static let headCircle = Path(ellipseIn: CGRect(x: -6.8, y: -28, width: 13.6, height: 13.6))
    static let headRect = CGRect(x: -6.8, y: -28, width: 13.6, height: 13.6)
    static let markRect = CGRect(x: -3.4, y: -16, width: 6.8, height: 6.8)
    static let figureGloss = Path(ellipseIn: CGRect(x: -5.5, y: -18.5, width: 4, height: 9))
    static let frostBlock = Path(roundedRect: CGRect(x: -12.5, y: -31, width: 25, height: 33), cornerRadius: 4)
    static let bubbleRing = Path(ellipseIn: CGRect(x: -19, y: -33, width: 38, height: 38))
    static let napkin: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -13, y: -38))
        p.addQuadCurve(to: CGPoint(x: 13, y: -38), control: CGPoint(x: 0, y: -46))
        p.addLine(to: CGPoint(x: 10, y: -34))
        p.addQuadCurve(to: CGPoint(x: -10, y: -34), control: CGPoint(x: 0, y: -39))
        p.closeSubpath()
        return p
    }()
    static let napkinStrings: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -10, y: -35))
        p.addLine(to: CGPoint(x: -5, y: -24))
        p.move(to: CGPoint(x: 10, y: -35))
        p.addLine(to: CGPoint(x: 5, y: -24))
        return p
    }()
    static let flameShape: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -2.4, y: 0))
        p.addQuadCurve(to: CGPoint(x: 0, y: -7), control: CGPoint(x: -3, y: -4))
        p.addQuadCurve(to: CGPoint(x: 2.4, y: 0), control: CGPoint(x: 3, y: -4))
        p.closeSubpath()
        return p
    }()

    // MARK: Shadows (layer 8)

    /// A contact shadow on the surface under each figure and loose body: an ellipse that shrinks and fades as the
    /// thing rises. Soft (radial) on standard and high, flat on low.
    func drawShadows(_ w: inout GraphicsContext, _ s: DuelScene) {
        let soft = s.detail.shadows != .flat
        for f in s.view.fighters where f.alive && s.isVisible(f.position, margin: 30) {
            let feet = f.feet
            guard let ground = s.world.groundUnder(feet: feet, halfWidth: 6, up: 2, down: 420, current: nil) else { continue }
            let height = max(ground.point.y - feet.y, 0)
            let lift = min(height / 180, 1)
            shadow(&w, at: Vec2(feet.x, ground.point.y), width: 24 * (1 - 0.45 * lift), strength: 1 - 0.75 * lift, soft: soft)
        }
        let softLoose = s.detail.shadows == .softAll
        let dyn = s.world.dyn
        for (i, d) in s.map.dynamic.enumerated() where d.isLoose && i < dyn.loosePos.count && dyn.looseGone[i] <= 0 {
            let p = dyn.loosePos[i]
            let bottom = p.y + (d.role == .looseBall ? d.radius : d.half.y)
            guard s.isVisible(p, margin: 30),
                  let ground = s.world.groundUnder(feet: Vec2(p.x, bottom - 1), halfWidth: 4, up: 2, down: 300, current: nil)
            else { continue }
            let lift = min(max(ground.point.y - bottom, 0) / 150, 1)
            let size = d.role == .looseBall ? d.radius * 1.9 : d.half.x * 2.3
            shadow(&w, at: Vec2(p.x, ground.point.y), width: size * (1 - 0.4 * lift), strength: 0.8 * (1 - 0.7 * lift), soft: softLoose)
        }
    }

    func shadow(_ w: inout GraphicsContext, at p: Vec2, width: Double, strength: Double, soft: Bool) {
        guard strength > 0.02, width > 0 else { return }
        let h = width * 0.22
        let rect = CGRect(x: p.x - width / 2, y: p.y - h / 2, width: width, height: h)
        if soft {
            var c = w
            c.opacity *= strength
            c.translateBy(x: p.x, y: p.y)
            c.scaleBy(x: 1, y: 0.22)
            let r = width * 0.62
            c.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                   with: .radialGradient(DuelInk.softShadow, center: .zero, startRadius: 0, endRadius: r))
        } else {
            w.fill(Path(ellipseIn: rect), with: .color(DuelInk.shadow.opacity(0.24 * strength)))
        }
    }

    // MARK: Figures (layer 9)

    /// Every figure, back to front by seat, mine last.
    func drawFighters(_ w: inout GraphicsContext, _ s: DuelScene, client: DuelClient) {
        let fighters = s.view.fighters
        for pass in 0..<2 {
            for (k, f) in fighters.enumerated() where k < s.view.seatList.count {
                let seat = s.view.seatList[k]
                let mine = seat == s.mySeat
                guard (pass == 1) == mine, s.isVisible(f.position, margin: 50) else { continue }
                if f.alive {
                    drawFigure(&w, s, f, seat: seat, flash: client.flash(seat: seat, at: s.now))
                } else if !s.map.hasFallen(pos: f.position) {
                    drawToppled(&w, s, f, seat: seat)
                }
            }
        }
    }

    func drawFigure(_ w: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, seat: Int, flash: Double) {
        let palette = palette(seat)
        let index = PlayerTint.wrappedIndex(palette ?? seat)
        let t = seat < DuelRenderer.seats ? animClock[seat] : s.now
        let body = seat == s.mySeat ? s.myBody : nil
        let rolling = body?.isRolling ?? f.isRolling
        let velocity = body?.vel ?? f.velocity
        let grounded = body?.grounded ?? f.isGrounded
        var rollProgress: Double?
        if rolling, seat < DuelRenderer.seats {
            rollProgress = min(max((s.now - rollStart[seat]) / PerkDuel.Tuning.rollTime, 0), 1)
        }
        let landAge: Double? = seat < DuelRenderer.seats && s.now - landAt[seat] < 0.7 ? s.now - landAt[seat] : nil
        let speed = seat < DuelRenderer.seats ? landSpeed[seat] : 0
        let pose = DuelMotion.pose(velocity: velocity, grounded: grounded, stunned: f.isStunned, rollProgress: rollProgress,
                                   landAge: landAge, landSpeed: speed, time: t, phase: Double(seat) * 0.37,
                                   reduceMotion: s.reduceMotion)
        if let rollProgress { drawDashTrail(&w, s, feet: f.feet, velocity: velocity, grounded: grounded, t: rollProgress) }
        var c = w
        // Untouchable after a set-back: a quick blink. Reduce Motion: a steady fade while rolling.
        if f.isUntouchable && !rolling { c.opacity *= 0.55 + 0.3 * (sin(s.now * 26) > 0 ? 1 : 0) }
        if rolling && s.reduceMotion { c.opacity *= 0.6 }
        let feet = f.feet
        c.translateBy(x: feet.x, y: feet.y - pose.lift)
        if pose.tilt != 0 { c.rotate(by: .radians(pose.tilt)) }
        if pose.scaleX != 1 || pose.scaleY != 1 { c.scaleBy(x: pose.scaleX, y: pose.scaleY) }
        if pose.spin != 0 {
            c.translateBy(x: 0, y: -14)
            c.rotate(by: .radians(pose.spin))
            c.translateBy(x: 0, y: 14)
        }
        let deep = DuelInk.deep[index]

        // Napkin canopy behind the head while gliding.
        if f.has(PerkDuel.FighterFlag.gliding) {
            c.stroke(DuelRenderer.napkinStrings, with: .color(DuelInk.ink.opacity(0.5)), lineWidth: 0.6)
            c.fill(DuelRenderer.napkin, with: .color(DuelInk.chalk))
            c.stroke(DuelRenderer.napkin, with: .color(DuelInk.ink.opacity(0.35)), lineWidth: 0.7)
        }
        // The base, the body, a band, the mark, the head with the avatar.
        c.fill(DuelRenderer.baseDisc, with: .color(deep))
        c.fill(DuelRenderer.bodyShape, with: .linearGradient(DuelInk.lacquer[index], startPoint: CGPoint(x: -7, y: -20),
                                                             endPoint: CGPoint(x: 8, y: -1)))
        c.fill(DuelRenderer.figureGloss, with: .color(DuelInk.chalk.opacity(0.35)))
        c.fill(DuelRenderer.bodyBand, with: .color(deep.opacity(0.55)))
        c.stroke(DuelRenderer.bodyShape, with: .color(deep), lineWidth: 1.1)
        let id = playerID(s, seat)
        if let id, let mark = c.resolveSymbol(id: DuelSymbol.mark(id)) {
            drawUpright(&c, mark, in: DuelRenderer.markRect)
        }
        c.fill(DuelRenderer.headCircle, with: .color(DuelInk.chalk))
        if let id, let avatar = c.resolveSymbol(id: DuelSymbol.avatar(id)) {
            drawUpright(&c, avatar, in: DuelRenderer.headRect)
        }
        c.stroke(DuelRenderer.headCircle, with: .color(deep), lineWidth: 1.1)
        // The spoon along the aim, snapping forward on a flick.
        drawSpoon(&c, s, f, seat: seat)
        // Statuses.
        if f.isFrozen {
            c.fill(DuelRenderer.frostBlock, with: .color(DuelInk.frost.opacity(0.55)))
            c.stroke(DuelRenderer.frostBlock, with: .color(DuelInk.frostEdge.opacity(0.8)), lineWidth: 1)
            var shine = Path()
            shine.move(to: CGPoint(x: -9, y: -27))
            shine.addLine(to: CGPoint(x: -9, y: -14))
            c.stroke(shine, with: .color(DuelInk.chalk.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        if f.isBurning { drawFlames(&c, s, seed: seat) }
        if f.isSlowed {
            for k in 0..<3 {
                let x = Double(k - 1) * 6
                let drop = 2 + (s.reduceMotion ? 1 : (sin(s.now * 3 + Double(k) * 2) + 1) * 1.5)
                c.fill(Path(roundedRect: CGRect(x: x - 1.4, y: -2, width: 2.8, height: 2 + drop), cornerRadius: 1.4),
                       with: .color(DuelInk.syrup.opacity(0.85)))
            }
        }
        if f.has(PerkDuel.FighterFlag.sneezing) {
            c.fill(Path(ellipseIn: CGRect(x: 4, y: -34, width: 12, height: 9)), with: .color(DuelInk.pepper.opacity(0.35)))
            for k in 0..<4 {
                let q = CGPoint(x: 6 + Double(k % 2) * 5 + Double(k) * 0.7, y: -32 + Double(k / 2) * 4)
                c.fill(Path(ellipseIn: CGRect(x: q.x, y: q.y, width: 1.4, height: 1.4)), with: .color(DuelInk.ink.opacity(0.8)))
            }
        }
        if f.shields > 0 || f.has(PerkDuel.FighterFlag.bubbleUp) {
            let wobble = s.reduceMotion ? 1 : 1 + 0.03 * sin(s.now * 5)
            var b = c
            b.translateBy(x: 0, y: -14)
            b.scaleBy(x: wobble, y: 2 - wobble)
            b.translateBy(x: 0, y: 14)
            b.fill(DuelRenderer.bubbleRing, with: .color(DuelInk.bubble.opacity(0.14)))
            b.stroke(DuelRenderer.bubbleRing, with: .color(DuelInk.bubble.opacity(0.85)), lineWidth: 1.2)
            var gloss = Path()
            gloss.addArc(center: CGPoint(x: 0, y: -14), radius: 15.5, startAngle: .degrees(200), endAngle: .degrees(245), clockwise: false)
            b.stroke(gloss, with: .color(DuelInk.chalk.opacity(0.9)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        // The hit flash: the figure goes chalk for a moment.
        if flash > 0.01 {
            c.fill(DuelRenderer.bodyShape, with: .color(DuelInk.chalk.opacity(0.8 * flash)))
            c.fill(DuelRenderer.headCircle, with: .color(DuelInk.chalk.opacity(0.6 * flash)))
        }
    }

    /// The wooden spoon from the shoulder along the aim; on a flick it is drawn pulled back, then swings through.
    func drawSpoon(_ c: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, seat: Int) {
        var angle = f.aim
        if seat < DuelRenderer.seats, !s.reduceMotion {
            let age = s.now - flickAt[seat]
            if age >= 0 && age < 0.14 {
                let k = 1 - age / 0.14
                let side: Double = cos(f.aim) >= 0 ? 1 : -1
                angle -= side * 0.9 * k * k
            }
        }
        var sp = c
        sp.translateBy(x: 0, y: -12)
        sp.rotate(by: .radians(angle))
        var handle = Path()
        handle.move(to: CGPoint(x: 3, y: 0))
        handle.addLine(to: CGPoint(x: 13, y: 0))
        sp.stroke(handle, with: .color(DuelInk.woodEdge), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
        sp.stroke(handle, with: .color(DuelInk.wood), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        let bowl = CGRect(x: 12, y: -2.4, width: 6.5, height: 4.8)
        sp.fill(Path(ellipseIn: bowl), with: .color(DuelInk.wood))
        sp.stroke(Path(ellipseIn: bowl), with: .color(DuelInk.woodEdge), lineWidth: 0.7)
        if f.has(PerkDuel.FighterFlag.parryReady) {
            let glint = 1.6 + (s.reduceMotion ? 0 : 0.6 * sin(s.now * 8))
            var star = Path()
            star.move(to: CGPoint(x: 15.2 - glint, y: -3.5))
            star.addLine(to: CGPoint(x: 15.2 + glint, y: -3.5))
            star.move(to: CGPoint(x: 15.2, y: -3.5 - glint))
            star.addLine(to: CGPoint(x: 15.2, y: -3.5 + glint))
            sp.stroke(star, with: .color(DuelInk.chalk), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        }
    }

    func drawFlames(_ c: inout GraphicsContext, _ s: DuelScene, seed: Int) {
        let spots: [(Double, Double, Double)] = [(-5, -26, 0.8), (0.5, -29, 1.1), (5.5, -25, 0.75)]
        for (k, spot) in spots.enumerated() {
            let flicker = s.reduceMotion ? 1 : 0.8 + 0.25 * sin(s.now * 17 + Double(k * 2 + seed))
            var fl = c
            fl.translateBy(x: spot.0, y: spot.1)
            fl.scaleBy(x: spot.2, y: spot.2 * flicker)
            fl.fill(DuelRenderer.flameShape, with: .linearGradient(DuelInk.flame, startPoint: CGPoint(x: 0, y: -7), endPoint: .zero))
        }
    }

    /// A dash (roll) leaves a short chalk streak behind the figure, and a puff of dust where it pushed off the
    /// ground. Both fade out over the roll (`t` 0...1). Reduce Motion keeps only a faint, still streak.
    func drawDashTrail(_ w: inout GraphicsContext, _ s: DuelScene, feet: Vec2, velocity: Vec2, grounded: Bool, t: Double) {
        guard abs(velocity.x) > 1 else { return }
        let back = Vec2(velocity.x > 0 ? -1 : 1, 0)
        let middle = feet - Vec2(0, PerkDuel.Tuning.bodyHalf.y) + back * 8
        if s.reduceMotion {
            var c = w
            c.opacity *= 0.5
            speedLines(&c, at: middle, dir: back, length: 14, count: 2, t: 0.5)
            return
        }
        speedLines(&w, at: middle, dir: back, length: 22, count: 3, t: t)
        if grounded, t < 0.8 {
            dust(&w, at: feet + back * (6 + 10 * t), spread: 10, t: t / 0.8, count: s.detail.particles(4))
        }
    }

    /// A knocked-out figure still on the map lies on its side, faded.
    func drawToppled(_ w: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, seat: Int) {
        let index = PlayerTint.wrappedIndex(palette(seat) ?? seat)
        var c = w
        c.opacity *= 0.6
        c.translateBy(x: f.position.x, y: f.feet.y)
        c.rotate(by: .degrees(f.facing < 0 ? -90 : 90))
        c.translateBy(x: 4, y: 0)
        c.fill(DuelRenderer.bodyShape, with: .color(DuelInk.bright[index]))
        c.stroke(DuelRenderer.bodyShape, with: .color(DuelInk.deep[index]), lineWidth: 1)
        c.fill(DuelRenderer.headCircle, with: .color(DuelInk.chalk))
        c.stroke(DuelRenderer.headCircle, with: .color(DuelInk.deep[index]), lineWidth: 1)
    }

    func playerID(_ s: DuelScene, _ seat: Int) -> PlayerID? {
        guard let f = s.view.fighter(seat: seat), !f.id.rawValue.isEmpty else { return nil }
        return f.id
    }

    /// Draws a symbol upright in `rect` even when the context is turned (lean, roll): the turn is undone about the
    /// rect's centre, so avatars never spin.
    func drawUpright(_ c: inout GraphicsContext, _ symbol: GraphicsContext.ResolvedSymbol, in rect: CGRect) {
        let t = c.transform
        let angle = atan2(Double(t.b), Double(t.a))
        guard abs(angle) > 1e-3 else {
            c.draw(symbol, in: rect)
            return
        }
        var u = c
        u.translateBy(x: rect.midX, y: rect.midY)
        u.rotate(by: .radians(-angle))
        u.draw(symbol, in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
    }

    // MARK: Labels (layer 11, screen points)

    /// Health bars under every figure, my ammo pips and roll ring, rivals' reload arcs and name tags, and the
    /// chevron over my figure for the first seconds of a round. In points so they stay crisp at every zoom. What
    /// sits over a head flips under the health bar when it would reach the top HUD band (`DuelLabelLayout`).
    func drawLabels(_ ctx: inout GraphicsContext, _ s: DuelScene, me: PlayerID) {
        let phase = s.view.phase
        guard phase == .combat || phase == .countdown || phase == .roundOver else { return }
        for (k, f) in s.view.fighters.enumerated() where f.alive && k < s.view.seatList.count {
            let seat = s.view.seatList[k]
            guard s.isVisible(f.position, margin: 30) else { continue }
            let mine = seat == s.mySeat
            let index = PlayerTint.wrappedIndex(palette(seat) ?? seat)
            let barBottom = healthBar(&ctx, s, f, index: index)
            var below = barBottom + DuelLabelLayout.gap
            let headTop = s.toScreen(f.position - Vec2(0, PerkDuel.Tuning.bodyHalf.y + DuelSizes.pipLift))
            if mine {
                let d = max(DuelSizes.pip * s.scale, DuelSizes.pipMinimum)
                let pips = DuelLabelLayout.top(height: d, above: headTop.y, below: below, screen: s.screen, safe: s.safe)
                ammoPips(&ctx, s, f, at: CGPoint(x: headTop.x, y: pips.y + d), index: index)
                if pips.flipped { below = pips.y + d + DuelLabelLayout.gap }
                rollRing(&ctx, s, f, index: index)
                if s.now - roundStart < DuelMotion.chevronTime {
                    let above = pips.flipped ? headTop.y : pips.y - 4
                    let spot = DuelLabelLayout.top(height: 12, above: above, below: below, screen: s.screen, safe: s.safe)
                    chevron(&ctx, s, at: CGPoint(x: headTop.x, y: spot.y + 12), up: spot.flipped, index: index)
                }
            } else {
                if let reload = f.reload {
                    let arc = DuelLabelLayout.top(height: 10, above: headTop.y + 2, below: below, screen: s.screen, safe: s.safe)
                    reloadArc(&ctx, at: CGPoint(x: headTop.x, y: arc.y + 8), progress: reload, index: index)
                    if arc.flipped { below = arc.y + 10 + DuelLabelLayout.gap }
                }
                if !f.id.rawValue.isEmpty, let tag = ctx.resolveSymbol(id: DuelSymbol.name(f.id)) {
                    let h = Double(tag.size.height)
                    let spot = DuelLabelLayout.top(height: h, above: headTop.y - 6, below: below, screen: s.screen, safe: s.safe)
                    ctx.draw(tag, at: CGPoint(x: headTop.x, y: spot.y), anchor: .top)
                }
            }
        }
    }

    /// Draws the health bar under the feet and returns its bottom edge (screen y).
    @discardableResult
    func healthBar(_ ctx: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, index: Int) -> Double {
        let size = DuelSizes.healthBarSize(scale: s.scale)
        let centre = s.toScreen(f.feet + Vec2(0, DuelSizes.healthBarGap + DuelSizes.healthBar.y / 2))
        let rect = CGRect(x: centre.x - size.x / 2, y: centre.y - size.y / 2, width: size.x, height: size.y)
        let frac = f.maxHP > 0 ? min(max(Double(f.hp) / Double(f.maxHP), 0), 1) : 0
        let r = size.y / 2
        ctx.fill(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: r + 1), with: .color(DuelInk.chalk))
        ctx.fill(Path(roundedRect: rect, cornerRadius: r), with: .color(DuelInk.ink.opacity(0.14)))
        if frac > 0 {
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: rect.width * frac, height: rect.height), cornerRadius: r),
                     with: .color(DuelInk.deep[index]))
        }
        let notches = DuelSizes.healthNotches(maxHP: f.maxHP)
        if notches > 0 {
            var lines = Path()
            for n in 1...notches {
                let x = rect.minX + rect.width * Double(n * 25) / Double(max(f.maxHP, 1))
                lines.move(to: CGPoint(x: x, y: rect.minY))
                lines.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            ctx.stroke(lines, with: .color(DuelInk.chalk.opacity(0.85)), lineWidth: 1)
        }
        ctx.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: r + 1), with: .color(DuelInk.ink.opacity(0.35)),
                   lineWidth: 0.75)
        return Double(rect.maxY) + 1
    }

    /// My peas as a row of pips over my head; while reloading they refill left to right. Above eight: a short
    /// bar with the number.
    func ammoPips(_ ctx: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, at top: CGPoint, index: Int) {
        let d = max(DuelSizes.pip * s.scale, DuelSizes.pipMinimum)
        let gap = max(DuelSizes.pipGap * s.scale, 1.5)
        let count = f.magazine
        let filled = f.reload.map { Int(($0 * Double(count)).rounded(.down)) } ?? f.ammo
        let y = top.y - d / 2
        if count > DuelSizes.maxPips {
            let width = 6 * (d + gap)
            let bar = CGRect(x: top.x - width / 2 - 6, y: y - d / 2, width: width, height: d)
            ctx.fill(Path(roundedRect: bar.insetBy(dx: -1, dy: -1), cornerRadius: d / 2 + 1), with: .color(DuelInk.chalk))
            let share = count > 0 ? Double(filled) / Double(count) : 0
            ctx.fill(Path(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: bar.width * share, height: bar.height), cornerRadius: d / 2),
                     with: .color(DuelInk.bright[index]))
            ctx.stroke(Path(roundedRect: bar, cornerRadius: d / 2), with: .color(DuelInk.deep[index]), lineWidth: 1)
            let n = min(max(filled, DuelRenderer.countRange.lowerBound), DuelRenderer.countRange.upperBound - 1)
            if filled >= DuelRenderer.countRange.lowerBound, let label = ctx.resolveSymbol(id: DuelSymbol.count(n)) {
                ctx.draw(label, at: CGPoint(x: bar.maxX + 3, y: bar.midY), anchor: .leading)
            }
            return
        }
        let total = Double(count) * d + Double(max(count - 1, 0)) * gap
        var x = top.x - total / 2
        for k in 0..<count {
            let pip = CGRect(x: x, y: y - d / 2, width: d, height: d)
            if k < filled {
                ctx.fill(Path(ellipseIn: pip.insetBy(dx: -0.75, dy: -0.75)), with: .color(DuelInk.chalk))
                ctx.fill(Path(ellipseIn: pip), with: .color(DuelInk.bright[index]))
                ctx.stroke(Path(ellipseIn: pip), with: .color(DuelInk.deep[index]), lineWidth: 0.9)
            } else {
                ctx.fill(Path(ellipseIn: pip), with: .color(DuelInk.chalk.opacity(0.7)))
                ctx.stroke(Path(ellipseIn: pip), with: .color(DuelInk.ink.opacity(0.35)), lineWidth: 0.8)
            }
            x += d + gap
        }
    }

    /// A rival's reload: a small arc filling round above the head.
    func reloadArc(_ ctx: inout GraphicsContext, at top: CGPoint, progress: Double, index: Int) {
        let c = CGPoint(x: top.x, y: top.y - 3)
        var track = Path()
        track.addArc(center: c, radius: 4, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
        ctx.stroke(track, with: .color(DuelInk.chalk.opacity(0.9)), lineWidth: 2.6)
        var arc = Path()
        arc.addArc(center: c, radius: 4, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(max(progress, 0), 1)),
                   clockwise: false)
        ctx.stroke(arc, with: .color(DuelInk.deep[index]), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    /// My roll's cooldown: a thin arc round my feet that closes when a roll is ready again.
    func rollRing(_ ctx: inout GraphicsContext, _ s: DuelScene, _ f: PerkDuel.FighterView, index: Int) {
        guard let wait = f.dodgeWait, wait > 0 else { return }
        let c = s.toScreen(f.feet)
        let rx = max(13 * s.scale, 10), ry = rx * 0.3
        var arc = Path()
        arc.addArc(center: .zero, radius: 1, startAngle: .degrees(90), endAngle: .degrees(90 + 360 * (1 - min(wait, 1))), clockwise: false)
        let shape = arc.applying(CGAffineTransform(scaleX: rx, y: ry).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
        ctx.stroke(shape, with: .color(DuelInk.chalk.opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        ctx.stroke(shape, with: .color(DuelInk.deep[index]), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    /// "This one is you": a chevron over my figure at the start of a round, bobbing gently; under it, pointing up,
    /// when the figure is too near the top HUD band. `bottom` is the bottom of its 12 pt tall slot.
    func chevron(_ ctx: inout GraphicsContext, _ s: DuelScene, at bottom: CGPoint, up: Bool, index: Int) {
        let age = s.now - roundStart
        let fade = min(1, (DuelMotion.chevronTime - age) / 0.4)
        let bob = s.reduceMotion ? 0 : sin(age * 5) * 2
        let mid = bottom.y - 6 + bob * (up ? -1 : 1)
        let tip = up ? -3.5 : 3.5
        var p = Path()
        p.move(to: CGPoint(x: bottom.x - 7, y: mid - tip))
        p.addLine(to: CGPoint(x: bottom.x, y: mid + tip))
        p.addLine(to: CGPoint(x: bottom.x + 7, y: mid - tip))
        var c = ctx
        c.opacity *= max(fade, 0)
        c.stroke(p, with: .color(DuelInk.chalk), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        c.stroke(p, with: .color(DuelInk.deep[index]), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }
}
#endif
