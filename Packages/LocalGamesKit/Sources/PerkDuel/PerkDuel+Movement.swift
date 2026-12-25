import Foundation
import RealtimeKit

// How a fighter moves: one fixed step, a pure function of the body, the input, the fighter's numbers and the
// room. The host runs it for every fighter and each phone runs the same code to predict its own figure, so the
// same inputs must give the same body, bit for bit.

/// A fighter's moving parts. `pos` is the centre of the 20 x 28 collision box; y grows down.
public struct Body: Codable, Sendable, Equatable {
    public var pos: Vec2 = .zero
    public var vel: Vec2 = .zero
    /// 1 facing right, -1 facing left.
    public var facing = 1
    public var grounded = false
    /// What the body stands on. Worked out again every step, so it may be nil in a body rebuilt from a snapshot.
    public var support: SurfaceRef?
    /// Seconds a ground jump is still allowed after leaving the ground.
    public var coyote = 0.0
    /// Seconds a jump press is remembered.
    public var jumpBuffer = 0.0
    /// True while the body is rising from a jump that letting go of jump can still cut short.
    public var jumpCut = false
    public var airJumpsLeft = 1
    public var airRollUsed = false
    /// Seconds of roll left (0 = not rolling).
    public var rollTime = 0.0
    public var rollDir: Vec2 = .zero
    /// Seconds until the next roll charge comes back.
    public var rollCooldown = 0.0
    public var rollCharges = 1
    public var stun = 0.0
    /// Seconds planks are still ignored after a drop-through.
    public var dropTimer = 0.0
    /// Highest point (smallest feet y) since leaving the ground, for fall height.
    public var peakFeetY = 0.0
    /// Seconds of air-aim hover used since leaving the ground (`Tuning.airAimHoverTime`).
    public var hoverTime = 0.0
    /// Suction Cups: hanging under a ledge; `hangTime` counts up while hanging and is negative while resting.
    public var hanging = false
    public var hangTime = 0.0
    /// Suction Cups: pressed against a wall on this side (1 right, -1 left, 0 none).
    public var onWall = 0
    /// The last jump and roll press counters acted on.
    public var jumpsSeen = 0
    public var dodgesSeen = 0
    /// Goes up on every teleport, so a phone snaps instead of blending.
    public var warp = 0

    public init() {}

    /// A body standing still with its feet at `feet`.
    public init(feet: Vec2, half: Vec2 = PerkDuel.Tuning.bodyHalf) {
        pos = Vec2(feet.x, feet.y - half.y)
        peakFeetY = feet.y
    }

    public var isRolling: Bool { rollTime > 0 }
    /// The bottom centre of the collision box.
    public func feet(half: Vec2 = PerkDuel.Tuning.bodyHalf) -> Vec2 { Vec2(pos.x, pos.y + half.y) }
}

/// `Body` under a name that is safe inside SwiftUI views, where `Body` means the view's own body type.
public typealias DuelBody = Body

/// A fighter's movement numbers for one step, built from its `Stats` and statuses.
public struct MoveParams: Hashable, Sendable {
    public var half = PerkDuel.Tuning.bodyHalf
    public var runSpeed = PerkDuel.Tuning.runSpeed, groundAccel = PerkDuel.Tuning.groundAccel, airAccel = PerkDuel.Tuning.airAccel
    public var friction = PerkDuel.Tuning.groundFriction, gravity = PerkDuel.Tuning.gravity, maxFall = PerkDuel.Tuning.maxFall
    public var jumpSpeed = PerkDuel.Tuning.jumpSpeed, airJumpSpeed = PerkDuel.Tuning.airJumpSpeed, airJumps = PerkDuel.Tuning.airJumps
    public var rollSpeed = PerkDuel.Tuning.rollSpeed, rollTime = PerkDuel.Tuning.rollTime, rollCooldown = PerkDuel.Tuning.rollCooldown, rollCharges = 1
    /// False during the countdown: the stick, jump and roll do nothing.
    public var canMove = true, canRoll = true
    public var wallGrip = false, ceilingGrip = false, glide = false, pogo = false, slipImmune = false, frozen = false
    /// Pop-Up Toaster: a ground roll with the stick up or centred is a launch instead.
    public var popUpRoll = false
    public var seat = 0

