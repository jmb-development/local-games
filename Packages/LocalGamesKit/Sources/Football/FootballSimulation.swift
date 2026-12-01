import Foundation
import GameCore
import RealtimeKit

/// Applying actions and stepping the match (host only).
enum FootballSimulation {
    typealias State = Football.State
    typealias F = Football

    /// The computer-run figurines (and the computer's off-ball runs) think this often, in real steps.
    static let aiThinkSteps = 3
    /// Skill of the computer-run figurines (the in-match helpers, not lobby computer players).
    static let helperSkill: Double = 0.5

    // MARK: Actions

    static func apply(_ action: F.Action, controller c: Int, to s: inout State) throws -> [GameEffect] {
        let me = s.controllers[c]
        switch action {
        case let .input(x, y, seq, buttons):
            guard x.isFinite, y.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0 else { throw GameError("Those controls arrived scrambled") }
            if let b = buttons {
                guard b.pass >= 0, b.tackle >= 0, b.swap >= 0, b.shots >= 0, b.lobs >= 0, b.slides >= 0,
                      b.u?.isFinite ?? true, b.v?.isFinite ?? true else {
                    throw GameError("Those controls arrived scrambled")
                }
            }
            if F.isStale(seq: seq, last: me.lastSeq) { return [] }
            s.controllers[c].stick = F.clampedStick(x, y)
            s.controllers[c].inputAge = 0
            if seq != 0 { s.controllers[c].lastSeq = seq }
            guard let buttons else { return [] }
            return applyButtons(buttons, controller: c, to: &s)

        case let .aim(u, v), let .shoot(u, v):
            guard u.isFinite, v.isFinite else { throw GameError("That aim didn't make sense") }
            // A late aim (the shot already went, or the ball was lost) is quietly ignored.
            guard s.phase == .play, var aim = s.aim, aim.player == me.id else { return [] }
            aim.u = min(max(u, -F.maxAim), F.maxAim)
            aim.v = min(max(v, -F.maxAim), F.maxAim)
            s.aim = aim
            if case .shoot = action { return release(&s) }
            return []

        case .switchPlayer:
            guard let f = me.figure else { return [] }
            let mate = F.teammate(of: f)
            if s.controllers.contains(where: { $0.isPresent && $0.figure == mate }) {
                throw GameError("Your teammate is playing that one")
            }
            // With the ball (perhaps it arrived a moment ago) the switch is quietly ignored: pass instead.
            guard s.ball.owner != f, s.phase == .play || s.phase == .countdown else { return [] }
            s.controllers[c].figure = mate
            s.figures[f].aiStick = s.controllers[c].stick
            return []

        case .pass, .lob:
            guard s.phase == .play, let f = me.figure, s.ball.owner == f, s.aim?.figure != f else { return [] }
            pass(&s, from: f, kicker: me.id, stick: me.stick, lofted: action == .lob)
            return []

        case .shootStart:
            guard s.phase == .play, let f = me.figure, s.ball.owner == f, s.aim == nil else { return [] }
            var aim = F.Aim(figure: f, player: me.id, startFacing: s.figures[f].facing)
            if s.slowLeft == 0, s.slowGap == 0, me.slowCooldown <= 0 {
                aim.slowmo = true
                s.slowLeft = F.slowSteps
                s.controllers[c].slowCooldown = F.slowCooldownSteps
            }
            s.aim = aim
            return []

        case .tackle, .slide:
            guard s.phase == .play, let f = me.figure else { return [] }
            return startLunge(&s, figure: f, stick: me.stick, assist: true, slide: action == .slide)
        }
    }

    /// The heading from `f` to an opposing carrier within `tackleAssistRange` and `tackleAssistAngle` of `aim`
    /// (leading them a little), or nil.
    static func tackleTarget(_ s: State, figure f: Int, aim: Double, slide: Bool = false) -> Double? {
        guard let owner = s.ball.owner, F.team(ofFigure: owner) != F.team(ofFigure: f) else { return nil }
        let carrier = s.figures[owner]
        return FootballPhysics.assistedLunge(from: s.figures[f].position, aim: aim, carrier: carrier.position,
                                             carrierVelocity: carrier.velocity, slide: slide)
    }

