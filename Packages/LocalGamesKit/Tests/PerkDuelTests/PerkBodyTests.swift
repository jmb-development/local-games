import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The body family alone (spec 5.3, ids 20 to 29): each perk's exact numbers on the practice map, and its stack limit.
final class PerkBodyTests: XCTestCase {
    typealias Stats = PerkDuel.Stats

    private func stats(_ perks: [Perk]) -> Stats { Stats(perks: perks) }

    /// Steps the match with seat `seat` held on `input` (others idle).
    private func hold(_ s: inout PerkDuel.State, _ seat: Int, _ input: DuelInput, steps: Int) {
        simulate(&s, steps: steps) { state, _ in control(&state, seat, input) }
    }

    // MARK: 20 Second Helping

    func testSecondHelping() {
        XCTAssertEqual(Perk.secondHelping.maxStacks, 3)
        XCTAssertEqual(Perk.secondHelping.kind, .stat)
        let one = stats([.secondHelping])
        XCTAssertEqual(one.maxHP, 130, accuracy: 1e-9)
        XCTAssertEqual(one.weight, 1.1, accuracy: 1e-9)
        let three = stats([.secondHelping, .secondHelping, .secondHelping])
        XCTAssertEqual(three.maxHP, 190, accuracy: 1e-9)
        XCTAssertEqual(three.weight, 1.3, accuracy: 1e-9)

        let s = combatState(perks: [[.secondHelping]])
        XCTAssertEqual(s.fighters[0].hp, 130, accuracy: 1e-9, "starts the round at the new maximum")
    }

    // MARK: 21 Sugar Rush

    func testSugarRush() {
        XCTAssertEqual(Perk.sugarRush.maxStacks, 3)
        let one = stats([.sugarRush])
        XCTAssertEqual(one.runMul, 1.15, accuracy: 1e-9)
        XCTAssertEqual(one.airAccelMul, 1.2, accuracy: 1e-9)
        let two = stats([.sugarRush, .sugarRush])
        XCTAssertEqual(two.runMul, 1.15 * 1.15, accuracy: 1e-9)
        XCTAssertEqual(two.airAccelMul, 1.2 * 1.2, accuracy: 1e-9)

        var s = combatState(perks: [[.sugarRush]])
        stand(&s, 0, x: 60, y: practiceFloor)
        hold(&s, 0, DuelInput(mx: 1), steps: 20)
        XCTAssertEqual(s.fighters[0].body.vel.x, T.runSpeed * 1.15, accuracy: 1e-6, "runs at 172.5 u/s")
        XCTAssertEqual(one.moveParams(seat: 0, status: .init()).airAccel, T.airAccel * 1.2, accuracy: 1e-9)
    }

    // MARK: 22 Jumping Bean

    func testJumpingBean() {
        XCTAssertEqual(Perk.jumpingBean.maxStacks, 2)
        let one = stats([.jumpingBean])
        XCTAssertEqual(one.airJumps, T.airJumps + 1)
        XCTAssertEqual(one.jumpMul, 1.04, accuracy: 1e-9)
        let two = stats([.jumpingBean, .jumpingBean])
        XCTAssertEqual(two.airJumps, T.airJumps + 2)
        XCTAssertEqual(two.jumpMul, 1.04 * 1.04, accuracy: 1e-9)
        XCTAssertEqual(one.moveParams(seat: 0, status: .init()).jumpSpeed, T.jumpSpeed * 1.04, accuracy: 1e-9)

        // A ground jump and two air jumps, and no fourth.
        var s = combatState(perks: [[.jumpingBean]])
        stand(&s, 0, x: 100, y: practiceFloor)
        var airJumpsUsed = 0
        var lastLeft = s.fighters[0].body.airJumpsLeft
        var top = s.fighters[0].body.pos.y
        simulate(&s, steps: 30) { state, k in
            let presses = min(k / 6 + 1, 4)    // a press every 6 steps, four in all
            control(&state, 0, DuelInput(jumpHeld: true, jumps: presses))
            let left = state.fighters[0].body.airJumpsLeft
            if left < lastLeft { airJumpsUsed += lastLeft - left }
            lastLeft = left
            top = min(top, state.fighters[0].body.pos.y)
        }
        XCTAssertEqual(airJumpsUsed, 2, "two air jumps, and the fourth press does nothing")
        XCTAssertEqual(s.fighters[0].body.airJumpsLeft, 0)
        XCTAssertLessThan(top, practiceFloor - 14 - 125, "three jumps climb higher than the base best of 125 u")
    }

