import XCTest
import RealtimeKit
@testable import PerkDuel

/// The movement model: jumps, forgiveness windows, platforms, slopes, balls, rolls and determinism.
final class PerkDuelMovementTests: XCTestCase {
    // MARK: Jumping

    func testFullJumpPeaksAtSeventyTwoAndLandsAfterPointSixTwoSeconds() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        var highest = body.feetY
        var landedAt: Int?
        for step in 0..<40 {
            let result = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt)
            highest = min(highest, body.feetY)
            if step == 0 { XCTAssertTrue(result.events.contains(.jumped)) }
            if result.events.contains(.landed) {
                landedAt = step + 1
                break
            }
        }
        XCTAssertEqual(floorY - highest, 72, accuracy: 1)
        let airTime = Double(try XCTUnwrap(landedAt)) * dt
        XCTAssertEqual(airTime, 0.62, accuracy: dt)
        XCTAssertTrue(body.grounded)
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
    }

    func testLettingGoEarlyGivesAHopOfTwentyToThirty() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        var highest = body.feetY
        // Held on the press step only, as a stick tap is.
        for step in 0..<30 {
            _ = Movement.step(&body, input: DuelInput(jumpHeld: step == 0, jumps: 1), params: MoveParams(), world: world, dt: dt)
            highest = min(highest, body.feetY)
        }
        let hop = floorY - highest
        XCTAssertGreaterThanOrEqual(hop, 20)
        XCTAssertLessThanOrEqual(hop, 30)
    }

    func testHoldingLongerJumpsHigherUpToTheFullJump() throws {
        let world = flatRoom()
        var last = 0.0
        for held in [1, 3, 5, 12] {
            var body = standing(world, x: 400)
            var highest = body.feetY
            for step in 0..<30 {
                _ = Movement.step(&body, input: DuelInput(jumpHeld: step < held, jumps: 1), params: MoveParams(), world: world, dt: dt)
                highest = min(highest, body.feetY)
            }
            XCTAssertGreaterThan(floorY - highest, last, "held \(held) steps")
            last = floorY - highest
        }
        XCTAssertEqual(last, 72, accuracy: 1)
    }

    /// Walks off the end of a slab and presses jump `late` steps after leaving it.
    private func jumpAfterWalkingOff(late: Int) -> MoveEvents {
        let world = room([.slab(0, floorY, 200, 360)])
        var body = standing(world, x: 195)
        var left: Int?
        for step in 0..<20 {
            _ = Movement.step(&body, input: DuelInput(mx: 1), params: MoveParams(), world: world, dt: dt)
            if !body.grounded {
                left = step
                break
            }
        }
        XCTAssertNotNil(left)
        var events: MoveEvents = []
        for k in 1...late {
            let input = DuelInput(mx: 1, jumpHeld: k == late, jumps: k == late ? 1 : 0)
            events = Movement.step(&body, input: input, params: MoveParams(), world: world, dt: dt).events
        }
        return events
    }

    func testCoyoteJumpWorksAtPointOneThreeSecondsAndNotAtPointOneSeven() throws {
        // Four steps after leaving is 0.133 s: still a ground jump (the air jump is untouched).
        XCTAssertTrue(jumpAfterWalkingOff(late: 1).contains(.jumped))
        XCTAssertTrue(jumpAfterWalkingOff(late: 4).contains(.jumped))
        // Five steps is 0.167 s: too late, so it is the air jump.
        let late = jumpAfterWalkingOff(late: 5)
        XCTAssertFalse(late.contains(.jumped))
        XCTAssertTrue(late.contains(.airJumped))
        XCTAssertFalse(jumpAfterWalkingOff(late: 6).contains(.jumped))
    }

    func testCoyoteJumpKeepsTheAirJump() throws {
        let world = room([.slab(0, floorY, 200, 360)])
        var body = standing(world, x: 209)
        drive(&body, in: world, steps: 3) { _ in DuelInput(mx: 1) }
        XCTAssertFalse(body.grounded)
        let result = Movement.step(&body, input: DuelInput(mx: 1, jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt)
        XCTAssertTrue(result.events.contains(.jumped))
        XCTAssertEqual(body.airJumpsLeft, 1)
        XCTAssertEqual(body.vel.y, -T.jumpSpeed + T.gravity * dt, accuracy: 1e-9)
    }

    /// Drops a body with no air jumps from 60 u and presses jump `early` steps before the step it lands in.
    private func bufferedJump(early: Int) -> Bool {
        let world = flatRoom()
        var params = MoveParams()
        params.airJumps = 0
        func fresh() -> Body {
            var b = Body(feet: Vec2(400, floorY - 60))
            b.airJumpsLeft = 0
            return b
        }
        var probe = fresh()
        let landing = drive(&probe, in: world, steps: 40, params: params).first(.landed)!
        var body = fresh()
        let results = drive(&body, in: world, steps: landing + 3, params: params) { step in
            DuelInput(jumpHeld: step >= landing - early, jumps: step >= landing - early ? 1 : 0)
        }
        return results.contains { $0.events.contains(.jumped) }
    }

    func testAJumpPressedJustBeforeLandingStillJumps() throws {
        XCTAssertTrue(bufferedJump(early: 0))
        XCTAssertTrue(bufferedJump(early: 2))
        // 0.15 s is five steps: the press step and the four after it.
        XCTAssertTrue(bufferedJump(early: 4))
        XCTAssertFalse(bufferedJump(early: 5))
        XCTAssertFalse(bufferedJump(early: 7))
    }

    func testBufferedJumpGoesOffOnTheLandingStepAtFullHeight() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.airJumps = 0
        var body = Body(feet: Vec2(400, floorY - 60))
        body.airJumpsLeft = 0
        var probe = body
        let landing = drive(&probe, in: world, steps: 40, params: params).first(.landed)!
        let results = drive(&body, in: world, steps: landing + 1, params: params) { step in
            DuelInput(jumpHeld: true, jumps: step >= landing - 2 ? 1 : 0)
        }
        XCTAssertTrue(results[landing].events.contains(.landed))
        XCTAssertTrue(results[landing].events.contains(.jumped))
        var highest = body.feetY
        for _ in 0..<30 {
            _ = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: 1), params: params, world: world, dt: dt)
            highest = min(highest, body.feetY)
        }
        XCTAssertEqual(floorY - highest, 72, accuracy: 1)
    }

    func testOneAirJumpThenNoneUntilLanding() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        var presses = 1
        XCTAssertTrue(Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: presses), params: MoveParams(), world: world, dt: dt).events.contains(.jumped))
        drive(&body, in: world, steps: 5) { _ in DuelInput(jumpHeld: true, jumps: presses) }
        presses += 1
        let second = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: presses), params: MoveParams(), world: world, dt: dt)
        XCTAssertTrue(second.events.contains(.airJumped))
        XCTAssertEqual(body.airJumpsLeft, 0)
        XCTAssertEqual(body.vel.y, -T.airJumpSpeed + T.gravity * dt, accuracy: 1e-9)
        drive(&body, in: world, steps: 3) { _ in DuelInput(jumpHeld: true, jumps: presses) }
        presses += 1
        let third = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: presses), params: MoveParams(), world: world, dt: dt)
        XCTAssertFalse(third.events.contains(.airJumped))
        XCTAssertFalse(third.events.contains(.jumped))
        // Let the remembered press run out, then land: the air jump is back.
        let rest = drive(&body, in: world, steps: 60) { _ in DuelInput(jumps: presses) }
        XCTAssertNotNil(rest.first(.landed))
        XCTAssertEqual(body.airJumpsLeft, 1)
    }

    func testJumpAndAirJumpTogetherClimbAboutOneHundredAndTwentyFive() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        var highest = body.feetY
        var presses = 1
        for step in 0..<40 {
            // The air jump at the top of the first.
            if step > 0, presses == 1, body.vel.y >= 0 { presses = 2 }
            _ = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: presses), params: MoveParams(), world: world, dt: dt)
            highest = min(highest, body.feetY)
        }
        XCTAssertEqual(floorY - highest, 125, accuracy: 4)
    }

    func testExtraAirJumpsComeFromParams() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.airJumps = 2
        var body = standing(world, x: 400, params: params)
        XCTAssertEqual(body.airJumpsLeft, 2)
        var air = 0
        for press in 1...4 {
            let results = drive(&body, in: world, steps: 4, params: params) { _ in DuelInput(jumpHeld: true, jumps: press) }
            if results.contains(where: { $0.events.contains(.airJumped) }) { air += 1 }
        }
        XCTAssertEqual(air, 2)
    }

    func testAPressIsActedOnOnceHoweverOftenItIsReplayed() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        let input = DuelInput(jumpHeld: true, jumps: 1, dodges: 0)
        let results = drive(&body, in: world, steps: 12) { _ in input }
        XCTAssertEqual(results.filter { $0.events.contains(.jumped) || $0.events.contains(.airJumped) }.count, 1)
        // An older counter (a replayed input from before the press) does nothing either.
        let stale = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: 0), params: MoveParams(), world: world, dt: dt)
        XCTAssertTrue(stale.events.isEmpty)
        XCTAssertEqual(body.jumpsSeen, 1)
    }

    // MARK: Running

    func testRunReachesOneSixtyFiveQuicklyAndStopsShort() throws {
        // 165 u/s since the playtest retune (it was 150), still full speed in four steps.
        XCTAssertEqual(T.runSpeed, 165)
        let world = flatRoom()
        var body = standing(world, x: 200)
        drive(&body, in: world, steps: 3) { _ in DuelInput(mx: 1) }
        XCTAssertLessThan(body.vel.x, 165)
        drive(&body, in: world, steps: 1) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.vel.x, 165, accuracy: 1e-9)       // full speed within 0.14 s
        drive(&body, in: world, steps: 20) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.vel.x, 165, accuracy: 1e-9)
        XCTAssertEqual(body.facing, 1)
        XCTAssertTrue(body.grounded)
        let from = body.pos.x
        drive(&body, in: world, steps: 10)
        XCTAssertEqual(body.vel.x, 0)
        XCTAssertLessThanOrEqual(body.pos.x - from, 8)
        XCTAssertGreaterThan(body.pos.x - from, 0)
        drive(&body, in: world, steps: 8) { _ in DuelInput(mx: -1) }
        XCTAssertEqual(body.vel.x, -165, accuracy: 1e-9)
        XCTAssertEqual(body.facing, -1)
    }

    func testAirControlIsSlowerAndKeepsMomentum() throws {
        let world = flatRoom()
        var body = Body(feet: Vec2(400, 100))
        drive(&body, in: world, steps: 3) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.vel.x, T.airAccel * dt * 3, accuracy: 1e-9)
        let speed = body.vel.x
        drive(&body, in: world, steps: 3)
        XCTAssertEqual(body.vel.x, speed, accuracy: 1e-9)      // no air friction
    }

    func testAWalkingBodyStopsAtAWallAndCannotBePushedIntoIt() throws {
        let world = flatRoom([.put(.jar, 500, on: floorY)])     // 484...516
        var body = standing(world, x: 440)
        drive(&body, in: world, steps: 40) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.pos.x, 484 - T.bodyHalf.x, accuracy: 1e-6)
        XCTAssertEqual(body.vel.x, 0)
        XCTAssertNil(world.solidTouch(center: body.pos, half: T.bodyHalf))
    }

    func testASmallStepIsWalkedUpAndABiggerOneIsNot() throws {
        // A slab 8 u higher than the floor (the jar beside the cracker), then one 14 u higher (the butter).
        let low = flatRoom([.slab(500, floorY - 8, 600, floorY)])
        var body = standing(low, x: 470)
        drive(&body, in: low, steps: 20) { _ in DuelInput(mx: 1) }
        XCTAssertGreaterThan(body.pos.x, 520)
        XCTAssertEqual(body.feetY, floorY - 8, accuracy: 1e-9)
        XCTAssertTrue(body.grounded)

        let high = flatRoom([.put(.butter, 523, on: floorY)])   // 500...546, 14 tall
        body = standing(high, x: 470)
        drive(&body, in: high, steps: 20) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.pos.x, 500 - T.bodyHalf.x, accuracy: 1e-6)
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
    }

    func testSlipperyTerrainIsHardToStartAndStopOn() throws {
        let world = flatRoom([.put(.butter, 400, on: floorY)])
        var body = standing(world, x: 385, y: floorY - 14)
        XCTAssertTrue(body.grounded)
        XCTAssertEqual(body.support, .box(1))
        _ = Movement.step(&body, input: DuelInput(mx: 1), params: MoveParams(), world: world, dt: dt)
        XCTAssertEqual(body.vel.x, T.groundAccel * T.slipperyAccel * dt, accuracy: 1e-9)
        body.vel.x = 60
        _ = Movement.step(&body, input: .idle, params: MoveParams(), world: world, dt: dt)
        XCTAssertEqual(body.vel.x, 60 - T.groundFriction * T.slipperyFriction * dt, accuracy: 1e-9)
        // Butter Slide ignores it.
        var immune = MoveParams()
        immune.slipImmune = true
        body = standing(world, x: 385, y: floorY - 14, params: immune)
        _ = Movement.step(&body, input: DuelInput(mx: 1), params: immune, world: world, dt: dt)
        XCTAssertEqual(body.vel.x, T.groundAccel * dt, accuracy: 1e-9)
    }

    func testStunCutsControlAndTurnsFrictionOff() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        body.stun = 0.2
        body.vel.x = 200
        _ = Movement.step(&body, input: .idle, params: MoveParams(), world: world, dt: dt)
        XCTAssertEqual(body.vel.x, 200, accuracy: 1e-9)
        _ = Movement.step(&body, input: DuelInput(mx: -1), params: MoveParams(), world: world, dt: dt)
        XCTAssertEqual(body.vel.x, 200 - T.groundAccel * T.stunAccelFactor * dt, accuracy: 1e-9)
        drive(&body, in: world, steps: 6)
        XCTAssertEqual(body.stun, 0)
    }

    func testNoMovingDuringTheCountdownAndPressesAreNotSavedUp() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.canMove = false
        params.canRoll = false
        var body = standing(world, x: 400, params: params)
        let results = drive(&body, in: world, steps: 5, params: params) { _ in DuelInput(mx: 1, jumpHeld: true, jumps: 1, dodges: 1) }
        XCTAssertTrue(results.allSatisfy { $0.events.isEmpty })
        XCTAssertEqual(body.pos.x, 400)
        // The round starts: the presses made during the countdown do nothing now.
        let after = drive(&body, in: world, steps: 5) { _ in DuelInput(jumps: 1, dodges: 1) }
        XCTAssertTrue(after.allSatisfy { $0.events.isEmpty })
    }

    func testAFrozenBodySlidesWithoutFrictionOrControl() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.frozen = true
        var body = standing(world, x: 400)
        body.vel.x = 120
        drive(&body, in: world, steps: 10, params: params) { _ in DuelInput(mx: -1, jumpHeld: true, jumps: 1) }
        XCTAssertEqual(body.vel.x, 120, accuracy: 1e-9)
        XCTAssertEqual(body.pos.x, 400 + 120 * dt * 10, accuracy: 1e-6)
        XCTAssertTrue(body.grounded)
    }

    // MARK: Falling and landing

    func testFallSpeedIsCappedAndStickDownFallsFaster() throws {
        let world = room([.slab(0, 5000, 100, 5060)], size: Vec2(1200, 6000))
        var body = Body(feet: Vec2(600, 0))
        drive(&body, in: world, steps: 3)
        XCTAssertEqual(body.vel.y, T.gravity * dt * 3, accuracy: 1e-9)
        var fast = Body(feet: Vec2(600, 0))
        drive(&fast, in: world, steps: 3) { _ in DuelInput(my: 1) }
        XCTAssertEqual(fast.vel.y, T.gravity * T.fastFallMul * dt * 3, accuracy: 1e-9)
        drive(&body, in: world, steps: 40)
        XCTAssertEqual(body.vel.y, T.maxFall, accuracy: 1e-9)
    }

    func testLandingReportsSpeedHeightAndSurface() throws {
        let world = flatRoom()
        var body = Body(feet: Vec2(400, floorY - 100))
        let results = drive(&body, in: world, steps: 30)
        let landing = results[try XCTUnwrap(results.first(.landed))]
        XCTAssertEqual(landing.fallHeight, 100, accuracy: 1e-6)
        XCTAssertEqual(landing.landingSpeed, (2 * T.gravity * 100).squareRoot(), accuracy: 30)
        XCTAssertEqual(landing.landedOn, .box(0))
        XCTAssertEqual(body.vel.y, 0)
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
        // Fall height is measured from the top of a jump, not from where the feet left.
        var jumper = standing(world, x: 400)
        let jump = drive(&jumper, in: world, steps: 40) { _ in DuelInput(jumpHeld: true, jumps: 1) }
        XCTAssertEqual(jump[try XCTUnwrap(jump.first(.landed))].fallHeight, 72, accuracy: 1)
    }

    func testAFastFallDoesNotTunnelThroughAThinBox() throws {
        // 14 u thick, hit at the fall cap (21 u a step).
        let world = room([.slab(300, 300, 500, 314)], size: Vec2(1200, 900))
        for start in stride(from: 0.0, to: 21, by: 1.7) {
            var body = Body(feet: Vec2(400, 150 + start))
            body.vel.y = T.maxFall
            let results = drive(&body, in: world, steps: 12)
            XCTAssertNotNil(results.first(.landed), "start \(start)")
            XCTAssertEqual(body.feetY, 300, accuracy: 1e-9, "start \(start)")
        }
        // And sideways at the body speed cap through an 8 u plate.
        let wall = flatRoom([.put(.uprightPlate, 500, on: floorY)])
        var body = standing(wall, x: 440)
        body.vel.x = T.maxBodySpeed
        body.stun = 1
        drive(&body, in: wall, steps: 5)
        XCTAssertLessThanOrEqual(body.pos.x, 496 - T.bodyHalf.x + 1e-6)
    }

    func testAJumpIsStoppedByACeiling() throws {
        let world = flatRoom([.slab(300, floorY - 28 - 30 - 20, 500, floorY - 28 - 30)])     // underside 30 u over the head
        var body = standing(world, x: 400)
        var highest = body.feetY
        for _ in 0..<30 {
            _ = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt)
            highest = min(highest, body.feetY)
            XCTAssertNil(world.solidTouch(center: body.pos, half: T.bodyHalf))
        }
        XCTAssertEqual(floorY - highest, 30, accuracy: 1e-6)
    }

    // MARK: One-way platforms

    func testLandOnAPlankFromAboveAndJumpUpThroughItFromBelow() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 60)])
        var above = Body(feet: Vec2(400, floorY - 120))
        let fall = drive(&above, in: world, steps: 30)
        XCTAssertEqual(fall[try XCTUnwrap(fall.first(.landed))].landedOn, .plank(0))
        XCTAssertEqual(above.feetY, floorY - 60, accuracy: 1e-9)
        XCTAssertTrue(above.grounded)

        // From the floor under it: the jump (72 u) passes up through the plank (60 u) and comes down onto it.
        var below = standing(world, x: 400)
        var highest = below.feetY
        var results: [MoveResult] = []
        for _ in 0..<40 {
            results.append(Movement.step(&below, input: DuelInput(jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt))
            highest = min(highest, below.feetY)
        }
        XCTAssertEqual(floorY - highest, 72, accuracy: 1)
        XCTAssertEqual(results[try XCTUnwrap(results.first(.landed))].landedOn, .plank(0))
        XCTAssertEqual(below.feetY, floorY - 60, accuracy: 1e-9)
    }

    func testStickDownDropsThroughAPlankOntoTheFloor() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 60)])
        XCTAssertTrue(world.map.planks[0].canDrop)
        var body = standing(world, x: 400, y: floorY - 60)
        XCTAssertEqual(body.support, .plank(0))
        let results = drive(&body, in: world, steps: 30) { _ in DuelInput(my: 1) }
        XCTAssertEqual(results.first(.dropped), 0)
        XCTAssertEqual(results[try XCTUnwrap(results.first(.landed))].landedOn, .box(0))
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
    }

    func testStickDownDoesNothingOnAPlankOverOpenAir() throws {
        // A shelf sticking out past the end of the floor, like the chair rail on Table Edge.
        let world = room([.slab(200, floorY, 600, 360), .span(.shelf, 80, 150, floorY - 40)])
        XCTAssertFalse(world.map.planks[0].canDrop)
        var body = standing(world, x: 115, y: floorY - 40)
        let results = drive(&body, in: world, steps: 20) { _ in DuelInput(my: 1) }
        XCTAssertNil(results.first(.dropped))
        XCTAssertTrue(body.grounded)
        XCTAssertEqual(body.feetY, floorY - 40, accuracy: 1e-9)
    }

    func testCanDropOnTableEdge() throws {
        let map = MapBuild.cached(.tableEdge, mirror: false)
        // Chair rail and spatula hang over the drop; the wall shelf is over the table.
        XCTAssertEqual(map.planks.map(\.canDrop), [false, false, true])
        // The plate and the cracker bridge are over the table; the spoon too.
        for piece in map.dynamic where piece.role == .tippable || piece.role == .crumblyPlank {
            XCTAssertTrue(piece.canDrop, "\(piece.kind)")
        }
        XCTAssertEqual(MapBuild.cached(.tableEdge, mirror: true).planks.map(\.canDrop), [false, false, true])
    }

    func testWalkingOffAPlankFallsAndAJumpFromItIsAGroundJump() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 60)])
        var body = standing(world, x: 440, y: floorY - 60)
        let results = drive(&body, in: world, steps: 30) { _ in DuelInput(mx: 1) }
        XCTAssertNotNil(results.first(.landed))
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
        var jumper = standing(world, x: 400, y: floorY - 60)
        XCTAssertTrue(Movement.step(&jumper, input: DuelInput(jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt).events.contains(.jumped))
    }

    func testTableEdgeWalksAndHopsAsDrawn() throws {
        let map = MapBuild.cached(.tableEdge, mirror: false)
        var world = World(map: map)
        // From the mug, across the cracker bridge, up the 8 u step onto the jar, without jumping.
        var body = standing(world, x: 380, y: 290)
        XCTAssertEqual(body.support, .box(try XCTUnwrap(map.boxKinds.firstIndex(of: .mug))))
        var crossed = false
        // 21 steps: at 165 u/s (it was 150, and 24 steps) the jar's far end is 22 steps away.
        for _ in 0..<21 {
            _ = world.advance(riders: [Rider(seat: 0, pos: body.pos, support: body.support, drive: T.runSpeed)], dt: dt)
            _ = Movement.step(&body, input: DuelInput(mx: 1), params: MoveParams(), world: world, dt: dt)
            if body.support == .dynamic(1) { crossed = true }
            XCTAssertTrue(body.grounded)
        }
        XCTAssertTrue(crossed)
        XCTAssertEqual(body.support, .box(try XCTUnwrap(map.boxKinds.firstIndex(of: .jar))))
        XCTAssertEqual(body.feetY, 282, accuracy: 1e-9)
        XCTAssertEqual(world.dyn.hitPoints[1], 3)                          // a quick crossing does not wear the cracker

        // From the table, one full jump reaches the plate (26 u up) and the mug (40 u up); the salt shaker (36 u)
        // is hopped over.
        world = World(map: map)
        var hopper = standing(world, x: 200, y: 330)
        var cleared = false
        for _ in 0..<60 {
            let wantsJump = hopper.grounded && hopper.pos.x > 203
            _ = Movement.step(&hopper, input: DuelInput(mx: 1, jumpHeld: true, jumps: wantsJump ? hopper.jumpsSeen + 1 : hopper.jumpsSeen),
                              params: MoveParams(), world: world, dt: dt)
            if hopper.pos.x > 246 { cleared = true; break }
        }
        XCTAssertTrue(cleared, "stuck at \(hopper.pos)")
        var onPlate = standing(world, x: 262, y: 330)
        let results = drive(&onPlate, in: world, steps: 40) { _ in DuelInput(jumpHeld: true, jumps: 1) }
        XCTAssertEqual(results[try XCTUnwrap(results.first(.landed))].landedOn, .dynamic(0))
        // Walking along the table under the spoon is not blocked by it (it is a one-way plank over the feet).
        var under = standing(world, x: 500, y: 330)
        drive(&under, in: world, steps: 40) { _ in DuelInput(mx: 1) }
        XCTAssertGreaterThan(under.pos.x, 640)
        XCTAssertEqual(under.feetY, 330, accuracy: 1e-9)
    }

    func testAStandingBodyStaysPutOnALevelPlateOverItsCup() {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        var body = standing(world, x: 400, y: floorY - 26)
        for _ in 0..<120 {
            _ = world.advance(riders: [Rider(seat: 0, pos: body.pos, support: body.support)], dt: dt)
            _ = Movement.step(&body, input: .idle, params: MoveParams(), world: world, dt: dt)
        }
        XCTAssertEqual(body.pos.x, 400, accuracy: 1e-9)
        XCTAssertEqual(body.feetY, floorY - 26, accuracy: 1e-9)
        XCTAssertEqual(world.dyn.angle[0], 0, accuracy: 1e-12)
    }

    // MARK: Springy terrain

    func testASpongeLaunchesWhoeverLandsOnItUnlessTheyHoldDown() throws {
        let world = flatRoom([.put(.sponge, 400, on: floorY)])      // top at floorY - 18
        var body = Body(feet: Vec2(400, floorY - 80))
        let results = drive(&body, in: world, steps: 20)
        let landing = try XCTUnwrap(results.first(.landed))
        XCTAssertTrue(results[landing].events.contains(.launched))
        XCTAssertTrue(results[landing].landedClasses.contains(.springy))
        var after = Body(feet: Vec2(400, floorY - 80))
        drive(&after, in: world, steps: landing + 1)
        XCTAssertEqual(after.vel.y, -640, accuracy: 1e-9)
        XCTAssertFalse(after.grounded)
        // The launch is not a jump: letting go of jump does not cut it, and it climbs 136 u.
        var highest = after.feetY
        for _ in 0..<40 {
            _ = Movement.step(&after, input: .idle, params: MoveParams(), world: world, dt: dt)
            highest = min(highest, after.feetY)
        }
        XCTAssertEqual(floorY - 18 - highest, 136, accuracy: 2)

        var soft = Body(feet: Vec2(400, floorY - 80))
        let quiet = drive(&soft, in: world, steps: 20) { _ in DuelInput(my: 1) }
        XCTAssertNotNil(quiet.first(.landed))
        XCTAssertNil(quiet.first(.launched))
        XCTAssertTrue(soft.grounded)
    }

    func testADivingBoardThrowsUpAndOutwardOnBothSidesOfAMap() throws {
        for mirror in [false, true] {
            let map = MapBuild.cached(.tableEdge, mirror: mirror)
            let world = World(map: map)
            let index = try XCTUnwrap(map.plankKinds.firstIndex(of: .spatula))
            let board = map.planks[index]
            let out: Double = mirror ? -1 : 1
            XCTAssertEqual(world.launch(from: .plank(index)), Vec2(out * 140, -600))
            var body = Body(feet: Vec2((board.a.x + board.b.x) / 2, board.a.y - 60))
            let results = drive(&body, in: world, steps: 20)
            XCTAssertNotNil(results.first(.launched))
            // Walking onto it from the table does not launch.
            var walker = standing(world, x: mirror ? board.b.x + 20 : board.a.x - 20, y: board.a.y)
            let walk = drive(&walker, in: world, steps: 8) { _ in DuelInput(mx: out) }
            XCTAssertNil(walk.first(.launched))
            XCTAssertEqual(walker.support, .plank(index))
        }
    }

    // MARK: Moving terrain

    func testATiltingPlateCarriesAndSlidesWhoeverStandsOnIt() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])   // plate 360...440 at floorY - 26
        let plate = 0
        var body = standing(world, x: 425, y: floorY - 26)
        XCTAssertEqual(body.support, .dynamic(plate))
        var slid = false
        for _ in 0..<45 {
            _ = world.advance(riders: [Rider(seat: 0, pos: body.pos, support: body.support)], dt: dt)
            _ = Movement.step(&body, input: .idle, params: MoveParams(), world: world, dt: dt)
            guard body.support == .dynamic(plate) else { break }
            // Carried: the feet stay on the plank line as it turns.
            let line = try XCTUnwrap(world.plank(.dynamic(plate)))
            XCTAssertEqual(body.feetY, line.y(at: body.pos.x), accuracy: 1e-6)
            if world.dyn.angle[plate] > T.slideAngle, body.vel.x > 0 { slid = true }
        }
        XCTAssertGreaterThan(world.dyn.angle[plate], T.slideAngle)
        XCTAssertTrue(slid)
        XCTAssertGreaterThan(body.pos.x, 430)
    }

    func testStandingOnADomeHoldsAtTheTopAndSlidesOffTheSide() throws {
        let world = flatRoom([.put(.colander, 400, on: floorY)])     // r 28, centre on the floor line
        var top = Body(feet: Vec2(400, floorY - 60))
        let results = drive(&top, in: world, steps: 30)
        XCTAssertEqual(results[try XCTUnwrap(results.first(.landed))].landedOn, .ball(0))
        XCTAssertTrue(top.grounded)
        XCTAssertEqual(top.support, .ball(0))
        XCTAssertEqual(top.pos.x, 400, accuracy: 1e-6)
        let ball = world.map.balls[0]
        XCTAssertEqual((top.pos + T.ballContactOffset).distance(to: ball.center), ball.radius + T.ballContactRadius, accuracy: 0.5)
        // A jump from the top is a ground jump.
        XCTAssertTrue(Movement.step(&top, input: DuelInput(jumpHeld: true, jumps: 1), params: MoveParams(), world: world, dt: dt).events.contains(.jumped))

        var side = Body(feet: Vec2(424, floorY - 60))
        drive(&side, in: world, steps: 60)
        XCTAssertGreaterThan(side.pos.x, 438)                         // it slid off to the right
        XCTAssertEqual(side.feetY, floorY, accuracy: 1e-6)
        XCTAssertEqual(side.support, .box(0))
    }

    func testALooseBallCarriesItsRiderAndBlocksAWalker() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY)])
        var d = world.dyn
        d.looseVel[0] = Vec2(60, 0)
        world.dyn = d
        var rider = Body(feet: Vec2(400, floorY - 34 - 2))
        drive(&rider, in: world, steps: 3)
        XCTAssertEqual(rider.support, .dynamic(0))
        let from = rider.pos.x
        _ = Movement.step(&rider, input: .idle, params: MoveParams(), world: world, dt: dt)
        XCTAssertGreaterThan(rider.pos.x, from)

        let still = flatRoom([.put(.apple, 400, on: floorY)])
        var walker = standing(still, x: 340)
        drive(&walker, in: still, steps: 30) { _ in DuelInput(mx: 1) }
        XCTAssertLessThan(walker.pos.x, 400 - 17)
        XCTAssertNil(still.ballTouch(center: walker.pos + T.ballContactOffset, radius: T.ballContactRadius - 0.5))
    }

    func testABrokenBridgeDropsWhoeverWasOnIt() throws {
        var world = room([.slab(0, floorY, 200, 360), .slab(300, floorY, 500, 360), .span(.cracker, 200, 300, floorY)])
        XCTAssertFalse(world.map.dynamic[0].canDrop)
        var body = standing(world, x: 250)
        XCTAssertEqual(body.support, .dynamic(0))
        var d = world.dyn
        d.hitPoints[0] = 0
        world.dyn = d
        _ = Movement.step(&body, input: .idle, params: MoveParams(), world: world, dt: dt)
        XCTAssertFalse(body.grounded)
        drive(&body, in: world, steps: 40)
        XCTAssertTrue(world.map.hasFallen(pos: body.pos))
    }

    func testSteamLiftsABody() throws {
        let world = room([.slab(0, floorY, 1200, 360), .put(.steamVent, 400, on: floorY)])
        let hazard = world.map.hazards[0]
        var on = world
        on.roundSteps = Int(T.steamWisps * T.stepRate) + 1
        XCTAssertEqual(hazard.state(roundSteps: on.roundSteps), .on)
        var body = standing(world, x: 400)
        drive(&body, in: on, steps: 4)
        XCTAssertFalse(body.grounded)
        XCTAssertEqual(body.vel.y, (T.gravity - T.steamLift) * dt * 4, accuracy: 1e-6)
        // Off phase: nothing.
        var off = world
        off.roundSteps = Int((T.steamWisps + T.steamOn) * T.stepRate) + 2
        body = standing(world, x: 400)
        drive(&body, in: off, steps: 4)
        XCTAssertTrue(body.grounded)
    }

    // MARK: The roll

    func testARollCoversAHundredAndFourAndKeepsPartOfItsSpeed() throws {
        // 520 u/s for 0.2 s since the playtest retune (it was 430 for 0.18 s, 77 u).
        let world = flatRoom()
        var body = standing(world, x: 300)
        let results = drive(&body, in: world, steps: 6) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(results.first(.rollStarted), 0)
        XCTAssertEqual(results.first(.rollEnded), 5)
        XCTAssertEqual(body.pos.x - 300, 104, accuracy: 1e-6)
        XCTAssertEqual(body.pos.x - 300, T.rollSpeed * T.rollTime, accuracy: 1e-6)
        XCTAssertEqual(body.vel.x, T.rollSpeed * T.rollExitFactor, accuracy: 1e-9)
        XCTAssertFalse(body.isRolling)
        XCTAssertEqual(results[0].rollPath.count, 2)
        XCTAssertFalse(results[0].rollWasAirborne)
        XCTAssertEqual(body.rollCharges, 0)
    }

    func testARollWithNoStickGoesTheWayTheBodyFaces() throws {
        let world = flatRoom()
        var body = standing(world, x: 300)
        body.facing = -1
        drive(&body, in: world, steps: 6) { _ in DuelInput(dodges: 1) }
        XCTAssertEqual(300 - body.pos.x, T.rollSpeed * T.rollTime, accuracy: 1e-6)
    }

    func testARollStopsAtABox() throws {
        let world = flatRoom([.put(.jar, 350, on: floorY)])           // 334...366
        var body = standing(world, x: 300)
        drive(&body, in: world, steps: 6) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(body.pos.x, 334 - T.bodyHalf.x, accuracy: 1e-6)
        XCTAssertNil(world.solidTouch(center: body.pos, half: T.bodyHalf))
    }

    func testTheRollChargeComesBackAfterTheCooldown() throws {
        let world = flatRoom()
        var body = standing(world, x: 300)
        var presses = 1
        drive(&body, in: world, steps: 10) { _ in DuelInput(dodges: presses) }
        presses = 2
        let early = drive(&body, in: world, steps: 10) { _ in DuelInput(dodges: presses) }
        XCTAssertNil(early.first(.rollStarted))
        drive(&body, in: world, steps: Int(T.rollCooldown * T.stepRate) - 20 + 1) { _ in DuelInput(dodges: presses) }
        XCTAssertEqual(body.rollCharges, 1)
        presses = 3
        XCTAssertTrue(Movement.step(&body, input: DuelInput(dodges: presses), params: MoveParams(), world: world, dt: dt).events.contains(.rollStarted))
    }

    func testOneRollPerTimeInTheAir() throws {
        let world = room([.slab(0, 2000, 1200, 2060)], size: Vec2(1200, 2100))
        var params = MoveParams()
        params.rollCharges = 2
        params.rollCooldown = 0.1
        var body = Body(feet: Vec2(300, 100))
        body.rollCharges = 2
        let first = drive(&body, in: world, steps: 8, params: params) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(first.first(.rollStarted), 0)
        XCTAssertTrue(first[0].rollWasAirborne)
        XCTAssertTrue(body.airRollUsed)
        // Gravity is off for the roll itself.
        var roller = Body(feet: Vec2(300, 100))
        drive(&roller, in: world, steps: 5) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(roller.feetY, 100, accuracy: 1e-9)
        drive(&body, in: world, steps: 10, params: params) { _ in DuelInput(dodges: 1) }
        XCTAssertGreaterThanOrEqual(body.rollCharges, 1)
        let second = drive(&body, in: world, steps: 6, params: params) { _ in DuelInput(mx: 1, dodges: 2) }
        XCTAssertNil(second.first(.rollStarted))
        // Landing gives it back.
        let fall = drive(&body, in: world, steps: 200, params: params) { _ in DuelInput(dodges: 2) }
        XCTAssertNotNil(fall.first(.landed))
        XCTAssertFalse(body.airRollUsed)
        XCTAssertTrue(Movement.step(&body, input: DuelInput(mx: 1, dodges: 3), params: params, world: world, dt: dt).events.contains(.rollStarted))
    }

    func testRollDirectionsSnapToEight() throws {
        XCTAssertNil(Movement.snapped(Vec2(0.1, 0.1)))
        XCTAssertTrue(Movement.snapped(Vec2(1, 0.2))!.isApproximatelyEqual(to: Vec2(1, 0), tolerance: 1e-9))
        XCTAssertTrue(Movement.snapped(Vec2(-0.2, -1))!.isApproximatelyEqual(to: Vec2(0, -1), tolerance: 1e-9))
        let diagonal = Movement.snapped(Vec2(0.7, -0.8))!
        XCTAssertTrue(diagonal.isApproximatelyEqual(to: Vec2(0.5.squareRoot(), -0.5.squareRoot()), tolerance: 1e-9))
    }

    // MARK: Perk switches

    func testPopUpToasterTurnsAGroundRollIntoALaunch() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.popUpRoll = true
        var body = standing(world, x: 300)
        let result = Movement.step(&body, input: DuelInput(dodges: 1), params: params, world: world, dt: dt)
        XCTAssertTrue(result.events.contains(.poppedUp))
        XCTAssertFalse(result.events.contains(.rollStarted))
        XCTAssertEqual(body.rollCharges, 0)
        var highest = body.feetY
        for _ in 0..<40 {
            _ = Movement.step(&body, input: DuelInput(dodges: 1), params: params, world: world, dt: dt)
            highest = min(highest, body.feetY)
        }
        XCTAssertEqual(floorY - highest, 136, accuracy: 2)
        // With the stick sideways it is still a roll.
        body = standing(world, x: 300)
        XCTAssertTrue(Movement.step(&body, input: DuelInput(mx: 1, dodges: 1), params: params, world: world, dt: dt).events.contains(.rollStarted))
    }

    func testNapkinGlideCapsTheFallWhileJumpIsHeld() throws {
        let world = room([.slab(0, 3000, 1200, 3060)], size: Vec2(1200, 3100))
        var params = MoveParams()
        params.glide = true
        var body = Body(feet: Vec2(300, 100))
        drive(&body, in: world, steps: 20, params: params) { _ in DuelInput(jumpHeld: true) }
        XCTAssertEqual(body.vel.y, T.glideFallSpeed, accuracy: 1e-9)
        drive(&body, in: world, steps: 10, params: params)
        XCTAssertGreaterThan(body.vel.y, T.glideFallSpeed)
    }

    func testSpongeSolesBounceOnAHardLandingWithJumpHeld() throws {
        let world = flatRoom()
        var params = MoveParams()
        params.pogo = true
        var body = Body(feet: Vec2(300, floorY - 80))
        let results = drive(&body, in: world, steps: 12, params: params) { _ in DuelInput(jumpHeld: true) }
        let landing = try XCTUnwrap(results.first(.landed))
        XCTAssertTrue(results[landing].events.contains(.pogoed))
        var check = Body(feet: Vec2(300, floorY - 80))
        drive(&check, in: world, steps: landing + 1, params: params) { _ in DuelInput(jumpHeld: true) }
        XCTAssertEqual(check.vel.y, -T.pogoFactor * T.jumpSpeed, accuracy: 1e-9)
        XCTAssertEqual(check.airJumpsLeft, 1)
        // A soft landing does not.
        var soft = Body(feet: Vec2(300, floorY - 8))
        XCTAssertNil(drive(&soft, in: world, steps: 12, params: params) { _ in DuelInput(jumpHeld: true) }.first(.pogoed))
    }

    func testSuctionCupsSlideDownAWallAndJumpOffIt() throws {
        let world = flatRoom([.slab(500, 0, 540, floorY)])            // a tall wall
        var params = MoveParams()
        params.wallGrip = true
        var body = Body(feet: Vec2(480, 120))
        drive(&body, in: world, steps: 20, params: params) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(body.onWall, 1)
        XCTAssertEqual(body.vel.y, T.wallSlideSpeed, accuracy: 1e-9)
        body.airJumpsLeft = 0
        let result = Movement.step(&body, input: DuelInput(mx: 1, jumpHeld: true, jumps: 1), params: params, world: world, dt: dt)
        XCTAssertTrue(result.events.contains(.wallJumped))
        XCTAssertLessThan(body.vel.x, 0)
        XCTAssertEqual(body.airJumpsLeft, 1)
        XCTAssertEqual(body.onWall, 0)
        // Without the perk the wall is just a wall.
        var plain = Body(feet: Vec2(480, 120))
        drive(&plain, in: world, steps: 6) { _ in DuelInput(mx: 1) }
        XCTAssertEqual(plain.onWall, 0)
        XCTAssertGreaterThan(plain.vel.y, T.wallSlideSpeed)
    }

    func testSuctionCupsHangUnderALedgeForThreeSeconds() throws {
        let world = flatRoom([.span(.shelf, 300, 500, floorY - 28 - 40)])    // 40 u over a standing head
        var params = MoveParams()
        params.ceilingGrip = true
        var body = standing(world, x: 400, params: params)
        let results = drive(&body, in: world, steps: 12, params: params) { _ in DuelInput(my: -1, jumpHeld: true, jumps: 1) }
        XCTAssertNotNil(results.first(.hung))
        XCTAssertTrue(body.hanging)
        XCTAssertEqual(body.pos.y - T.bodyHalf.y, floorY - 68, accuracy: 1e-6)
        let from = body.pos.x
        drive(&body, in: world, steps: 15, params: params) { _ in DuelInput(mx: 1, my: -1, jumps: 1) }
        XCTAssertTrue(body.hanging)
        XCTAssertEqual(body.vel.x, T.runSpeed * T.hangSpeedFactor, accuracy: 1e-9)
        XCTAssertGreaterThan(body.pos.x, from)
        drive(&body, in: world, steps: Int(T.hangMaxTime * T.stepRate), params: params) { _ in DuelInput(my: -1, jumps: 1) }
        XCTAssertFalse(body.hanging)
        // Stick down lets go at once.
        var other = standing(world, x: 400, params: params)
        drive(&other, in: world, steps: 12, params: params) { _ in DuelInput(my: -1, jumpHeld: true, jumps: 1) }
        XCTAssertTrue(other.hanging)
        _ = Movement.step(&other, input: DuelInput(my: 1, jumps: 1), params: params, world: world, dt: dt)
        XCTAssertFalse(other.hanging)
    }

    // MARK: Helpers for the simulation

    func testLaunchAndPlace() throws {
        let world = flatRoom()
        var body = standing(world, x: 300)
        Movement.launch(&body, velocity: Vec2(100, -2000))
        XCTAssertFalse(body.grounded)
        XCTAssertEqual(body.vel, Vec2(100, -T.maxBodySpeed))
        let warp = body.warp
        Movement.place(&body, feet: Vec2(500, 200))
        XCTAssertEqual(body.warp, warp + 1)
        XCTAssertEqual(body.vel, .zero)
        XCTAssertEqual(body.feetY, 200)
        XCTAssertEqual(body.rollCharges, 1)
    }

    func testBodyCodableRoundTrip() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 60)])
        var body = standing(world, x: 400, y: floorY - 60)
        drive(&body, in: world, steps: 7) { _ in DuelInput(mx: 1, jumpHeld: true, jumps: 1, dodges: 1) }
        let data = try JSONEncoder().encode(body)
        XCTAssertEqual(try JSONDecoder().decode(Body.self, from: data), body)
    }

    // MARK: Determinism

    func testTheSameInputsGiveBitIdenticalBodies() throws {
        func play(seed: UInt64, mirror: Bool) -> [Body] {
            let map = MapBuild.cached(.tableEdge, mirror: mirror)
            var world = World(map: map)
            var script = Script(state: seed)
            var body = Body(feet: map.spawns[0])
            var input = DuelInput()
            var trail: [Body] = []
            for step in 0..<900 {
                if step % 7 == 0 {
                    input.mx = script.next() < 0.2 ? 0 : (script.next() * 2 - 1)
                    input.my = script.next() < 0.7 ? 0 : (script.next() * 2 - 1)
                    input.jumpHeld = script.next() < 0.5
                    if script.next() < 0.35 { input.jumps += 1 }
                    if script.next() < 0.1 { input.dodges += 1 }
                }
                world.roundSteps = step
                _ = world.advance(riders: [Rider(seat: 0, pos: body.pos, support: body.support, drive: input.mx * T.runSpeed)], dt: dt)
                _ = Movement.step(&body, input: input, params: MoveParams(), world: world, dt: dt)
                if map.hasFallen(pos: body.pos) { Movement.place(&body, feet: map.spawns[step % 4]) }
                XCTAssertTrue(body.pos.isFinite && body.vel.isFinite)
                trail.append(body)
            }
            return trail
        }
        for seed in [1, 2, 3] as [UInt64] {
            let a = play(seed: seed, mirror: seed == 2), b = play(seed: seed, mirror: seed == 2)
            XCTAssertEqual(a, b)
            // The script really moved it about.
            XCTAssertGreaterThan(Set(a.map { Int($0.pos.x / 20) }).count, 5)
        }
    }

    // MARK: Air-aim hover

    func testAimingOnTheWayDownHoversForAMoment() throws {
        let world = room([.slab(0, 3000, 1200, 3060)], size: Vec2(1200, 3100))
        func fall(_ input: DuelInput, steps: Int, params: MoveParams = MoveParams()) -> Body {
            var body = Body(feet: Vec2(300, 100))
            body.vel.y = 1      // just past the top of a jump
            drive(&body, in: world, steps: steps, params: params) { _ in input }
            return body
        }
        let plain = fall(DuelInput(), steps: 12)
        let aiming = fall(DuelInput(aim: Vec2(1, 0), fire: true), steps: 12)
        // Half gravity for 12 steps: about half as far and half as fast.
        XCTAssertEqual(aiming.vel.y - 1, (plain.vel.y - 1) * T.airAimHoverGravity, accuracy: 1e-6)
        XCTAssertEqual(aiming.feetY - 100, (plain.feetY - 100) * T.airAimHoverGravity, accuracy: 1)
        XCTAssertEqual(aiming.hoverTime, 12 * dt, accuracy: 1e-9)
        // The budget runs out at 0.45 s (14 steps), then gravity is full again.
        var long = fall(DuelInput(aim: Vec2(1, 0), fire: true), steps: 14)
        XCTAssertEqual(long.hoverTime, 14 * dt, accuracy: 1e-9)
        let before = long.vel.y
        drive(&long, in: world, steps: 1) { _ in DuelInput(aim: Vec2(1, 0), fire: true) }
        XCTAssertEqual(long.vel.y - before, T.gravity * dt, accuracy: 1e-9)

        // Not while rising, holding the stick down, gliding, frozen or in the countdown.
        var rising = Body(feet: Vec2(300, 2000))
        rising.vel.y = -300
        drive(&rising, in: world, steps: 5) { _ in DuelInput(aim: Vec2(1, 0), fire: true) }
        XCTAssertEqual(rising.hoverTime, 0)
        XCTAssertEqual(fall(DuelInput(my: 1, aim: Vec2(1, 0), fire: true), steps: 10).hoverTime, 0, "fast fall")
        var glide = MoveParams()
        glide.glide = true
        XCTAssertEqual(fall(DuelInput(jumpHeld: true, aim: Vec2(1, 0), fire: true), steps: 10, params: glide).hoverTime, 0)
        var still = MoveParams()
        still.canMove = false
        XCTAssertEqual(fall(DuelInput(aim: Vec2(1, 0), fire: true), steps: 10, params: still).hoverTime, 0)
        // Not while knocked back: a hit figure falls as hit.
        var hit = Body(feet: Vec2(300, 100))
        hit.vel.y = 1
        hit.stun = 1
        drive(&hit, in: world, steps: 10) { _ in DuelInput(aim: Vec2(1, 0), fire: true) }
        XCTAssertEqual(hit.hoverTime, 0, "in hitstun")
    }

    func testTheHoverComesBackOnLandingAndRidesOnTheWire() throws {
        let world = flatRoom()
        var body = standing(world, x: 400)
        var jump = 1
        // Jump, aim on the way down, land: the budget is spent and then back.
        drive(&body, in: world, steps: 12) { _ in DuelInput(jumpHeld: true, jumps: jump) }
        drive(&body, in: world, steps: 6) { _ in DuelInput(jumps: jump, aim: Vec2(1, 0), fire: true) }
        XCTAssertGreaterThan(body.hoverTime, 0)
        let wire = PerkDuel.wire(body)
        XCTAssertEqual(wire.count, 17)
        XCTAssertEqual(try XCTUnwrap(PerkDuel.body(wire: wire)).hoverTime, body.hoverTime, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(PerkDuel.body(wire: Array(wire.prefix(16)))).hoverTime, 0, "an older list reads as none used")
        let results = drive(&body, in: world, steps: 40) { _ in DuelInput(jumps: jump, aim: Vec2(1, 0), fire: true) }
        XCTAssertNotNil(results.first(.landed))
        XCTAssertEqual(body.hoverTime, 0)
        jump = 2
        drive(&body, in: world, steps: 1) { _ in DuelInput(jumpHeld: true, jumps: jump) }
        XCTAssertFalse(body.grounded)
    }

    func testAHoveringJumpStaysUpLonger() throws {
        // A full jump with the aim thumb down from the start lands later than a plain one, and peaks the same.
        let world = flatRoom()
        func airTime(fire: Bool) -> (steps: Int, peak: Double) {
            var body = standing(world, x: 400)
            var peak = body.feetY
            for step in 0..<60 {
                let r = Movement.step(&body, input: DuelInput(jumpHeld: true, jumps: 1, aim: Vec2(1, -1), fire: fire),
                                      params: MoveParams(), world: world, dt: dt)
                peak = min(peak, body.feetY)
                if r.events.contains(.landed) { return (step + 1, floorY - peak) }
            }
            return (99, floorY - peak)
        }
        let plain = airTime(fire: false), hover = airTime(fire: true)
        XCTAssertEqual(hover.peak, plain.peak, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(hover.steps - plain.steps, 3, "\(plain) \(hover)")
    }

    // MARK: Ledge assist

    func testARunningJumpJustShortOfABoxTopIsPoppedUpOntoIt() throws {
        // A box 80 u tall: 8 u over the top of a full jump.
        for (height, lands) in [(80.0, true), (82.0, true), (86.0, false)] {
            let world = flatRoom([.slab(500, floorY - height, 640, floorY)])
            var body = standing(world, x: 380)
            var jumps = 0
            var assisted = false, onTop = false
            for _ in 0..<40 {
                if body.grounded, body.feetY == floorY, body.pos.x >= 436 { jumps = 1 }
                let r = Movement.step(&body, input: DuelInput(mx: 1, jumpHeld: true, jumps: jumps), params: MoveParams(),
                                      world: world, dt: dt)
                if r.events.contains(.ledgeAssisted) { assisted = true }
                if body.grounded, abs(body.feetY - (floorY - height)) < 1e-6 { onTop = true }
            }
            XCTAssertEqual(onTop, lands, "height \(height)")
            XCTAssertEqual(assisted, lands, "height \(height)")
            XCTAssertNil(world.solidTouch(center: body.pos, half: T.bodyHalf).flatMap { $0.depth > 0.5 ? $0 : nil })
        }
    }

    func testTheBoxAssistNeedsASlowFall() throws {
        let world = flatRoom([.slab(500, floorY - 80, 640, floorY)])
        for (fall, pops) in [(100.0, true), (-200.0, true), (500.0, false)] {
            var body = Body(feet: Vec2(487, floorY - 80 + 8))
            body.vel = Vec2(165, fall)
            let r = drive(&body, in: world, steps: 1) { _ in DuelInput(mx: 1) }
            XCTAssertEqual(r[0].events.contains(.ledgeAssisted), pops, "vy \(fall)")
        }
    }

    func testFallingJustShortOfAPlankEndLandsOnIt() throws {
        let world = flatRoom([.span(.shelf, 500, 600, floorY - 60)])
        let line = floorY - 60
        // Arriving from the left with the feet 7 u under the line, falling slowly: up onto it.
        var body = Body(feet: Vec2(484, line + 7))
        body.vel = Vec2(165, 60)
        let r = drive(&body, in: world, steps: 3) { _ in DuelInput(mx: 1) }
        XCTAssertNotNil(r.first(.ledgeAssisted))
        XCTAssertTrue(body.grounded)
        XCTAssertEqual(body.feetY, line, accuracy: 1e-6)
        XCTAssertEqual(body.support, .plank(0))
        // Too far under, holding down, or already under the plank (not arriving from its end): falls past.
        for (feet, input, x) in [(line + 14, DuelInput(mx: 1), 484.0), (line + 7, DuelInput(mx: 1, my: 1), 484),
                                 (line + 7, DuelInput(mx: 1), 520)] {
            var b = Body(feet: Vec2(x, feet))
            b.vel = Vec2(165, 60)
            let rr = drive(&b, in: world, steps: 3) { _ in input }
            XCTAssertNil(rr.first(.ledgeAssisted), "\(feet) \(input.my) \(x)")
            XCTAssertFalse(b.grounded)
        }
        // Rising under it passes up through, as before.
        var riser = Body(feet: Vec2(484, line + 7))
        riser.vel = Vec2(165, -200)
        let up = drive(&riser, in: world, steps: 2) { _ in DuelInput(mx: 1) }
        XCTAssertNil(up.first(.ledgeAssisted))
        XCTAssertLessThan(riser.feetY, line)
    }

    func testDroppingThroughAPlankIsNotCaughtByTheAssist() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 60)])
        var body = standing(world, x: 445, y: floorY - 60)
        // Down to drop, then run right off the end while falling: no pop back up.
        let results = drive(&body, in: world, steps: 30) { k in DuelInput(mx: k < 2 ? 0 : 1, my: k < 2 ? 1 : 0) }
        XCTAssertNotNil(results.first(.dropped))
        XCTAssertNil(results.first(.ledgeAssisted))
        XCTAssertEqual(body.feetY, floorY, accuracy: 1e-9)
    }

    // MARK: The dash in the air

    func testAnAirRollKeepsLessSpeedThanAGroundRoll() throws {
        let world = room([.slab(0, 2000, 1200, 2060)], size: Vec2(1200, 2100))
        var air = Body(feet: Vec2(300, 100))
        air.rollCharges = 1
        drive(&air, in: world, steps: 6) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(air.vel.x, T.rollSpeed * T.airRollExitFactor, accuracy: 1e-9)
        XCTAssertLessThan(air.vel.x, T.runSpeed * 1.3, "an air dash does not fling the figure away")
        let floor = flatRoom()
        var ground = standing(floor, x: 300)
        drive(&ground, in: floor, steps: 6) { _ in DuelInput(mx: 1, dodges: 1) }
        XCTAssertEqual(ground.vel.x, T.rollSpeed * T.rollExitFactor, accuracy: 1e-9)
    }

    func testABodyNeverEndsAStepInsideABoxOnTableEdge() throws {
        let map = MapBuild.cached(.tableEdge, mirror: false)
        let world = World(map: map)
        var script = Script(state: 99)
        var body = Body(feet: map.spawns[0])
        var input = DuelInput()
        for step in 0..<1500 {
            if step % 5 == 0 {
                input.mx = script.next() * 2 - 1
                input.my = script.next() < 0.8 ? 0 : 1
                input.jumpHeld = script.next() < 0.6
                if script.next() < 0.4 { input.jumps += 1 }
                if script.next() < 0.15 { input.dodges += 1 }
            }
            _ = Movement.step(&body, input: input, params: MoveParams(), world: world, dt: dt)
            if map.hasFallen(pos: body.pos) { Movement.place(&body, feet: map.spawns[step % 4]) }
            if let touch = world.solidTouch(center: body.pos, half: T.bodyHalf) {
                XCTAssertLessThan(touch.depth, 0.5, "step \(step) at \(body.pos)")
            }
        }
    }
}