    /// Acts on the press counts that rose since the last input (each button at most once per input), then
    /// follows the Shoot hold: the aim while it is held, the shot when it is let go. A count that went down (a
    /// restarted phone) is taken as is without acting. Presses that don't apply right now are used up quietly.
    static func applyButtons(_ b: F.Buttons, controller c: Int, to s: inout State) -> [GameEffect] {
        let old = s.controllers[c].presses
        s.controllers[c].presses = b
        guard let old else {
            // The first counts from this phone. A single press is a lost first packet: act on it. More than that
            // is a phone carrying counts over from an earlier match (a rematch): take them without acting.
            guard b.total <= 1 else { return [] }
            return applyRises(b, since: F.Buttons(), controller: c, to: &s)
        }
        return applyRises(b, since: old, controller: c, to: &s)
    }

    private static func applyRises(_ b: F.Buttons, since old: F.Buttons, controller c: Int,
                                   to s: inout State) -> [GameEffect] {
        var effects: [GameEffect] = []
        func run(_ action: F.Action) {
            if let more = try? apply(action, controller: c, to: &s) { effects += more }
        }
        if b.swap > old.swap { run(.switchPlayer) }
        if b.tackle > old.tackle { run(.tackle) }
        if b.slides > old.slides { run(.slide) }
        if b.pass > old.pass { run(.pass) }
        if b.lobs > old.lobs { run(.lob) }
        let u = b.u ?? FootballAimPad.start.x, v = b.v ?? FootballAimPad.start.y
        if b.shots > old.shots {
            run(.shootStart)
            if b.isHeld {
                run(.aim(u: u, v: v))
            } else {
                run(.shoot(u: u, v: v))   // pressed and let go between two inputs: a quick shot
            }
        } else if b.shots == old.shots, s.aim?.player == s.controllers[c].id {
            if b.isHeld {
                if b.u != nil || b.v != nil { run(.aim(u: u, v: v)) }
            } else if old.isHeld {
                run(.shoot(u: u, v: v))
            }
        }
        return effects
    }

    /// Starts a tackle for `f` (toward the stick when held, else where it faces): a standing tackle's short
    /// step-in, or with `slide` a long slide along the board. Ignored when busy. With `assist`, a tackle aimed
    /// roughly at a nearby opposing carrier goes straight at them, and a standing one aimed roughly at a struck
    /// shot coming this way dives across its path; `dive` (the computer) dives at such a shot whichever way it
    /// was aimed.
    static func startLunge(_ s: inout State, figure f: Int, stick: Vec2, assist: Bool = false,
                           dive: Bool = false, slide: Bool = false) -> [GameEffect] {
        let fig = s.figures[f]
        guard s.ball.owner != f, !fig.isBusy, fig.tackleCooldown <= 0 else { return [] }
        if stick.length > FootballPhysics.steerThreshold { s.figures[f].facing = stick.angle }
        var diving = false
        if assist, let target = tackleTarget(s, figure: f, aim: s.figures[f].facing, slide: slide) {
            s.figures[f].facing = target
        } else if !slide, assist || dive, s.ball.owner == nil, s.ball.isShot,
                  let heading = FootballPhysics.assistedDive(from: fig.position, aim: dive ? nil : s.figures[f].facing,
                                                             ball: s.ball.position, z: s.ball.z,
                                                             velocity: s.ball.velocity) {
            s.figures[f].facing = heading
            diving = true
        }
        let sliding = slide && !diving
        s.figures[f].lunge = sliding ? F.slideSeconds : F.lungeSeconds
        s.figures[f].diving = diving
        s.figures[f].sliding = sliding
        s.figures[f].lungeWon = false
        s.figures[f].velocity = Vec2(angle: s.figures[f].facing) * FootballPhysics.lungeSpeed(sliding: sliding)
        return []
    }

    // MARK: Kicks