    // MARK: 23 Suction Cups

    func testSuctionCupsWallSlideAndWallJump() {
        XCTAssertEqual(Perk.suctionCups.maxStacks, 1)
        let st = stats([.suctionCups])
        XCTAssertTrue(st.wallGrip)
        XCTAssertTrue(st.ceilingGrip)
        XCTAssertFalse(stats([]).wallGrip)

        // The practice map's left wall runs from y 140 down to the floor at x 0. Start in the air next to it.
        var s = combatState(perks: [[.suctionCups]])
        s.fighters[0].body.pos = Vec2(10.5, 200)
        s.fighters[0].body.vel = Vec2(0, 300)
        s.fighters[0].body.grounded = false
        s.fighters[0].body.support = nil
        s.fighters[0].body.airJumpsLeft = 0
        simulate(&s, steps: 6) { state, _ in control(&state, 0, DuelInput(mx: -1)) }
        XCTAssertEqual(s.fighters[0].body.onWall, -1)
        XCTAssertLessThanOrEqual(s.fighters[0].body.vel.y, T.wallSlideSpeed + 1e-9, "slides at 50 u/s at most")
        XCTAssertGreaterThan(s.fighters[0].body.vel.y, 0)

        // A jump from the wall pushes away and up, and gives the air jump back.
        simulate(&s, steps: 1) { state, _ in control(&state, 0, DuelInput(mx: -1, jumpHeld: true, jumps: 1)) }
        let v = s.fighters[0].body.vel
        XCTAssertEqual(v.x, T.wallJumpAway, accuracy: 60, "pushed away from the wall (air accel pulls back a little)")
        XCTAssertLessThan(v.y, -T.wallJumpUp + 60)
        XCTAssertEqual(s.fighters[0].body.airJumpsLeft, T.airJumps)

        // Without the perk the same press against the wall falls at the normal rate.
        var plain = combatState()
        plain.fighters[0].body.pos = Vec2(10.5, 200)
        plain.fighters[0].body.vel = Vec2(0, 300)
        plain.fighters[0].body.grounded = false
        plain.fighters[0].body.support = nil
        simulate(&plain, steps: 6) { state, _ in control(&state, 0, DuelInput(mx: -1)) }
        XCTAssertEqual(plain.fighters[0].body.onWall, 0)
        XCTAssertGreaterThan(plain.fighters[0].body.vel.y, 300)
    }

    func testSuctionCupsHangUnderALedge() {
        // The practice shelf (a ledge plank at y 280, x 460...560) is 60 u above the floor: jump into it holding up.
        var s = combatState(perks: [[.suctionCups]])
        stand(&s, 0, x: 490, y: practiceFloor)
        var hungAt: Int?
        simulate(&s, steps: 20) { state, k in
            control(&state, 0, DuelInput(my: -1, jumpHeld: true, jumps: 1))
            if hungAt == nil, state.fighters[0].body.hanging { hungAt = k }
        }
        XCTAssertNotNil(hungAt, "hangs under the shelf")
        XCTAssertTrue(s.fighters[0].body.hanging)
        XCTAssertEqual(s.fighters[0].body.vel.y, 0, accuracy: 1e-9)
        // Moving along it goes at 60% of run speed.
        simulate(&s, steps: 15) { state, _ in control(&state, 0, DuelInput(mx: 1, my: -1, jumpHeld: true, jumps: 1)) }
        XCTAssertTrue(s.fighters[0].body.hanging)
        XCTAssertEqual(s.fighters[0].body.vel.x, T.runSpeed * T.hangSpeedFactor, accuracy: 1e-6)
        // Let go with down.
        simulate(&s, steps: 2) { state, _ in control(&state, 0, DuelInput(my: 1, jumps: 1)) }
        XCTAssertFalse(s.fighters[0].body.hanging)

        // Without the perk the same jump does not hang.
        var plain = combatState()
        stand(&plain, 0, x: 490, y: practiceFloor)
        var everHung = false
        simulate(&plain, steps: 20) { state, _ in
            control(&state, 0, DuelInput(my: -1, jumpHeld: true, jumps: 1))
            if state.fighters[0].body.hanging { everHung = true }
        }
        XCTAssertFalse(everHung)
    }

