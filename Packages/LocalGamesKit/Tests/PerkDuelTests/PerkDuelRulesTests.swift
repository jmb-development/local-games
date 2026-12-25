import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

final class PerkDuelRulesTests: XCTestCase {
    // MARK: Hits and knockback (spec 4.3)

    /// The speed a plain hit leaves a grounded, resting target with, at `hp` health and `kettle` multiplier.
    private func knockSpeed(hp: Double, roundSteps: Int = 0) -> (vel: Vec2, hp: Double, stun: Double) {
        var s = combatState()
        s.roundSteps = roundSteps
        s.fighters[1].hp = hp
        let result = PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: T.damage, dir: Vec2(1, 0), knock: T.knockback))
        XCTAssertEqual(result, .dealt(T.damage))
        return (s.fighters[1].body.vel, s.fighters[1].hp, s.fighters[1].body.stun)
    }

    private func expectedImpulse(hpAfter: Double, kettle: Double = 1) -> Double {
        min(T.knockback * (1 + T.lowHealthKnock * (1 - hpAfter / T.baseHP)) * kettle, T.maxKnock)
    }

    func testAHitDoes18AndShovesByTheFormula() {
        let direction = Vec2(1, -T.knockLift).normalized
        for hp in [100.0, 50, 20] {
            let out = knockSpeed(hp: hp)
            XCTAssertEqual(out.hp, hp - 18, accuracy: 1e-9)
            let impulse = expectedImpulse(hpAfter: hp - 18)
            XCTAssertEqual(out.vel.x, direction.x * impulse, accuracy: 1e-6, "sideways at \(hp)")
            // A grounded target always leaves the ground by at least 35% of the impulse.
            XCTAssertEqual(out.vel.y, min(direction.y * impulse, -T.knockGroundLift * impulse), accuracy: 1e-6, "lift at \(hp)")
            XCTAssertEqual(out.stun, T.hitstun, accuracy: 1e-9)
        }
        XCTAssertEqual(expectedImpulse(hpAfter: 82), 200 * 1.09, accuracy: 1e-9)
        XCTAssertGreaterThan(knockSpeed(hp: 20).vel.x, 1.3 * knockSpeed(hp: 100).vel.x, "nearly out shoves a third further")
    }

    func testTheKettleMultipliesKnockback() {
        let calm = knockSpeed(hp: 100, roundSteps: Int(T.kettleStart * 30))
        XCTAssertEqual(calm.vel.x, knockSpeed(hp: 100).vel.x, accuracy: 1e-6, "no growth at the moment it boils")
        let later = knockSpeed(hp: 100, roundSteps: Int((T.kettleStart + 5) * 30))
        let direction = Vec2(1, -T.knockLift).normalized
        XCTAssertEqual(later.vel.x, direction.x * expectedImpulse(hpAfter: 82, kettle: 1 + T.kettleRamp * 5), accuracy: 1e-6)
    }

    func testKnockbackIsCapped() {
        var s = combatState()
        s.roundSteps = 44 * 30
        s.fighters[1].hp = 19
        PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 18, dir: Vec2(1, 0), knock: 600))
        XCTAssertEqual(s.fighters[1].body.vel.length, T.maxKnock, accuracy: 1e-6)
    }

    func testAPeaFlickedAtARivalHitsAndCreditsTheShooter() {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 220, y: practiceFloor)
        let peas = flick(&s, 0, aim: Vec2(1, -0.12).normalized)
        XCTAssertEqual(peas.count, 1)
        XCTAssertEqual(s.fighters[0].ammo, T.magazine - 1)
        simulate(&s, steps: 20)
        XCTAssertEqual(s.fighters[1].hp, 82, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        XCTAssertTrue(s.shots.isEmpty, "the pea is used up by the hit")
        XCTAssertGreaterThan(s.fighters[1].body.pos.x, 225, "the hit shoved the target away from the shooter")
    }

    func testARollingFighterIsPassedThrough() {
        var s = combatState()
        s.fighters[1].rollGrace = 2
        XCTAssertEqual(PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 18)), .ignored)
        XCTAssertEqual(s.fighters[1].hp, 100)
    }

    func testAShieldBlocksOneHit() {
        var s = combatState()
        s.fighters[1].shield = 1
        XCTAssertEqual(PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 18, dir: Vec2(1, 0), knock: 250)), .blocked)
        XCTAssertEqual(s.fighters[1].hp, 100)
        XCTAssertEqual(s.fighters[1].body.vel, .zero)
        XCTAssertEqual(PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 18)), .dealt(18))
    }

    func testAPlainPeaBouncesOnceThenSplatsAndLeavesAPatch() {
        var s = combatState()
        stand(&s, 1, x: 400, y: practiceFloor)
        // Straight down at the bare floor from 60 u up.
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, 1), power: 1, from: Vec2(200, 280))
        shot.vel = Vec2(0, 300)
        XCTAssertNotNil(PerkDuel.spawnShot(&s, shot))
        PerkDuel.flushSpawned(&s)
        var sawBounce = false
        simulate(&s, steps: 60) { state, _ in
            if let pea = state.shots.first, pea.reflections == 1 { sawBounce = true }
        }
        XCTAssertTrue(sawBounce)
        XCTAssertTrue(s.shots.isEmpty)
        XCTAssertEqual(s.patches.count, 1)
        XCTAssertEqual(s.patches.first?.owner, 0)
        XCTAssertEqual(s.patches.first?.traits, [.slick])
        XCTAssertEqual(s.fighters[0].splatCount, 1)
    }

    func testPeaCapsHoldAndAFlickNeverGoesDead() {
        var s = combatState()
        let stats = s.fighters[0].stats
        for _ in 0..<40 {
            var shot = PerkDuel.makeShot(s, 0, stats: stats, aim: Vec2(0, -1), power: 1, gen: 1)
            shot.pos = Vec2(200, 100)
            PerkDuel.spawnShot(&s, shot)
        }
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, T.maxShotsPerOwner)
        XCTAssertNil(PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, 0, stats: stats, aim: Vec2(0, -1), power: 1, gen: 1)))
        // A flicked pea makes room by retiring the oldest perk-made one.
        let oldest = s.shots[0].id
        XCTAssertNotNil(PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, 0, stats: stats, aim: Vec2(0, -1), power: 1)))
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, T.maxShotsPerOwner)
        XCTAssertFalse(s.shots.contains { $0.id == oldest })
    }

    // MARK: Falls and the kettle (spec 2.5)

    private func fallen(roundSteps: Int = 0, hp: Double = 100, hitBy: Int? = nil, hitAt: Int = 0) -> (PerkDuel.State, [GameEffect]) {
        var s = combatState()
        s.roundSteps = roundSteps
        s.fighters[1].hp = hp
        s.fighters[1].lastHitBy = hitBy
        s.fighters[1].lastHitAt = hitAt
        s.fighters[1].body.pos = Vec2(950, 520)   // past the open right end of the floor, under the kill line
        s.fighters[1].body.grounded = false
        let effects = simulate(&s, steps: 1)
        return (s, effects)
    }

    func testAFallCosts40AndSetsTheFighterBackUntouchable() {
        let (s, effects) = fallen()
        let f = s.fighters[1]
        XCTAssertTrue(f.alive)
        XCTAssertEqual(f.hp, 60)
        XCTAssertEqual(f.falls, 1)
        XCTAssertEqual(f.untouchable, T.setBackUntouchable, accuracy: 1e-9)
        XCTAssertEqual(f.body.vel, .zero)
        // Set back above the start spot furthest from the rival (seat 0 stands at x 100; spot 3 is at x 380).
        XCTAssertEqual(f.body.pos.x, 380, accuracy: 0.01)
        XCTAssertEqual(f.body.pos.y + T.bodyHalf.y, practiceFloor - T.setBackHeight, accuracy: 0.01)
        XCTAssertEqual(f.body.warp, s.fighters[0].body.warp + 1, "a set-back counts a teleport")
        XCTAssertTrue(effects.contains(.haptic(.medium, players: [f.id])))
        XCTAssertEqual(s.phase, .combat)
        var after = s
        XCTAssertEqual(PerkDuel.hurt(&after, 1, Hit(source: .pea, shooter: 0, amount: 18)), .ignored)
    }

    func testAFallAtLowHealthIsAKnockout() {
        let (s, _) = fallen(hp: 40)
        XCTAssertFalse(s.fighters[1].alive)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.lastRoundWinner, s.fighters[0].id)
    }

    func testAFallAfterTheKettleIsAKnockout() {
        let (s, effects) = fallen(roundSteps: Int(T.kettleStart * 30) + 5)
        XCTAssertFalse(s.fighters[1].alive)
        XCTAssertEqual(s.fighters[0].wins, 1)
        XCTAssertTrue(effects.contains(.haptic(.heavy, players: [s.fighters[1].id])))
    }

    func testAFallIsCreditedToARecentHitter() {
        let (recent, effects) = fallen(roundSteps: 200, hp: 30, hitBy: 0, hitAt: 200 - T.fallCreditSteps + 2)
        XCTAssertEqual(recent.fighters[0].knockouts, 1)
        // Said by each phone in its notice line (from the fall pop's `by`), never as an app toast.
        let fall = try? XCTUnwrap(recent.pops.first { $0.kind == .fall })
        XCTAssertEqual(fall?.data, 1)
        XCTAssertEqual(fall?.by, 0)
        XCTAssertFalse(effects.contains { if case .announce = $0 { return true } else { return false } })
        XCTAssertEqual(DuelKnock(by: 0, seat: 1).text(mySeat: nil) { ["Ava", "Sam"][$0] }, "Ava knocked Sam off the counter")
        XCTAssertEqual(DuelKnock(by: 0, seat: 1).text(mySeat: 0) { ["Ava", "Sam"][$0] }, "You knocked Sam off the counter")
        XCTAssertEqual(DuelKnock(by: 0, seat: 1).text(mySeat: 1) { ["Ava", "Sam"][$0] }, "Ava knocked you off the counter")
        let (stale, _) = fallen(roundSteps: 200, hp: 30, hitBy: 0, hitAt: 200 - T.fallCreditSteps - 2)
        XCTAssertEqual(stale.fighters[0].knockouts, 0)
        XCTAssertNil(stale.pops.first { $0.kind == .fall }?.by)
    }

    func testTheKettleBoilsAt25Seconds() {
        var s = combatState()
        s.roundSteps = Int(T.kettleStart * 30) - 1
        let effects = simulate(&s, steps: 1)
        // The phones say it in their notice line; no app toast over the score capsule.
        XCTAssertFalse(effects.contains(.announce("The kettle is boiling")))
        XCTAssertTrue(effects.contains(.haptic(.medium, players: [])))
        XCTAssertTrue(s.pops.contains { $0.kind == .kettle })
        XCTAssertEqual(s.kettleMul, 1, accuracy: 1e-9)
        XCTAssertTrue(s.kettleBoiling)
    }

    // MARK: Round end

    func testTheRoundCapDecidesOnHealth() {
        var s = combatState()
        s.roundSteps = Int(T.roundCap * 30) - 1
        s.fighters[1].hp = 70
        simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.lastRoundWinner, s.fighters[0].id)
        XCTAssertEqual(s.fighters[0].wins, 1)
    }

    func testAnExactTieAtTheCapIsATiedRoundAndEveryonePicks() {
        var s = combatState()
        s.roundSteps = Int(T.roundCap * 30) - 1
        simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertNil(s.lastRoundWinner)
        XCTAssertEqual(s.fighters.map(\.wins), [0, 0])
        simulate(&s, steps: T.roundOverSteps)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertTrue(s.fighters.allSatisfy { $0.offer.count == PerkDuel.OfferTuning.cards && $0.picksLeft == 1 })
    }

    // MARK: Picks

    func testStarterPickThenRoundOne() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 7)
        XCTAssertEqual(sim.state.phase, .picking)
        XCTAssertEqual(sim.state.round, 0)
        for f in sim.state.fighters {
            XCTAssertEqual(f.offer.count, 3)
            XCTAssertEqual(f.picksLeft, 1)
            XCTAssertTrue(f.offer.allSatisfy { $0.rarity <= .uncommon })
        }
        XCTAssertTrue(sim.publicView().isStarterPick)
        let first = sim.state.fighters[0].offer[0]
        try sim.send(.pick(first), as: sim[0])
        XCTAssertEqual(sim.state.phase, .picking, "the other player is still choosing")
        XCTAssertEqual(sim.state.fighters[0].perks, [first])
        try sim.send(.pick(sim.state.fighters[1].offer[1]), as: sim[1])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.round, 1)
        XCTAssertEqual(sim.state.fighters.map(\.perks.count), [1, 1])
    }

    func testTheStarterPickTimesOutIntoRoundOne() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 3)
        for _ in 0..<(T.pickSteps + 2) { try sim.tick(dt) }
        XCTAssertEqual(sim.state.round, 1)
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.fighters.map(\.perks.count), [1, 1, 1])
    }

    func testOnlyNonWinnersPickAfterARound() {
        var s = combatState(players: 3)
        s.fighters[1].hp = 0
        s.fighters[2].hp = 0
        simulate(&s, steps: 1 + T.roundOverSteps)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertTrue(s.fighters[0].offer.isEmpty)
        XCTAssertEqual(s.fighters[1].offer.count, 3)
        XCTAssertEqual(s.fighters[2].picksLeft, 1)
    }

    func testAPlayerTwoBehindGetsFourCardsAndPicksTwo() throws {
        var s = combatState()
        s.fighters[0].wins = 1
        s.round = 2
        s.fighters[1].hp = 0
        simulate(&s, steps: 1 + T.roundOverSteps)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertEqual(s.fighters[1].offer.count, PerkDuel.OfferTuning.cardsWhenFarBehind)
        XCTAssertEqual(s.fighters[1].picksLeft, 2)
        let id = s.fighters[1].id
        let cards = s.fighters[1].offer
        _ = try PerkDuel.reduce(&s, .action(.pick(cards[3]), from: id))
        XCTAssertEqual(s.phase, .picking)
        XCTAssertEqual(s.fighters[1].picksLeft, 1)
        XCTAssertFalse(s.fighters[1].offer.contains(cards[3]))
        _ = try PerkDuel.reduce(&s, .action(.pick(s.fighters[1].offer[0]), from: id))
        XCTAssertEqual(s.fighters[1].perks.count, 2)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 3)
    }

    // MARK: A whole match

    func testAFullMatchReachesAResult() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 11)
        var seq = 0
        var steps = 0
        while sim.result == nil, steps < 40_000 {
            steps += 1
            seq += 1
            // Both phones heartbeat. Seat 0 runs at seat 1 (hopping whatever is in the way) and tap-flicks, which
            // the host aims; seat 1 stands still.
            let gap = sim.state.fighters[1].body.pos.x - sim.state.fighters[0].body.pos.x
            let chase = DuelInput(mx: abs(gap) > 110 ? (gap > 0 ? 1 : -1) : 0, jumpHeld: true, jumps: seq / 24, tap: seq / 12)
            try sim.send(.input(chase, seq: seq), as: sim[0])
            if seq % 3 == 0 { try sim.send(.input(.idle, seq: seq), as: sim[1]) }
            if sim.state.phase == .picking {
                for i in 0..<2 where !sim.state.fighters[i].offer.isEmpty {
                    try sim.send(.pick(sim.state.fighters[i].offer[0]), as: sim[i])
                }
            }
            try sim.tick(dt)
        }
        let result = try XCTUnwrap(sim.result, "no result after \(steps) steps, round \(sim.state.round), wins \(sim.state.fighters.map(\.wins))")
        XCTAssertEqual(result.standings.count, 2)
        let wins = sim.state.fighters.map(\.wins)
        XCTAssertEqual(wins.max(), 5, "first to five with two players")
        XCTAssertEqual(result.standings.first?.rank, 1)
        XCTAssertEqual(result.standings.first?.playerID, sim.state.matchWinner)
        XCTAssertGreaterThanOrEqual(sim.state.round, 5)
        // Every round after the first was preceded by a pick for whoever did not win.
        XCTAssertGreaterThanOrEqual(sim.state.fighters.map(\.perks.count).max() ?? 0, 2)
        XCTAssertNoThrow(try sim.codableRoundTrip())
    }

    // MARK: Illegal actions

    func testIllegalActionsAreRejected() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 5)
        let stranger = PlayerID("nobody")
        XCTAssertThrowsError(try sim.send(.input(.idle, seq: 1), as: stranger))
        XCTAssertThrowsError(try sim.send(.pick(.rubberBand), as: stranger))
        XCTAssertThrowsError(try sim.send(.input(DuelInput(mx: .nan), seq: 1), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.input(DuelInput(aim: Vec2(.infinity, 0)), seq: 1), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.input(DuelInput(jumps: -1), seq: 1), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.input(.idle, seq: -4), as: sim[0]))
        // Not on offer.
        let offer = sim.state.fighters[0].offer
        let other = try XCTUnwrap(Perk.allCases.first { !offer.contains($0) })
        XCTAssertThrowsError(try sim.send(.pick(other), as: sim[0]))
        // Twice.
        try sim.send(.pick(offer[0]), as: sim[0])
        XCTAssertThrowsError(try sim.send(.pick(offer[1]), as: sim[0]))
        try sim.send(.pick(sim.state.fighters[1].offer[0]), as: sim[1])
        // Out of turn: nobody picks during the countdown or a fight.
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertThrowsError(try sim.send(.pick(offer[1]), as: sim[0]))
    }

    func testControlsAreClampedAndLateCopiesIgnored() throws {
        var s = combatState()
        let id = s.fighters[0].id
        _ = try PerkDuel.reduce(&s, .action(.input(DuelInput(mx: 7, my: -3, aim: Vec2(3, 4)), seq: 200), from: id))
        XCTAssertEqual(s.fighters[0].input.mx, 1)
        XCTAssertEqual(s.fighters[0].input.my, -1)
        XCTAssertEqual(s.fighters[0].input.aim.length, 1, accuracy: 1e-9)
        _ = try PerkDuel.reduce(&s, .action(.input(DuelInput(mx: -1), seq: 190), from: id))
        XCTAssertEqual(s.fighters[0].input.mx, 1, "a late copy changes nothing")
        // A phone that restarted its numbering: its press counters are taken as already seen.
        s.fighters[0].body.jumpsSeen = 9
        s.fighters[0].body.dodgesSeen = 4
        _ = try PerkDuel.reduce(&s, .action(.input(DuelInput(jumps: 1, dodges: 1, tap: 1), seq: 2), from: id))
        XCTAssertEqual(s.fighters[0].body.jumpsSeen, 1)
        XCTAssertEqual(s.fighters[0].body.dodgesSeen, 1)
        XCTAssertEqual(s.fighters[0].tapsSeen, 1)
        simulate(&s, steps: 3)
        XCTAssertTrue(s.fighters[0].body.grounded, "no jump from a counter that started again")
        XCTAssertTrue(s.shots.isEmpty)
    }

    func testASilentPhoneGoesHandsOffButKeepsItsCounters() {
        var s = combatState()
        control(&s, 0, DuelInput(mx: 1, jumps: 3, dodges: 2, fire: true, tap: 5))
        var effects: [GameEffect] = []
        for _ in 0..<(T.inputTimeoutSteps + 2) { PerkDuel.step(&s, effects: &effects) }
        XCTAssertEqual(s.fighters[0].input, DuelInput(jumps: 3, dodges: 2, tap: 5))
    }

    /// The link stalls for more than a second after a few flicks: when the phone is heard again, nothing flies until
    /// its player lets go again.
    func testAStallFiresNoPeasOfItsOwn() throws {
        var s = combatState()
        let id = s.fighters[0].id
        func hear(shots: Int, seq: Int) throws {
            _ = try PerkDuel.reduce(&s, .action(.input(DuelInput(shots: shots, shotAim: Vec2(0.7, -0.7)), seq: seq), from: id))
        }
        s.fighters[0].shotsSeen = 6
        try hear(shots: 6, seq: 100)
        var effects: [GameEffect] = []
        for _ in 0..<(T.inputTimeoutSteps + 10) { PerkDuel.step(&s, effects: &effects) }   // nothing heard
        let before = s.fighters[0].flickCount
        try hear(shots: 6, seq: 101)
        simulate(&s, steps: 20)
        XCTAssertEqual(s.fighters[0].flickCount, before, "no flick the player didn't make")
        try hear(shots: 7, seq: 102)
        simulate(&s, steps: 20)
        XCTAssertEqual(s.fighters[0].flickCount, before + 1, "the next real one still counts")
    }

    // MARK: Leaving

    func testLeavingWithTwoPlayersEndsTheMatch() throws {
        for phase in [PerkDuel.Phase.picking, .countdown, .combat] {
            var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 2)
            if phase != .picking {
                for i in 0..<2 { try sim.send(.pick(sim.state.fighters[i].offer[0]), as: sim[i]) }
            }
            if phase == .combat {
                for k in 0..<(T.countdownSteps + 3) {
                    for i in 0..<2 { try sim.send(.input(.idle, seq: k + 1), as: sim[i]) }
                    try sim.tick(dt)
                }
            }
            XCTAssertEqual(sim.state.phase, phase)
            try sim.playerLeft(sim[1])
            let result = try XCTUnwrap(sim.result)
            XCTAssertEqual(result.standings.first?.playerID, sim[0])
            XCTAssertEqual(result.headline, "Player 1 wins. Everyone else left.".replacingOccurrences(of: "Player 1", with: sim.state.names[sim[0]]!))
            XCTAssertEqual(result.standings.last?.detail, "Left the table")
        }
    }

    func testLeavingWithThreePlayersCarriesOn() throws {
        // While picking: the others' picks still start the round.
        var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 4)
        try sim.send(.pick(sim.state.fighters[0].offer[0]), as: sim[0])
        try sim.send(.pick(sim.state.fighters[1].offer[0]), as: sim[1])
        XCTAssertEqual(sim.state.phase, .picking)
        try sim.playerLeft(sim[2])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.publicView().fighters.count, 2)

        // In a fight: the round goes on between the two who stayed; when one of them is the last standing it ends.
        var s = combatState(players: 3)
        s.fighters[1].alive = false
        _ = try PerkDuel.reduce(&s, .playerLeft(s.fighters[2].id))
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.lastRoundWinner, s.fighters[0].id)

        // In the countdown nothing else changes.
        var c = combatState(players: 3)
        c.phase = .countdown
        c.phaseSteps = 10
        _ = try PerkDuel.reduce(&c, .playerLeft(c.fighters[0].id))
        XCTAssertEqual(c.phase, .countdown)
        XCTAssertFalse(c.fighters[0].alive)
    }

    // MARK: Old builds (spec 8.6)

    /// Round 1 from the countdown, with `heartbeat` deciding who sends inputs.
    private func firstFight(players n: Int, heartbeat: (Int) -> Bool) throws -> (GameSimulator<PerkDuel>, [GameEffect]) {
        var sim = GameSimulator<PerkDuel>(playerCount: n, seed: 9)
        for i in 0..<n { try sim.send(.pick(sim.state.fighters[i].offer[0]), as: sim[i]) }
        for k in 0..<(T.countdownSteps + T.silentSeatSteps + 5) {
            if k % 3 == 0 {
                for i in 0..<n where heartbeat(i) && sim.result == nil { try sim.send(.input(.idle, seq: k + 1), as: sim[i]) }
            }
            if sim.result == nil { try sim.tick(dt) }
        }
        return (sim, sim.effects)
    }

    func testASeatThatNeverSendsInputIsDroppedThreeSecondsIn() throws {
        let (sim, effects) = try firstFight(players: 3) { $0 != 2 }
        XCTAssertTrue(sim.state.fighters[2].hasLeft)
        XCTAssertFalse(sim.state.fighters[0].hasLeft)
        XCTAssertFalse(sim.state.fighters[1].hasLeft)
        let name = sim.state.names[sim[2]]!
        XCTAssertTrue(effects.contains(.announce("\(name) needs the latest KTG to play Splat Pack")))
        XCTAssertNil(sim.result)
    }

    func testDroppingTheOnlyRivalEndsTheMatch() throws {
        let (sim, _) = try firstFight(players: 2) { $0 == 0 }
        XCTAssertNotNil(sim.result)
        XCTAssertEqual(sim.state.matchWinner, sim[0])
    }

    func testHeartbeatingPhonesAndBotsAreNeverDropped() throws {
        let (sim, _) = try firstFight(players: 4) { _ in true }
        XCTAssertTrue(sim.state.fighters.allSatisfy { !$0.hasLeft })
        XCTAssertTrue(sim.state.silentChecked)
    }

    @MainActor func testBotsKeepTheirSeatsAndTheirPicksAreAccepted() async throws {
        // The bots' heartbeat keeps their seats past the silent-seat check, and their picks go through. A bot that
        // wins every round holds only its starter perk, so the count asserted is one each.
        let arena = BotArena<PerkDuel>(skills: [.medium, .medium], seed: 3)
        _ = arena.run(timeLimit: 120)
        XCTAssertTrue(arena.state.fighters.allSatisfy { !$0.hasLeft })
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections.map(\.message))")
        XCTAssertGreaterThanOrEqual(arena.state.round, 2)
        XCTAssertTrue(arena.state.fighters.allSatisfy { $0.perks.count >= 1 }, "everyone took a starter perk")
        XCTAssertGreaterThanOrEqual(arena.state.fighters.map(\.perks.count).max() ?? 0, 2, "whoever lost round 1 picked again")
    }

    // MARK: Coding

    func testStateViewsAndActionsSurviveCoding() throws {
        var s = combatState(players: 4)
        flick(&s, 0, aim: Vec2(1, -1).normalized)
        PerkDuel.addPatch(&s, on: .box(0), x: 150, traits: [.slick, .hot], owner: 1, life: 5)
        PerkDuel.dropCrumb(&s, at: Vec2(250, 300))
        PerkDuel.addObject(&s, WorldObject(kind: .board, owner: 2, pos: Vec2(300, 250), life: 6))
        PerkDuel.applyBurn(&s, 3, dps: 5, seconds: 3, owner: 0)
        simulate(&s, steps: 4)
        let state = try GameCoding.decode(PerkDuel.State.self, from: GameCoding.encode(s))
        XCTAssertEqual(state, s)
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(try GameCoding.decode(PerkDuel.PublicView.self, from: GameCoding.encode(view)).fighters.count, 4)
        let mine = PerkDuel.privateView(s, for: s.fighters[1].id)
        XCTAssertEqual(try GameCoding.decode(PerkDuel.PrivateView.self, from: GameCoding.encode(mine)), mine)
        let actions: [PerkDuel.Action] = [.pick(.eggTimer), .input(DuelInput(mx: -0.5, my: 1, jumpHeld: true, jumps: 3, dodges: 2,
                                                                              aim: Vec2(0.6, -0.8), fire: true, tap: 4), seq: 77)]
        for action in actions {
            XCTAssertEqual(try GameCoding.decode(PerkDuel.Action.self, from: GameCoding.encode(action)), action)
        }
        let json = String(decoding: try GameCoding.encode(DuelInput(mx: 1, jumps: 2)), as: UTF8.self)
        for key in ["\"x\"", "\"y\"", "\"j\"", "\"J\"", "\"d\"", "\"u\"", "\"v\"", "\"f\"", "\"t\""] { XCTAssertTrue(json.contains(key), key) }
    }

    func testTheSameInputsGiveTheSameMatch() {
        func run() -> PerkDuel.State {
            var s = combatState(players: 3, map: .tableEdge, seed: 5)
            var script = Script(state: 99)
            simulate(&s, steps: 400) { state, k in
                for i in state.fighters.indices {
                    let a = Vec2(script.next() - 0.5, script.next() - 0.8)
                    control(&state, i, DuelInput(mx: script.next() * 2 - 1, my: script.next() * 2 - 1, jumpHeld: script.next() > 0.5,
                                                 jumps: k / (7 + i), dodges: k / (40 + i), aim: a, fire: script.next() > 0.3, tap: k / 50))
                }
            }
            return s
        }
        let a = run(), b = run()
        XCTAssertEqual(a, b)
        XCTAssertTrue(a.fighters.allSatisfy { $0.body.pos.isFinite && $0.body.vel.isFinite && $0.hp.isFinite })
    }
}