    /// Passes from `f` to its teammate (aiming a little ahead of them) when the stick is at rest or the teammate
    /// is within the cone of where it points, else into space that way. A pass runs along the ground, struck firmly
    /// enough to still be rolling at `passArriveSpeed` when it gets there; `lofted` sends it through the air
    /// instead, dropping just short of the teammate. Whoever chooses: nothing is chipped for you. Control follows
    /// the ball to a computer-run teammate.
    static func pass(_ s: inout State, from f: Int, kicker: PlayerID?, stick: Vec2, lofted: Bool = false) {
        let fig = s.figures[f]
        let mate = F.teammate(of: f)
        var facing = fig.facing
        let steering = stick.length > F.passAimStick
        if steering { facing = stick.angle }
        let from = s.ball.position
        let mateFig = s.figures[mate]
        // Lead the teammate by where they will be when the ball arrives (roughly).
        let rough = mateFig.position.distance(to: from)
        let leadTime = lofted ? FootballPhysics.lobFlightTime(distance: rough) : min(0.6, rough / 600 + 0.15)
        let lead = FootballPhysics.clampedToBoard(mateFig.position + mateFig.velocity * leadTime, margin: 20)
        let toMate = lead - from
        let dir: Vec2
        let distance: Double
        var target: Int? = nil
        if toMate.length > 1,
           !steering || abs(AngleMath.shortestDifference(from: facing, to: toMate.angle)) < F.passCone {
            dir = toMate.normalized
            distance = toMate.length
            target = mate
        } else {
            dir = Vec2(angle: facing)
            distance = F.blindPassDistance
        }
        if let kicker, let c = s.controllers.firstIndex(where: { $0.id == kicker }) { s.controllers[c].passes += 1 }
        let kick = lofted ? FootballPhysics.lobVelocity(distance: distance) : (FootballPhysics.passSpeed(distance: distance), 0)
        release(&s, figure: f, velocity: dir * kick.0, vz: kick.1, kicker: kicker, shot: false)
        s.ball.passTarget = target
        s.figures[f].facing = dir.angle
        // Control follows the pass to a computer-run teammate.
        if let c = s.controllers.firstIndex(where: { $0.isPresent && $0.figure == f }),
           !s.controllers.contains(where: { $0.isPresent && $0.figure == mate }) {
            s.controllers[c].figure = mate
            s.figures[f].aiStick = .zero
        }
    }

    /// True when an opponent of `team` stands across a ground pass from `from` along `dir` for `distance`
    /// (close enough to the line to take it, past the passer's feet and short of the target).
    static func laneBlocked(_ s: State, from: Vec2, dir: Vec2, distance: Double, team: Int) -> Bool {
        FootballPhysics.laneBlocked(opponents: F.figures(ofTeam: 1 - team).map { s.figures[$0].position },
                                    from: from, dir: dir, distance: distance)
    }

    /// Fires the charged shot (`s.aim`) and ends the slow motion.
    static func release(_ s: inout State) -> [GameEffect] {
        guard let aim = s.aim else { return [] }
        s.aim = nil
        endSlowmo(&s, aim: aim)
        guard s.ball.owner == aim.figure else { return [] }
        shoot(&s, figure: aim.figure, u: aim.u, v: aim.v, power: F.power(holdSteps: aim.hold),
              startFacing: aim.startFacing, kicker: aim.player)
        guard let kicker = aim.player, s.ball.owner == nil else { return [] }
        return [.haptic(.medium, players: [kicker])]
    }

    static func endSlowmo(_ s: inout State, aim: F.Aim) {
        if aim.slowmo {
            s.slowLeft = 0
            s.slowGap = F.slowGapSteps
        }
    }

    /// Drops a charge in progress (the ball was lost or the shooter left).
    static func cancelAim(_ s: inout State) {
        guard let aim = s.aim else { return }
        s.aim = nil
        endSlowmo(&s, aim: aim)
    }

    /// The ball's target for an aim (`u` to the shooter's right, 1 = the post; `v` up, -1 = along the board,
    /// 1 = under the bar) at the goal `team` attacks: a point on the goal line and the height of the ball's bottom
    /// there.
    static func shotTarget(team: Int, u: Double, v: Double) -> (point: Vec2, z: Double) {
        let sign = F.attackSign(team: team)
        // Facing +x, the shooter's right is +y (world y points toward the camera, angles turn clockwise).
        let y = u * FootballPhysics.mouthHalfWidth * sign
        let z = (v + 1) / 2 * FootballPhysics.mouthTop
        return (Vec2(sign * F.halfLength, y), max(0, z))
    }