    // MARK: 24 Cast Iron Pan

    func testCastIronPan() {
        XCTAssertEqual(Perk.castIronPan.maxStacks, 1)
        XCTAssertEqual(Perk.castIronPan.kind, .tradeoff)
        XCTAssertNotNil(Perk.castIronPan.downside)
        let st = stats([.castIronPan])
        XCTAssertEqual(st.weight, 2, accuracy: 1e-9)
        XCTAssertEqual(st.jumpMul, 0.92, accuracy: 1e-9)
        XCTAssertEqual(st.gravityMul, 1.15, accuracy: 1e-9)
        XCTAssertEqual(st.stompLevel, 1, "the pan's stomp, run from stompLevel")
        // With Second Helping the pan doubles the heavier weight.
        XCTAssertEqual(stats([.castIronPan, .secondHelping]).weight, 2.2, accuracy: 1e-9)
        let p = st.moveParams(seat: 0, status: .init())
        XCTAssertEqual(p.jumpSpeed, T.jumpSpeed * 0.92, accuracy: 1e-9)
        XCTAssertEqual(p.gravity, T.gravity * 1.15, accuracy: 1e-9)

        // Half the knockback from the same hit.
        func shove(_ perks: [Perk]) -> Vec2 {
            var s = combatState(perks: [perks, []])
            stand(&s, 0, x: 100, y: practiceFloor)
            PerkDuel.hurt(&s, 0, Hit(source: .pea, shooter: 1, amount: 18, dir: Vec2(1, 0), knock: T.knockback))
            return s.fighters[0].body.vel
        }
        let plain = shove([])
        let pan = shove([.castIronPan])
        XCTAssertGreaterThan(plain.x, 0)
        XCTAssertEqual(pan.x, plain.x / 2, accuracy: 1e-6)
    }

    // MARK: 25 Pop-Up Toaster

    func testPopUpToaster() {
        XCTAssertEqual(Perk.popUpToaster.maxStacks, 1)
        XCTAssertTrue(stats([.popUpToaster]).popUpRoll)

        var s = combatState(perks: [[.popUpToaster], []])
        stand(&s, 0, x: 100, y: practiceFloor)
        let startY = s.fighters[0].body.pos.y
        simulate(&s, steps: 1) { state, _ in control(&state, 0, DuelInput(dodges: 1)) }
        let f = s.fighters[0]
        XCTAssertFalse(f.body.grounded)
        XCTAssertFalse(f.body.isRolling, "a launch, not a roll")
        XCTAssertEqual(f.body.vel.y, -T.popUpSpeed + T.gravity * dt, accuracy: 1e-6, "640 u/s up, less one step of gravity")
        XCTAssertEqual(f.body.rollCharges, 0, "uses the roll charge")
        XCTAssertEqual(f.untouchable, 0.3, accuracy: 1e-9, "untouchable for 0.3 s")
        XCTAssertTrue(s.pops.contains { $0.kind == .launch })
        XCTAssertEqual(PerkDuel.hurt(&s, 0, Hit(source: .pea, shooter: 1, amount: 18, dir: Vec2(1, 0), knock: 250)), .ignored)

        // Peak about 136 u above the start.
        var top = startY
        simulate(&s, steps: 30) { state, _ in top = min(top, state.fighters[0].body.pos.y) }
        XCTAssertEqual(startY - top, 136, accuracy: 4)
        // Untouchable for 0.3 s only.
        XCTAssertEqual(s.fighters[0].untouchable, 0)

        // With the stick to the side it is an ordinary roll.
        var side = combatState(perks: [[.popUpToaster]])
        stand(&side, 0, x: 100, y: practiceFloor)
        simulate(&side, steps: 1) { state, _ in control(&state, 0, DuelInput(mx: 1, dodges: 1)) }
        XCTAssertTrue(side.fighters[0].body.isRolling)
        XCTAssertEqual(side.fighters[0].untouchable, 0)
    }