    public init() {}
}

public struct MoveEvents: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let jumped = MoveEvents(rawValue: 1), airJumped = MoveEvents(rawValue: 2), landed = MoveEvents(rawValue: 4)
    public static let rollStarted = MoveEvents(rawValue: 8), rollEnded = MoveEvents(rawValue: 16), dropped = MoveEvents(rawValue: 32)
    public static let launched = MoveEvents(rawValue: 64), wallJumped = MoveEvents(rawValue: 128), poppedUp = MoveEvents(rawValue: 256)
    public static let pogoed = MoveEvents(rawValue: 512), hung = MoveEvents(rawValue: 1024)
    /// Ledge assist popped the body up onto a Box top or a plank it was falling just short of.
    public static let ledgeAssisted = MoveEvents(rawValue: 2048)
}

public struct MoveResult: Hashable, Sendable {
    public var events: MoveEvents = []
    /// Downward speed at the moment of landing.
    public var landingSpeed = 0.0
    /// How far below its highest point the body landed.
    public var fallHeight = 0.0
    public var landedOn: SurfaceRef?
    public var landedClasses: TerrainClass = []
    /// The roll that started this step began in the air.
    public var rollWasAirborne = false
    /// While rolling: where the body was before and after this step.
    public var rollPath: [Vec2] = []

    public init() {}
}

public enum Movement {
    typealias T = PerkDuel.Tuning

    /// Sends a body off with `velocity` (a catapult, a knock, a trip): it leaves the ground and whatever it was
    /// hanging from, and the rise is not a jump, so letting go of jump does not cut it short.
    public static func launch(_ body: inout Body, velocity: Vec2) {
        body.vel = Vec2(min(max(velocity.x, -T.maxBodySpeed), T.maxBodySpeed), min(max(velocity.y, -T.maxBodySpeed), T.maxBodySpeed))
        body.grounded = false
        body.support = nil
        body.coyote = 0
        body.jumpCut = false
        body.hanging = false
        body.onWall = 0
    }

    /// Puts a body down with its feet at `feet`, at rest, and counts a teleport.
    public static func place(_ body: inout Body, feet: Vec2, params: MoveParams = MoveParams()) {
        body.pos = Vec2(feet.x, feet.y - params.half.y)
        body.vel = .zero
        body.grounded = false
        body.support = nil
        body.coyote = 0
        body.jumpBuffer = 0
        body.jumpCut = false
        body.airJumpsLeft = params.airJumps
        body.airRollUsed = false
        body.rollTime = 0
        body.rollCooldown = 0
        body.rollCharges = params.rollCharges
        body.stun = 0
        body.dropTimer = 0
        body.peakFeetY = feet.y
        body.hoverTime = 0
        body.hanging = false
        body.hangTime = 0
        body.onWall = 0
        body.warp += 1
    }

    /// The stick snapped to one of eight directions, nil when it is centred.
    static func snapped(_ stick: Vec2) -> Vec2? {
        guard stick.length >= T.stickDirection else { return nil }
        let octant = (stick.angle / (.pi / 4)).rounded()
        return Vec2(angle: octant * .pi / 4)
    }

    private static func approach(_ value: Double, _ target: Double, _ step: Double) -> Double {
        value < target ? min(target, value + step) : max(target, value - step)
    }

    private static func isBall(_ ref: SurfaceRef?, _ world: World) -> Bool {
        switch ref {
        case .ball?, .loose?: return true
        case let .dynamic(i)?: return i < world.map.dynamic.count && world.map.dynamic[i].role == .looseBall
        default: return false
        }
    }