    /// Strikes a shot from `f` toward the aimed spot. Facing away from the shot line and full power make it
    /// wilder (seeded, so the same on every replay).
    static func shoot(_ s: inout State, figure f: Int, u: Double, v: Double, power: Double, startFacing: Double,
                      kicker: PlayerID?) {
        let team = F.team(ofFigure: f)
        let target = shotTarget(team: team, u: u, v: v)
        let from = s.ball.position
        var line = target.point - from
        guard line.length > 1 else { return }
        let deviation = abs(AngleMath.shortestDifference(from: startFacing, to: line.angle))
        let spread = 0.03 + max(0, deviation - F.freeShotAngle) * 0.45 + max(0, power - 0.8) * 0.35
            + max(0, line.length - F.cleanShotDistance) * 0.0006
        var rng = s.rng
        let e1 = Double.random(in: -1...1, using: &rng) * spread
        let e2 = Double.random(in: -1...1, using: &rng) * spread
        s.rng = rng
        line = line.rotated(by: e1)
        let zTarget = max(0, target.z + e2 * 45)
        let speed = F.shotBaseSpeed + F.shotPowerSpeed * min(max(power, 0), 1)
        let t = line.length / speed
        let vz = zTarget < 4 ? 0 : (zTarget + 0.5 * F.gravity * t * t) / max(t, 0.05)
        release(&s, figure: f, velocity: line.normalized * speed, vz: min(vz, 600), kicker: kicker, shot: true)
        s.figures[f].facing = line.angle
        if let kicker, let c = s.controllers.firstIndex(where: { $0.id == kicker }) { s.controllers[c].shots += 1 }
    }

    /// Lets the ball go from `f` with this velocity.
    static func release(_ s: inout State, figure f: Int, velocity: Vec2, vz: Double, kicker: PlayerID?, shot: Bool) {
        s.ball.owner = nil
        s.ball.z = 0
        s.ball.velocity = velocity
        s.ball.vz = vz
        s.ball.noGrabFigure = f
        s.ball.noGrabLeft = 0.25
        s.ball.lastKicker = kicker
        s.ball.lastKickTeam = F.team(ofFigure: f)
        s.ball.isShot = shot
        s.ball.passTarget = nil
        if shot { s.ball.shotRoll = Double.random(in: 0..<1, using: &s.rng) }
    }

    // MARK: Kickoff

    /// Lines everyone up for `team` to kick off: its front figurine on the ball just inside its own half, the
    /// other team in its own half. A lone controller on the kicking team takes the kicker.
    static func setUpKickoff(_ s: inout State, team: Int) {
        s.kickoffTeam = team
        s.aim = nil
        s.slowLeft = 0
        s.slowGap = 0
        s.timeScale = 1
        for t in 0...1 {
            let own = -F.attackSign(team: t)   // the side of the board this team defends
            let figs = F.figures(ofTeam: t)
            let controlled = figs.filter { f in s.controllers.contains { $0.isPresent && $0.figure == f } }
            // The front spot goes to a controlled figurine (so the lone player kicks off or presses).
            let front = controlled.first ?? figs[0]
            let back = F.teammate(of: front)
            let frontSpot = t == team ? Vec2(own * 22, 0) : Vec2(own * 120, 0)
            let backSpot = t == team ? Vec2(own * 150, t == 0 ? -110 : 110) : Vec2(own * 270, t == 0 ? 80 : -80)
            for (f, spot) in [(front, frontSpot), (back, backSpot)] {
                var fig = F.Figure(position: spot, facing: F.attackSign(team: t) > 0 ? 0 : .pi)
                fig.aiStick = .zero
                s.figures[f] = fig
            }
            if t == team {
                s.ball = F.Ball()
                s.ball.owner = front
                s.carried = 0
                s.ball.position = FootballPhysics.dribbleSpot(position: frontSpot, facing: s.figures[front].facing)
            }
        }
    }

    // MARK: Stepping

    static func step(_ s: inout State, effects: inout [GameEffect]) {
        for i in s.controllers.indices { ageInput(&s.controllers[i]) }
        switch s.phase {
        case .countdown:
            s.phaseSteps -= 1
            if s.phaseSteps <= 0 { s.phase = .play }
        case .goal:
            s.phaseSteps -= 1
            settleBallInNet(&s)
            if s.phaseSteps <= 0 {
                if s.decided {
                    s.phase = .finished
                } else {
                    s.phase = .countdown
                    s.phaseSteps = F.countdownSteps
                    setUpKickoff(&s, team: 1 - (s.lastGoal?.team ?? 0))
                }
            }
        case .fullTime:
            s.phaseSteps -= 1
            if s.phaseSteps <= 0 { s.phase = .finished }
        case .play:
            playStep(&s, effects: &effects)
        case .finished:
            break
        }
    }