    // MARK: 26 Salad Spinner

    func testSaladSpinner() {
        XCTAssertEqual(Perk.saladSpinner.maxStacks, 2)

        /// The peas a finished roll makes, as launched (before they fly).
        func ring(_ copies: Int) -> [Shot] {
            var s = combatState(perks: [Array(repeating: Perk.saladSpinner, count: copies)])
            stand(&s, 0, x: 100, y: practiceFloor)
            var result = MoveResult()
            result.events = [.rollEnded]
            PerkDuel.BodyPerks.onMove(&s, 0, s.fighters[0].stats, result)
            return s.spawned
        }
        // In play: a roll to the right ends 0.18 s later with a ring in the air.
        var played = combatState(perks: [[.saladSpinner]])
        stand(&played, 0, x: 100, y: practiceFloor)
        var ringAt: Int?
        simulate(&played, steps: 10) { state, k in
            control(&state, 0, DuelInput(mx: 1, dodges: 1))
            if ringAt == nil, state.shots.contains(where: { $0.owner == 0 }) { ringAt = k }
        }
        XCTAssertEqual(ringAt, 6, "the roll ends on its sixth step and the ring leaves then")
        XCTAssertEqual(played.fighters[0].flickCount, 0, "not a flick")
        // No ring without a roll ending.
        var idle = combatState(perks: [[.saladSpinner]])
        simulate(&idle, steps: 10)
        XCTAssertTrue(idle.shots.isEmpty)

        let one = ring(1)
        XCTAssertEqual(one.count, 6)
        for shot in one {
            XCTAssertEqual(shot.damage, T.damage * 0.4, accuracy: 1e-9, "40% damage")
            XCTAssertEqual(shot.vel.length, T.shotSpeed * 0.8, accuracy: 1e-6, "speed x0.8")
            XCTAssertEqual(shot.gen, 1)
            XCTAssertEqual(shot.splitPieces, 0)
        }
        XCTAssertEqual(Set(one.map(\.volley)).count, 1, "one volley")
        // Evenly round the fighter: 60 degrees apart, the first straight up.
        let angles = one.map { Int(($0.vel.angle * 180 / .pi).rounded()) }.map { ($0 + 360) % 360 }.sorted()
        XCTAssertEqual(angles, [30, 90, 150, 210, 270, 330])
        XCTAssertEqual(ring(2).count, 8)
    }

    // MARK: 27 Soap Bubble

    func testSoapBubbleBlocksAndFloats() {
        XCTAssertEqual(Perk.soapBubble.maxStacks, 2)
        XCTAssertEqual(stats([.soapBubble]).shields, 1)
        XCTAssertEqual(stats([.soapBubble, .soapBubble]).shields, 2)

        var s = combatState(perks: [[.soapBubble], []])
        XCTAssertEqual(s.fighters[0].shield, 1, "one bubble a round")

        // Falls at most 60% of the normal top speed inside the bubble.
        s.fighters[0].body.pos = Vec2(100, -400)
        s.fighters[0].body.grounded = false
        s.fighters[0].body.support = nil
        var fastest = 0.0
        simulate(&s, steps: 40) { state, _ in fastest = max(fastest, state.fighters[0].body.vel.y) }
        XCTAssertEqual(fastest, T.maxFall * 0.6, accuracy: 1e-6)

        // A hit is blocked, nothing is lost, and the bubble is gone.
        var t = combatState(perks: [[.soapBubble], []])
        stand(&t, 0, x: 100, y: practiceFloor)
        XCTAssertEqual(PerkDuel.hurt(&t, 0, Hit(source: .pea, shooter: 1, amount: 18, dir: Vec2(1, 0), knock: 250)), .blocked)
        XCTAssertEqual(t.fighters[0].hp, 100, accuracy: 1e-9)
        XCTAssertEqual(t.fighters[0].shield, 0)
        var params = t.fighters[0].stats.moveParams(seat: 0, status: t.fighters[0].status)
        PerkDuel.BodyPerks.adjustMove(t, 0, t.fighters[0].stats, &params)
        XCTAssertEqual(params.maxFall, T.maxFall, accuracy: 1e-9, "no float once the bubble is gone")
    }