    /// One fixed step. Pure: same inputs, same outputs, on host and client.
    ///
    /// Order: support check, timers, presses, roll start, jump, jump cut, drop-through, run and friction, gravity,
    /// move x then y against the room, landing, bookkeeping. A jump takes effect before this step's gravity and
    /// the fall is integrated with the average of the old and new speed, so a full jump peaks at 72 u exactly.
    public static func step(_ body: inout Body, input: PerkDuel.DuelInput, params: MoveParams, world: World, dt: Double) -> MoveResult {
        var result = MoveResult()
        let half = params.half
        let control = params.canMove && !params.frozen
        let mx = control && input.mx.isFinite ? min(max(input.mx, -1), 1) : 0
        let my = control && input.my.isFinite ? min(max(input.my, -1), 1) : 0
        let jumpHeld = control && input.jumpHeld
        let startPos = body.pos
        let ballOffset = T.ballContactOffset, ballRadius = T.ballContactRadius

        // 0. What is under the feet now. Terrain may have moved or gone since the last step.
        if body.grounded {
            if isBall(body.support, world) || body.support == nil,
               let t = world.ballTouch(center: body.pos + ballOffset, radius: ballRadius + 1.5), t.normal.y < T.ballStandNormal {
                body.support = t.surface
            } else if let g = world.groundUnder(feet: body.feet(half: half), halfWidth: half.x, up: T.groundSnapUp,
                                                down: T.groundSnapDown, current: body.support) {
                body.support = g.surface
                body.pos.y = g.point.y - half.y
            } else {
                body.grounded = false
                body.support = nil
            }
        } else {
            body.support = nil
        }

        // 1. Timers.
        func down(_ t: inout Double) {
            t -= dt
            if t < 1e-9 { t = 0 }
        }
        down(&body.jumpBuffer)
        down(&body.stun)
        down(&body.dropTimer)
        if !body.grounded { down(&body.coyote) }
        if body.rollCharges < params.rollCharges {
            if body.rollCooldown <= 0 { body.rollCooldown = params.rollCooldown }
            down(&body.rollCooldown)
            if body.rollCooldown == 0 {
                body.rollCharges += 1
                if body.rollCharges < params.rollCharges { body.rollCooldown = params.rollCooldown }
            }
        } else {
            body.rollCharges = params.rollCharges
            body.rollCooldown = 0
        }
        if body.hangTime < 0 { body.hangTime = min(0, body.hangTime + dt) }

        // 2. Presses. A counter only counts when it is above the last one acted on, so replaying old inputs after
        // a correction never jumps or rolls twice.
        var rollPressed = false
        if input.jumps > body.jumpsSeen {
            body.jumpsSeen = input.jumps
            if control { body.jumpBuffer = T.jumpBuffer }
        }
        if input.dodges > body.dodgesSeen {
            body.dodgesSeen = input.dodges
            rollPressed = control && params.canRoll
        }

        // Hanging under a ledge (Suction Cups): let go with down, jump, a roll, a hit, or after too long.
        if body.hanging {
            body.hangTime += dt
            let held = world.ceilingOver(head: Vec2(body.pos.x, body.pos.y - half.y), halfWidth: half.x, reach: 2) != nil
            if !params.ceilingGrip || !control || !held || my > T.stickDown || body.jumpBuffer > 0 || rollPressed
                || body.stun > 0 || body.hangTime >= T.hangMaxTime {
                body.hanging = false
                body.hangTime = -T.hangRestTime
                body.jumpBuffer = 0
            }
        }

        // 3. Roll start.
        var jumpedNow = false
        if rollPressed, body.rollTime <= 0, body.rollCharges > 0, body.grounded || !body.airRollUsed {
            body.rollCharges -= 1
            if body.rollCooldown <= 0 { body.rollCooldown = params.rollCooldown }
            let dir = snapped(Vec2(mx, my))
            if params.popUpRoll, body.grounded, dir == nil || (abs(dir!.x) < 1e-6 && dir!.y < 0) {
                body.vel.y = -T.popUpSpeed
                body.grounded = false
                body.support = nil
                body.coyote = 0
                body.jumpCut = false
                jumpedNow = true
                result.events.insert(.poppedUp)
            } else {
                body.rollDir = dir ?? Vec2(Double(body.facing), 0)
                body.rollTime = params.rollTime
                result.rollWasAirborne = !body.grounded
                if !body.grounded { body.airRollUsed = true }
                if body.rollDir.y < -1e-6 {
                    body.grounded = false
                    body.support = nil
                    body.coyote = 0
                }
                if body.rollDir.x > 1e-6 { body.facing = 1 } else if body.rollDir.x < -1e-6 { body.facing = -1 }
                body.jumpCut = false
                body.onWall = 0
                result.events.insert(.rollStarted)
            }
        }
        let rolling = body.rollTime > 0

        let footing = body.grounded
            ? world.footing(for: body.support, at: body.pos.x, seat: params.seat, slipImmune: params.slipImmune) : Footing()
        var moveY = 0.0        // the vertical speed this step's move uses
        var moveX = 0.0
        var rollEnds = false
        let pressingWall = params.wallGrip && body.onWall != 0 && !body.grounded && mx * Double(body.onWall) > T.stickDirection

        if rolling {
            // 4a. A roll: straight, at roll speed, no gravity. The last step may be a part step.
            let share = min(body.rollTime, dt) / dt
            let v = body.rollDir * params.rollSpeed
            moveX = v.x * share
            moveY = v.y * share
            body.vel = v
            body.rollTime -= dt
            if body.rollTime < 1e-9 {
                body.rollTime = 0
                rollEnds = true
            }
        } else if body.hanging {
            body.vel.y = 0
            body.vel.x = approach(body.vel.x, mx * params.runSpeed * T.hangSpeedFactor, params.groundAccel * dt)
            if mx > T.stickDeadZone { body.facing = 1 } else if mx < -T.stickDeadZone { body.facing = -1 }
            moveX = body.vel.x
        } else {
            // 5. Jump.
            if body.jumpBuffer > 0, control {
                if params.wallGrip, body.onWall != 0, !body.grounded {
                    body.vel = Vec2(-Double(body.onWall) * T.wallJumpAway, -T.wallJumpUp)
                    body.facing = -body.onWall
                    body.airJumpsLeft = params.airJumps
                    body.onWall = 0
                    body.jumpBuffer = 0
                    body.jumpCut = true
                    jumpedNow = true
                    result.events.insert(.wallJumped)
                } else if body.grounded || body.coyote > 0 {
                    body.vel.y = -params.jumpSpeed * footing.jump
                    body.grounded = false
                    body.support = nil
                    body.coyote = 0
                    body.jumpBuffer = 0
                    body.jumpCut = true
                    jumpedNow = true
                    result.events.insert(.jumped)
                } else if body.airJumpsLeft > 0 {
                    body.vel.y = -params.airJumpSpeed
                    body.airJumpsLeft -= 1
                    body.jumpBuffer = 0
                    body.jumpCut = true
                    jumpedNow = true
                    result.events.insert(.airJumped)
                }
            }
            // Variable height: letting go while still rising fast clamps the rise.
            if body.jumpCut, !jumpedNow {
                if body.vel.y >= 0 {
                    body.jumpCut = false
                } else if !jumpHeld, body.vel.y < -T.jumpCutSpeed {
                    body.vel.y = -T.jumpCutSpeed
                    body.jumpCut = false
                }
            }

            // 6. Drop through a plank.
            if body.grounded, my > T.stickDown, let plank = world.plank(body.support), plank.canDrop {
                body.dropTimer = T.dropThroughTime
                body.grounded = false
                body.support = nil
                body.coyote = 0
                result.events.insert(.dropped)
            }

            // 4b. Run, friction, slope.
            let stunned = body.stun > 0
            var slope = 0.0
            if body.grounded {
                if let plank = world.plank(body.support) {
                    slope = plank.angle
                } else if let ball = world.ball(body.support) {
                    let n = (body.pos + ballOffset - ball.center).normalized
                    slope = atan2(n.x, -n.y)
                }
            }
            let sliding = abs(slope) > T.slideAngle
            let gliding = params.glide && jumpHeld && !body.grounded && body.vel.y > 0
            var accel = body.grounded ? params.groundAccel * footing.accel : params.airAccel
            if stunned { accel *= T.stunAccelFactor }
            if gliding { accel *= T.glideAirAccelMul }
            if abs(mx) >= T.stickDeadZone {
                body.vel.x = approach(body.vel.x, mx * params.runSpeed * footing.run, accel * dt)
                body.facing = mx > 0 ? 1 : -1
            } else if body.grounded, !stunned, !params.frozen, !sliding {
                body.vel.x = approach(body.vel.x, 0, params.friction * footing.friction * dt)
            }
            if sliding, world.plank(body.support) != nil {
                body.vel.x += params.gravity * sin(slope) * cos(slope) * T.slideFactor * dt
            }
            moveX = body.vel.x

            // Gravity, steam lift, fall caps. Standing on a ball is held by contact, so gravity stays on.
            let lift = world.hazardLift(at: body.pos)
            let onBall = body.grounded && isBall(body.support, world)
            if body.grounded, !onBall, lift > params.gravity {
                body.grounded = false
                body.support = nil
                body.coyote = 0
            }
            if !body.grounded || onBall {
                let fast = my > T.stickDown && !body.grounded
                var cap = params.maxFall
                if gliding { cap = min(cap, T.glideFallSpeed) }
                if pressingWall { cap = min(cap, T.wallSlideSpeed) }
                // Air-aim hover: aiming on the way down falls slower for a moment.
                var gravityMul = fast ? T.fastFallMul : 1
                if control, input.aimHeld, body.stun <= 0, !body.grounded, body.vel.y > 0, !fast, !gliding, !pressingWall,
                   body.hoverTime < T.airAimHoverTime - 1e-9 {
                    gravityMul = T.airAimHoverGravity
                    body.hoverTime += dt
                }
                let before = min(body.vel.y, cap)
                let after = min(body.vel.y + (params.gravity * gravityMul - lift) * dt, cap)
                moveY = (before + after) / 2
                body.vel.y = after
            } else {
                body.vel.y = 0
            }
        }

        // 7. Move x, then y.
        let wasGrounded = body.grounded
        let supportedByBall = wasGrounded && isBall(body.support, world)
        var dx = moveX * dt
        if wasGrounded, !rolling { dx += world.velocity(of: body.support).x * dt }
        var ballStand: Touch?

        func settleOnBalls() {
            for _ in 0..<3 {
                guard let t = world.ballTouch(center: body.pos + ballOffset, radius: ballRadius) else { return }
                body.pos += t.normal * t.depth
                let into = body.vel.dot(t.normal)
                if into < 0, !rolling { body.vel -= t.normal * into }
                if t.normal.y < T.ballStandNormal { ballStand = t }
            }
        }

        if dx != 0 {
            let parts = max(1, Int((abs(dx) / T.bodySubStep).rounded(.up)))
            let piece = dx / Double(parts)
            sweep: for _ in 0..<parts {
                body.pos.x += piece
                for _ in 0..<4 {
                    guard let touch = world.solidTouch(center: body.pos, half: half), let box = world.box(touch.surface) else { break }
                    let rise = body.pos.y + half.y - box.min.y
                    if body.grounded, !rolling, !body.hanging, rise > 0, rise <= T.stepHeight,
                       world.solidTouch(center: Vec2(body.pos.x, box.min.y - half.y - 0.01), half: half) == nil {
                        // A small step: walk up onto it.
                        body.pos.y = box.min.y - half.y
                        body.support = touch.surface
                        continue
                    }
                    if !body.grounded, !body.hanging, rise > 0, rise <= T.ledgeAssist, body.vel.y <= T.ledgeAssistFall,
                       world.solidTouch(center: Vec2(body.pos.x, box.min.y - half.y - 0.01), half: half) == nil {
                        // Ledge assist: just short of the top in the air; up onto it (it lands on the way down).
                        body.pos.y = box.min.y - half.y
                        result.events.insert(.ledgeAssisted)
                        continue
                    }
                    body.pos.x = piece > 0 ? box.min.x - half.x : box.max.x + half.x
                    if !rolling { body.vel.x = 0 }
                    break sweep
                }
            }
        }
        settleOnBalls()

        // Ledge assist on planks: falling slowly, arriving sideways over a plank's end with the feet just under its
        // line. Not while dropping through or holding down, and never from below (the body must reach it from
        // beside it, not from under it).
        if !body.grounded, !body.hanging, body.vel.y >= 0, body.vel.y <= T.ledgeAssistFall, body.dropTimer <= 0,
           my <= T.stickDown, abs(body.pos.x - startPos.x) > 1e-9,
           let ledge = world.plankLedge(feet: body.feet(half: half), fromX: startPos.x, halfWidth: half.x, reach: T.ledgeAssist),
           world.solidTouch(center: Vec2(body.pos.x, ledge - half.y - 0.01), half: half) == nil {
            body.pos.y = ledge - half.y - 0.01
            result.events.insert(.ledgeAssisted)
        }

        var landing: Touch?
        var landingSpeed = 0.0
        let dy = moveY * dt
        if body.hanging {
            if world.ceilingOver(head: Vec2(body.pos.x, body.pos.y - half.y), halfWidth: half.x, reach: 2) == nil {
                body.hanging = false
                body.hangTime = -T.hangRestTime
            }
        } else if body.grounded, !supportedByBall, !(rolling && dy < 0) {
            // Walking: follow the surface, or walk off it.
            if let stand = ballStand {
                body.support = stand.surface
            } else if let g = world.groundUnder(feet: body.feet(half: half), halfWidth: half.x, up: T.groundSnapUp,
                                                down: T.groundSnapDown + 0.4 * abs(dx), current: body.support) {
                body.pos.y = g.point.y - half.y
                body.support = g.surface
            } else {
                body.grounded = false
                body.support = nil
            }
        } else {
            body.grounded = false
            let wantsHang = params.ceilingGrip && control && my < -T.stickDirection && body.hangTime == 0 && !rolling
            if dy != 0 {
                let parts = max(1, Int((abs(dy) / T.bodySubStep).rounded(.up)))
                let piece = dy / Double(parts)
                fall: for _ in 0..<parts {
                    let feetBefore = body.pos.y + half.y
                    let headBefore = body.pos.y - half.y
                    body.pos.y += piece
                    if let touch = world.solidTouch(center: body.pos, half: half), let box = world.box(touch.surface) {
                        if piece > 0 {
                            body.pos.y = box.min.y - half.y
                            landing = Touch(point: Vec2(body.pos.x, box.min.y), normal: Vec2(0, -1), depth: 0, surface: touch.surface,
                                            classes: touch.classes, along: min(max(body.pos.x - box.min.x, 0), box.width))
                        } else {
                            body.pos.y = box.max.y + half.y
                            if !rolling { body.vel.y = max(body.vel.y, 0) }
                            body.jumpCut = false
                            if wantsHang { body.hanging = true }
                        }
                        break fall
                    }
                    if piece > 0, body.dropTimer <= 0,
                       let touch = world.plankUnder(feet: Vec2(body.pos.x, body.pos.y + half.y), previousFeetY: feetBefore, halfWidth: half.x) {
                        body.pos.y = touch.point.y - half.y
                        landing = touch
                        break fall
                    }
                    if piece < 0, wantsHang,
                       let under = world.ceilingOver(head: Vec2(body.pos.x, headBefore), halfWidth: half.x, reach: -piece + 0.01),
                       under.point.y >= body.pos.y - half.y - 0.01 {
                        body.pos.y = under.point.y + half.y
                        body.hanging = true
                        break fall
                    }
                }
            }
            if body.hanging {
                body.vel = .zero
                body.hangTime = 0
                body.jumpCut = false
                body.airJumpsLeft = params.airJumps
                result.events.insert(.hung)
            }
            ballStand = nil
            let fallingSpeed = body.vel.y
            settleOnBalls()
            if landing == nil, let stand = ballStand, fallingSpeed >= 0 || supportedByBall { landing = stand }
            landingSpeed = max(0, fallingSpeed)
        }

        // 8. Landing.
        if let touch = landing {
            body.grounded = true
            body.support = touch.surface
            if !rolling { body.vel.y = 0 }
            if !wasGrounded {
                let feetY = body.pos.y + half.y
                result.events.insert(.landed)
                result.landingSpeed = landingSpeed
                result.fallHeight = max(0, feetY - body.peakFeetY)
                result.landedOn = touch.surface
                result.landedClasses = touch.classes
                body.airJumpsLeft = params.airJumps
                body.airRollUsed = false
                body.jumpCut = false
                body.onWall = 0
                if !rolling {
                    if touch.classes.contains(.springy), my <= T.stickDown, let launch = world.launch(from: touch.surface) {
                        // Springy terrain throws whoever lands on it; holding the stick down soaks it up.
                        body.vel = Vec2(body.vel.x + launch.x, launch.y)
                        body.grounded = false
                        body.support = nil
                        body.coyote = 0
                        result.events.insert(.launched)
                    } else if params.pogo, jumpHeld, landingSpeed > T.pogoMinSpeed {
                        body.vel.y = -T.pogoFactor * params.jumpSpeed
                        body.grounded = false
                        body.support = nil
                        body.coyote = 0
                        result.events.insert(.pogoed)
                    } else if body.jumpBuffer > 0, control {
                        // A jump pressed just before touching down goes off on the landing itself.
                        let spring = world.footing(for: touch.surface, at: body.pos.x, seat: params.seat,
                                                   slipImmune: params.slipImmune).jump
                        body.vel.y = -params.jumpSpeed * spring
                        body.grounded = false
                        body.support = nil
                        body.coyote = 0
                        body.jumpBuffer = 0
                        body.jumpCut = true
                        result.events.insert(.jumped)
                    }
                }
            }
        }

        if rolling {
            result.rollPath = [startPos, body.pos]
            if rollEnds {
                body.vel = body.rollDir * (params.rollSpeed * (body.grounded ? T.rollExitFactor : T.airRollExitFactor))
                if body.grounded { body.vel.y = 0 }
                result.events.insert(.rollEnded)
            }
        }

        // Suction Cups: pressed against a tall enough Box side in the air.
        body.onWall = 0
        if params.wallGrip, control, !body.grounded, !body.hanging, !rolling, abs(mx) > T.stickDirection {
            let side = mx > 0 ? 1.0 : -1.0
            if let touch = world.solidTouch(center: body.pos + Vec2(side, 0), half: Vec2(half.x, half.y - 2)),
               let box = world.box(touch.surface), box.height >= T.gripMinHeight {
                body.onWall = Int(side)
            }
        }

        // 9. Bookkeeping.
        let feetY = body.pos.y + half.y
        if body.grounded {
            // Half a step of slack so "three steps" survives rounding.
            body.coyote = T.coyoteTime + dt / 2
            body.peakFeetY = feetY
            body.dropTimer = 0
            body.hoverTime = 0
        } else {
            body.peakFeetY = min(body.peakFeetY, feetY)
        }
        body.vel.x = min(max(body.vel.x, -T.maxBodySpeed), T.maxBodySpeed)
        body.vel.y = min(max(body.vel.y, -T.maxBodySpeed), T.maxBodySpeed)
        if let stuck = world.solidTouch(center: body.pos, half: half), stuck.depth > 0.5 {
            world.resolve(&body.pos, half: half)
        }
        return result
    }
}