    static func ageInput(_ c: inout F.Controller) {
        c.inputAge += 1
        if c.inputAge > F.inputTimeoutSteps { c.stick = .zero }
        if c.slowCooldown > 0 { c.slowCooldown -= 1 }
    }

    /// The ball rolls to a stop inside the goal during the goal card.
    static func settleBallInNet(_ s: inout State) {
        let sign: Double = s.ball.position.x > 0 ? 1 : -1
        let back = F.halfLength + F.netDepth - F.ballRadius - 2
        s.ball.velocity *= 0.85
        s.ball.vz = 0
        s.ball.z = max(0, s.ball.z - 3)
        s.ball.position.x = min(max(abs(s.ball.position.x) + s.ball.velocity.length * F.dt * 0.3, F.halfLength + 10), back) * sign
    }

    /// One real step of play: inputs, the slow-motion clock, the computer's figurines, movement, tackles, the
    /// ball, goals and the match clock.
    static func playStep(_ s: inout State, effects: inout [GameEffect]) {
        if s.slowGap > 0 { s.slowGap -= 1 }

        // The charge: hold time, the slow-motion window, and the automatic release.
        if var aim = s.aim {
            aim.hold += 1
            if aim.slowmo {
                s.slowLeft -= 1
                if s.slowLeft <= 0 {
                    aim.slowmo = false
                    s.slowLeft = 0
                    s.slowGap = F.slowGapSteps
                }
            }
            s.aim = aim
            if s.ball.owner != aim.figure {
                cancelAim(&s)
            } else if aim.hold >= F.maxHoldSteps {
                effects += release(&s)
            }
        }
        let target = s.aim?.slowmo == true ? F.slowScale : 1
        s.timeScale = target < s.timeScale ? max(target, s.timeScale - 0.25) : min(target, s.timeScale + 0.1)
        let h = F.dt * s.timeScale

        // The computer runs every figurine nobody controls (in a calm Learn match they stand still).
        s.aiClock += 1
        let pitch = FootballBrain.Pitch(state: s)
        let calm = F.isCalm(s)
        for f in 0..<4 where controller(of: f, in: s) == nil {
            guard !calm else {
                s.figures[f].aiStick = .zero
                continue
            }
            guard (s.aiClock + f) % aiThinkSteps == 0 else { continue }
            var rng = s.rng
            let intent = FootballBrain.think(pitch, me: f, skill: helperSkill, rng: &rng)
            s.rng = rng
            s.figures[f].aiStick = intent.stick
            if intent.tackle {
                effects += startLunge(&s, figure: f, stick: intent.stick, dive: intent.dive, slide: intent.slide)
            }
            if s.ball.owner == f {
                if intent.pass {
                    pass(&s, from: f, kicker: nil, stick: intent.stick, lofted: intent.lob)
                } else if let shot = intent.shot {
                    shoot(&s, figure: f, u: shot.u, v: shot.v, power: 0.75, startFacing: s.figures[f].facing,
                          kicker: nil)
                }
            }
        }

        moveFigures(&s, h: h)
        tackles(&s, effects: &effects)
        moveBall(&s, h: h, effects: &effects)
        guard s.phase == .play, !F.isCalm(s) else { return }
        clock(&s, h: h, effects: &effects)
    }

    /// Index of the present controller driving figurine `f`.
    static func controller(of f: Int, in s: State) -> Int? {
        s.controllers.firstIndex { $0.isPresent && $0.figure == f }
    }