    func testSoapBubblePopPushesRivalPeasAway() {
        var s = combatState(perks: [[.soapBubble], []])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 300, y: practiceFloor)
        let me = s.fighters[0].body.pos
        // A rival pea 40 u to the right, drifting toward the fighter, and one 80 u away (out of reach).
        var near = PerkDuel.makeShot(s, 1, stats: Stats(), aim: Vec2(-1, 0), power: 0.2, from: me + Vec2(40, -20), gen: 0)
        near.vel = Vec2(-60, 0)
        var far = near
        far.pos = me + Vec2(80, -20)
        PerkDuel.spawnShot(&s, near)
        PerkDuel.spawnShot(&s, far)
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(PerkDuel.hurt(&s, 0, Hit(source: .burst, shooter: 1, amount: 9, dir: Vec2(-1, 0), knock: 100)), .blocked)
        simulate(&s, steps: 1)
        let peas = s.shots.filter { $0.owner == 1 }.sorted { $0.pos.x < $1.pos.x }
        XCTAssertEqual(peas.count, 2)
        XCTAssertEqual(peas[0].vel.length, 300, accuracy: 1e-6, "the near pea is pushed away at 300 u/s")
        XCTAssertGreaterThan(peas[0].vel.x, 0)
        XCTAssertLessThan(peas[1].vel.x, 0, "the far pea is untouched")
        // The pop happens once.
        let after = s.shots.first { $0.id == peas[0].id }!.vel
        simulate(&s, steps: 1)
        if let again = s.shots.first(where: { $0.id == peas[0].id }) {
            XCTAssertLessThan(abs(again.vel.x - after.x), 1e-6)
        }
    }

    func testBubbleFallAdjustmentIsSharedWithThePhones() {
        let counts = PerkDuel.PerkCounts([.soapBubble])
        var params = MoveParams()
        PerkDuel.BodyPerks.adjust(&params, counts: counts, bubbleUp: true)
        XCTAssertEqual(params.maxFall, T.maxFall * 0.6, accuracy: 1e-9)
        var plain = MoveParams()
        PerkDuel.BodyPerks.adjust(&plain, counts: PerkDuel.PerkCounts([.soapBubble]), bubbleUp: false)
        XCTAssertEqual(plain.maxFall, T.maxFall, accuracy: 1e-9)
    }

    // MARK: 28 Napkin Glide

    func testNapkinGlide() {
        XCTAssertEqual(Perk.napkinGlide.maxStacks, 1)
        XCTAssertTrue(stats([.napkinGlide]).glide)

        func fall(_ perks: [Perk], held: Bool) -> (speed: Double, gliding: Bool) {
            var s = combatState(perks: [perks])
            s.fighters[0].body.pos = Vec2(100, -300)
            s.fighters[0].body.grounded = false
            s.fighters[0].body.support = nil
            var fastest = 0.0
            simulate(&s, steps: 30) { state, _ in
                control(&state, 0, DuelInput(jumpHeld: held))
                fastest = max(fastest, state.fighters[0].body.vel.y)
            }
            let flags = PerkDuel.publicView(s).fighters[0].flags ?? 0
            return (fastest, flags & PerkDuel.FighterFlag.gliding != 0)
        }
        let glide = fall([.napkinGlide], held: true)
        XCTAssertEqual(glide.speed, T.glideFallSpeed, accuracy: 1e-6, "floats down at 90 u/s")
        XCTAssertTrue(glide.gliding, "the snapshot says so")
        let letGo = fall([.napkinGlide], held: false)
        XCTAssertGreaterThan(letGo.speed, 300)
        XCTAssertFalse(letGo.gliding)
        XCTAssertGreaterThan(fall([], held: true).speed, 300)
    }

    // MARK: 29 Panic Pickle

    func testPanicPickle() {
        XCTAssertEqual(Perk.panicPickle.maxStacks, 1)

        var s = combatState(players: 3, perks: [[.panicPickle], [], []])
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 260, y: practiceFloor)     // 60 u away: in reach
        stand(&s, 2, x: 420, y: practiceFloor)     // 220 u away: out of reach
        // A rival pea 50 u to the left of the fighter, flying toward it.
        let me = s.fighters[0].body.pos
        var pea = PerkDuel.makeShot(s, 1, stats: Stats(), aim: Vec2(1, 0), power: 1, from: me + Vec2(-50, -10), gen: 0)
        pea.vel = Vec2(400, -50)
        PerkDuel.spawnShot(&s, pea)
        PerkDuel.flushSpawned(&s)

        // A hit that leaves 40 health does nothing yet.
        PerkDuel.hurt(&s, 0, Hit(source: .contact, shooter: 1, amount: 60, dir: .zero))
        XCTAssertFalse(s.fighters[0].bodyData.panicUsed)
        XCTAssertEqual(s.fighters[1].body.vel, .zero)

        // One that takes it to 30% does.
        PerkDuel.hurt(&s, 0, Hit(source: .contact, shooter: 1, amount: 10, dir: .zero))
        XCTAssertTrue(s.fighters[0].bodyData.panicUsed)
        XCTAssertTrue(s.pops.contains { $0.kind == .panic })
        let v = s.fighters[1].body.vel
        XCTAssertEqual(v.length, 480, accuracy: 1e-6, "knocked 480 u/s")
        XCTAssertGreaterThan(v.x, 0, "outward")
        XCTAssertLessThan(v.y, 0, "and off the floor")
        XCTAssertEqual(s.fighters[1].hp, 100, accuracy: 1e-9, "no damage")
        XCTAssertEqual(s.fighters[2].body.vel, .zero, "out of reach")
        let turned = s.shots.first { $0.id == pea.id || $0.pos == pea.pos }!
        XCTAssertEqual(turned.owner, 0, "the pea is the fighter's now")
        XCTAssertEqual(turned.gen, 1)
        XCTAssertEqual(turned.vel, Vec2(-400, 50))

        // Once a round.
        s.fighters[1].body.vel = .zero
        stand(&s, 1, x: 260, y: practiceFloor)
        PerkDuel.hurt(&s, 0, Hit(source: .contact, shooter: 1, amount: 5, dir: .zero))
        XCTAssertEqual(s.fighters[1].body.vel, .zero)
        PerkDuel.startRound(&s)
        XCTAssertFalse(s.fighters[0].bodyData.panicUsed, "ready again next round")
    }

    func testPanicPickleMovesLooseBodiesAndGoesOffAfterAFall() {
        var s = combatState(perks: [[.panicPickle]])
        // On the practice shelf next to the apple.
        stand(&s, 0, x: 475, y: 280)
        let map = s.mapBuild
        let apple = map.dynamic.indices.first { map.dynamic[$0].isLoose }!
        // Health left low by something other than a hurt (a fall sets it directly): the next step blasts.
        s.fighters[0].hp = 25
        simulate(&s, steps: 1)
        XCTAssertTrue(s.fighters[0].bodyData.panicUsed)
        XCTAssertGreaterThan(s.dyn.looseVel[apple].x, 100, "the apple is sent away")
        XCTAssertEqual(s.dyn.lastPushedBy[apple], 0)
    }

    // MARK: Whole family

    func testEveryBodyPerkIsListedWithItsStackLimit() {
        let limits: [Perk: Int] = [.secondHelping: 3, .sugarRush: 3, .jumpingBean: 2, .suctionCups: 1, .castIronPan: 1,
                                   .popUpToaster: 1, .saladSpinner: 2, .soapBubble: 2, .napkinGlide: 1, .panicPickle: 1]
        XCTAssertEqual(PerkDuel.BodyPerks.rows.count, 10)
        for row in PerkDuel.BodyPerks.rows {
            XCTAssertEqual(row.stacks, limits[row.perk], "\(row.title)")
            XCTAssertTrue((20...29).contains(row.perk.rawValue))
            XCTAssertFalse(row.blurb.contains("!"))
        }
    }
}