extension World {
    /// The line y of a plank that a body whose feet are at `feet` has just moved over the end of (from `fromX`,
    /// where it did not overlap the plank) with its feet at most `reach` below the line, for the ledge assist.
    /// The highest such line, or nil.
    func plankLedge(feet: Vec2, fromX: Double, halfWidth: Double, reach: Double) -> Double? {
        var best: Double?
        for p in livePlanks {
            let lo = p.plank.a.x - halfWidth, hi = p.plank.b.x + halfWidth
            guard feet.x >= lo, feet.x <= hi, fromX < lo || fromX > hi else { continue }
            let lineY = p.plank.y(at: min(max(feet.x, p.plank.a.x), p.plank.b.x))
            guard feet.y > lineY, feet.y - lineY <= reach else { continue }
            if best == nil || lineY < best! { best = lineY }
        }
        return best
    }

    /// The underside of a Box or a plank within `reach` above a body's head, for hanging under it.
    func ceilingOver(head: Vec2, halfWidth: Double, reach: Double) -> Touch? {
        var best: Touch?
        for b in liveBoxes {
            guard head.x + halfWidth > b.box.min.x + Geometry.skin, head.x - halfWidth < b.box.max.x - Geometry.skin else { continue }
            let under = b.box.max.y
            guard under <= head.y + 0.01, under >= head.y - reach else { continue }
            if best == nil || under > best!.point.y {
                best = Touch(point: Vec2(head.x, under), normal: Vec2(0, 1), depth: 0, surface: b.ref, classes: b.classes,
                             along: b.box.along(Vec2(head.x, under)))
            }
        }
        for p in livePlanks {
            guard head.x >= p.plank.a.x, head.x <= p.plank.b.x else { continue }
            let lineY = p.plank.y(at: head.x)
            guard lineY <= head.y + 0.01, lineY >= head.y - reach else { continue }
            if best == nil || lineY > best!.point.y {
                best = Touch(point: Vec2(head.x, lineY), normal: Vec2(0, 1), depth: 0, surface: p.ref, classes: p.classes,
                             along: p.plank.along(x: head.x))
            }
        }
        return best
    }
}