    static func moveFigures(_ s: inout State, h: Double) {
        for f in 0..<4 {
            var fig = s.figures[f]
            let stick = controller(of: f, in: s).map { s.controllers[$0].stick } ?? fig.aiStick
            let carrying = s.ball.owner == f
            var sprinting = false
            if fig.lunge > 0 {
                fig.velocity = Vec2(angle: fig.facing) * FootballPhysics.lungeSpeed(sliding: fig.sliding)
                fig.position += fig.velocity * h
                FootballPhysics.keepOnBoard(&fig.position, &fig.velocity)
                fig.lunge -= h
                if fig.lunge <= 0 {
                    fig.lunge = 0
                    fig.velocity *= 0.3
                    fig.tackleCooldown = F.tackleCooldownSeconds
                    if fig.sliding {
                        // Down on the board: a short get-up after a won slide, a long one after a miss.
                        fig.stun = fig.lungeWon ? F.slideGetUpSeconds : F.slideMissSeconds
                    } else if !fig.lungeWon {
                        fig.stun = F.whiffStunSeconds
                    }
                    // A diver that hasn't touched the ball stays down across the shot's path while dizzy (the
                    // dive aims a little ahead of the lunge, so the ball can still arrive and hit it).
                    if fig.lungeWon { fig.diving = false }
                }
            } else if fig.stun > 0 || s.aim?.figure == f {
                // Dizzy, or planted while charging a shot (turning to face the aim).
                FootballPhysics.move(position: &fig.position, velocity: &fig.velocity, stick: .zero,
                                     carrying: carrying, h: h)
                fig.velocity *= exp(-6 * h)
                if fig.stun > 0 {
                    fig.stun = max(0, fig.stun - h)
                    if fig.stun == 0 { fig.diving = false; fig.sliding = false }
                }
                if let aim = s.aim, aim.figure == f {
                    let t = shotTarget(team: F.team(ofFigure: f), u: aim.u, v: aim.v).point
                    fig.facing = AngleMath.rotate(fig.facing, toward: (t - fig.position).angle, maxDelta: 4 * h)
                }
            } else {
                sprinting = FootballPhysics.isSprinting(stick: stick, stamina: fig.stamina, winded: fig.winded)
                fig.facing = FootballPhysics.turn(fig.facing, toward: stick, h: h)
                FootballPhysics.move(position: &fig.position, velocity: &fig.velocity, stick: stick,
                                     carrying: carrying, h: h, sprint: sprinting)
            }
            FootballPhysics.updateStamina(&fig.stamina, winded: &fig.winded, sprinting: sprinting,
                                          resting: stick.length < FootballPhysics.steerThreshold, h: h)
            if fig.tackleCooldown > 0 { fig.tackleCooldown = max(0, fig.tackleCooldown - h) }
            s.figures[f] = fig
        }
        separate(&s)
    }

    /// Figurines don't overlap: each overlapping pair is pushed apart equally.
    static func separate(_ s: inout State) {
        let minDist = 2 * F.figureRadius
        for a in 0..<4 {
            for b in (a + 1)..<4 {
                let d = s.figures[b].position - s.figures[a].position
                let len = d.length
                guard len < minDist else { continue }
                let n = len > 0.001 ? d / len : Vec2(1, 0)
                let push = (minDist - len) / 2
                var fa = s.figures[a], fb = s.figures[b]
                fa.position -= n * push
                fb.position += n * push
                FootballPhysics.keepOnBoard(&fa.position, &fa.velocity)
                FootballPhysics.keepOnBoard(&fb.position, &fb.velocity)
                s.figures[a] = fa
                s.figures[b] = fb
            }
        }
    }

    /// A lunging figurine that reaches an opposing carrier knocks the ball loose (it pops forward, so the tackler
    /// usually collects it); one that reaches a loose ball pokes it.
    static func tackles(_ s: inout State, effects: inout [GameEffect]) {
        for f in 0..<4 where s.figures[f].lunge > 0 && !s.figures[f].lungeWon {
            let fig = s.figures[f]
            let dir = Vec2(angle: fig.facing)
            if let owner = s.ball.owner, owner != f, F.team(ofFigure: owner) != F.team(ofFigure: f) {
                let reach = fig.sliding ? F.slideReach : F.tackleReach
                guard s.figures[owner].position.distance(to: fig.position) < reach else { continue }
                if s.aim?.figure == owner { cancelAim(&s) }
                s.ball.owner = nil
                s.ball.velocity = dir * 170 + s.figures[owner].velocity * 0.3
                s.ball.vz = 0
                s.ball.z = 0
                s.ball.noGrabFigure = owner
                s.ball.noGrabLeft = 0.35
                s.ball.isShot = false
                s.ball.passTarget = nil
                s.figures[owner].stun = fig.sliding ? F.slidTackledStunSeconds : F.tackledStunSeconds
                s.figures[owner].velocity *= 0.3
                s.figures[f].lungeWon = true
                let tackler = controller(of: f, in: s).map { s.controllers[$0].id }
                let victim = controller(of: owner, in: s).map { s.controllers[$0].id }
                if let c = controller(of: f, in: s) { s.controllers[c].tackles += 1 }
                if let tackler { effects.append(.haptic(.medium, players: [tackler])) }
                if let victim { effects.append(.haptic(.heavy, players: [victim])) }
            } else if s.ball.owner == nil, !s.ball.isShot, s.ball.z < F.grabHeight,
                      s.ball.position.distance(to: fig.position) < F.grabDistance {
                s.ball.velocity = dir * 260
                s.ball.isShot = false
                s.ball.passTarget = nil
                s.ball.noGrabFigure = f
                s.ball.noGrabLeft = 0.12
                s.figures[f].lungeWon = true
            }
        }
    }

    static func moveBall(_ s: inout State, h: Double, effects: inout [GameEffect]) {
        if s.ball.noGrabLeft > 0 {
            s.ball.noGrabLeft = max(0, s.ball.noGrabLeft - h)
            if s.ball.noGrabLeft == 0 { s.ball.noGrabFigure = nil }
        }
        if let owner = s.ball.owner {
            s.carried += h
            let fig = s.figures[owner]
            s.ball.position = FootballPhysics.dribbleSpot(position: fig.position, facing: fig.facing)
            s.ball.velocity = fig.velocity
            s.ball.z = 0
            s.ball.vz = 0
            return
        }
        var p = s.ball.position, z = s.ball.z, v = s.ball.velocity, vz = s.ball.vz
        let event = FootballPhysics.moveBall(position: &p, z: &z, velocity: &v, vz: &vz, h: h)
        s.ball.position = p
        s.ball.z = z
        s.ball.velocity = v
        s.ball.vz = vz
        if s.ball.isShot && v.length < F.blockSpeed { s.ball.isShot = false }
        if case let .goal(side) = event {
            scored(&s, side: side, effects: &effects)
            return
        }
        pickUp(&s, effects: &effects)
        // A pass that has died on the board without being taken is nobody's any more.
        if s.ball.owner == nil, s.ball.passTarget != nil, s.ball.z <= 0, s.ball.vz <= 0,
           s.ball.velocity.length < F.passExpirySpeed {
            s.ball.passTarget = nil
        }
    }

    /// The nearest free figurine within reach of a low loose ball takes it. A struck shot is stopped instead:
    /// by a standing figurine's body up to `bodyBlockHeight` (a block), or by a diving one a little further out
    /// and up to `diveReachHeight` (a save, which also spares the diver the dizziness of a missed tackle).
    static func pickUp(_ s: inout State, effects: inout [GameEffect]) {
        guard s.ball.owner == nil else { return }
        let shot = s.ball.isShot
        guard s.ball.z < (shot ? F.diveReachHeight : max(F.grabHeight, F.receiveHeight)) else { return }
        let fastPass = s.ball.passTarget != nil && s.ball.velocity.length > F.fastPassSpeed
        var best: (f: Int, d: Double)?
        for f in 0..<4 {
            let fig = s.figures[f]
            // A downed diver (or slider) still gets in the way of a shot.
            guard fig.stun <= 0 || (shot && (fig.diving || fig.sliding)),
                  !(s.ball.noGrabFigure == f && s.ball.noGrabLeft > 0) else { continue }
            let lunging = fig.lunge > 0 || fig.diving
            let receiver = !shot && s.ball.passTarget == f
            var height = shot ? (lunging ? F.diveReachHeight : F.bodyBlockHeight) : F.grabHeight
            var reach = F.grabDistance + (shot && lunging ? F.diveReachExtra : 0)
            if fig.sliding {
                height = F.grabHeight   // a slider on the board only stops low balls
            } else if receiver {
                height = F.receiveHeight
                reach += F.receiveExtra
            } else if fastPass {
                reach = F.cutOutDistance
            }
            let d = fig.position.distance(to: s.ball.position)
            guard s.ball.z < height, d < reach else { continue }
            if best == nil || d < best!.d { best = (f, d) }
        }
        guard let (f, d) = best else { return }
        if shot {
            block(&s, by: f, distance: d, effects: &effects)
            return
        }
        gainPossession(&s, figure: f)
    }

    /// A struck shot meets figurine `f`: it bounces off and loses most of its pace (a dive parries it a little
    /// harder and up). Stopping a shot heading for your own goal counts as a save for whoever runs `f`.
    static func block(_ s: inout State, by f: Int, distance d: Double, effects: inout [GameEffect]) {
        let fig = s.figures[f]
        s.ball.passTarget = nil
        let n = d > 0.001 ? (s.ball.position - fig.position) / d : Vec2(angle: fig.facing)
        let team = F.team(ofFigure: f)
        let towardOwnGoal = s.ball.velocity.x * F.attackSign(team: team) < 0
        var v = s.ball.velocity
        if v.dot(n) < 0 { v = v.reflected(normal: n) }
        if fig.lunge > 0 || fig.diving {
            s.ball.velocity = v * 0.35
            s.ball.vz = 120
            s.figures[f].lungeWon = true
            if fig.lunge <= 0 {
                // Saved from the floor: straight back up, no dizziness.
                s.figures[f].stun = 0
                s.figures[f].diving = false
            }
        } else {
            s.ball.velocity = v * 0.4
            s.ball.vz = max(s.ball.vz, 0) * 0.5
        }
        s.ball.isShot = false
        s.ball.noGrabFigure = f
        s.ball.noGrabLeft = 0.15
        guard towardOwnGoal, s.ball.lastKickTeam != team else { return }
        if let c = controller(of: f, in: s) {
            s.controllers[c].saves += 1
            effects.append(.haptic(.medium, players: [s.controllers[c].id]))
        }
        if let kicker = s.ball.lastKicker, s.controllers.contains(where: { $0.id == kicker && $0.isPresent }) {
            effects.append(.haptic(.light, players: [kicker]))
        }
    }

    /// `f` takes the ball. If nobody controls it but its team has a player on the other figurine, that player
    /// switches to it (you always run the figurine with the ball).
    static func gainPossession(_ s: inout State, figure f: Int) {
        s.ball.owner = f
        s.carried = 0
        s.ball.z = 0
        s.ball.vz = 0
        s.ball.isShot = false
        s.ball.passTarget = nil
        s.ball.noGrabFigure = nil
        s.ball.noGrabLeft = 0
        s.ball.lastKicker = controller(of: f, in: s).map { s.controllers[$0].id }
        s.ball.lastKickTeam = F.team(ofFigure: f)
        if s.figures[f].lunge > 0 { s.figures[f].lungeWon = true }
        guard controller(of: f, in: s) == nil, let c = controller(of: F.teammate(of: f), in: s) else { return }
        s.figures[F.teammate(of: f)].aiStick = s.controllers[c].stick
        s.controllers[c].figure = f
    }

    /// A goal at the `side` end (+1 = +x): the team attacking that end scores.
    static func scored(_ s: inout State, side: Int, effects: inout [GameEffect]) {
        let team = side > 0 ? 0 : 1
        let ownGoal = s.ball.lastKickTeam.map { $0 != team } ?? false
        var scorer: PlayerID? = nil
        if !ownGoal, let kicker = s.ball.lastKicker,
           let c = s.controllers.firstIndex(where: { $0.id == kicker }) {
            scorer = kicker
            s.controllers[c].goals += 1
        }
        s.scores[team] += 1
        s.lastGoal = F.GoalInfo(team: team, scorer: scorer, ownGoal: ownGoal)
        s.decided = !F.isCalm(s) && (s.scores[team] >= F.goalsToWin || s.overtime)
        cancelAim(&s)
        s.ball.owner = nil
        s.timeScale = 1
        s.phase = .goal
        s.phaseSteps = F.goalCardSteps
        let present = s.controllers.filter(\.isPresent)
        let winners = present.filter { $0.team == team }.map(\.id)
        let losers = present.filter { $0.team != team }.map(\.id)
        if !winners.isEmpty { effects.append(.haptic(.success, players: winners)) }
        if !losers.isEmpty { effects.append(.haptic(.warning, players: losers)) }
    }

    /// The match clock: full time when regular time runs out with a leader; golden-goal extra time when level;
    /// a draw when extra time runs out too.
    static func clock(_ s: inout State, h: Double, effects: inout [GameEffect]) {
        s.played += h
        guard F.timeLeft(s) <= 0 else { return }
        if s.scores[0] == s.scores[1] && !s.overtime {
            s.overtime = true
            effects.append(.announce("Level. Next goal wins"))
            return
        }
        cancelAim(&s)
        s.timeScale = 1
        s.phase = .fullTime
        s.phaseSteps = F.fullTimeSteps
        s.decided = true
    }
}
