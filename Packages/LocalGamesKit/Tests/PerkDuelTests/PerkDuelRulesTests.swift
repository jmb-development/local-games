import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

final class PerkDuelRulesTests: XCTestCase {
    private func input(move: Vec2 = .zero, aim: Vec2 = Vec2(1, 0), fire: Bool = false, dodges: Int = 0,
                       seq: Int = 0) -> PerkDuel.Action {
        .input(PerkDuel.DuelInput(move: move, aim: aim, fire: fire, dodges: dodges), seq: seq)
    }

    // MARK: Setup

    func testInfo() {
        let info = PerkDuel.info
        XCTAssertEqual(info.id, "splat-pack")
        XCTAssertEqual(info.tickRate, 30)
        XCTAssertTrue(info.sendsViewsUnreliably)
        XCTAssertFalse(info.sendsActionsUnreliably)
        XCTAssertLessThanOrEqual(info.maxPlayers, PlayerPalette.count)
        XCTAssertFalse(GameCategory.allCases.map(\.symbol).contains(info.symbol))
        XCTAssertEqual(PerkDuel.botSupport.opponents, 1...3)
        XCTAssertTrue(AnyGame(PerkDuel.self).supportsBots)
    }

    func testInitialStateStartsWithACountdownAtOppositeCorners() {
        let s = PerkDuel.initialState(players: .sample(2), seed: 4)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 1)
        XCTAssertEqual(s.winsToTake, 5)
        XCTAssertGreaterThan(s.f(0).pos.distance(to: s.f(1).pos), 300)
        XCTAssertEqual(PerkDuel.initialState(players: .sample(4), seed: 4).winsToTake, 4)
        for layout in 0..<PerkDuel.Arena.layoutCount {
            for mirror in [false, true] {
                let obstacles = PerkDuel.Arena.obstacles(layout: layout, mirror: mirror)
                for spawn in PerkDuel.Arena.spawns {
                    XCTAssertFalse(PerkDuel.Arena.isBlocked(spawn, radius: 12, obstacles: obstacles), "layout \(layout)")
                }
                // The open strips along the top and bottom used by the tests stay clear.
                for x in stride(from: 30.0, through: 290, by: 10) {
                    XCTAssertFalse(PerkDuel.Arena.isBlocked(Vec2(x, 40), radius: 14, obstacles: obstacles))
                    XCTAssertFalse(PerkDuel.Arena.isBlocked(Vec2(x, 360), radius: 14, obstacles: obstacles))
                }
            }
        }
    }

    func testCountdownFreezesMovementThenCombatBegins() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 3)
        let start = sim.fighter(sim[0]).pos
        try sim.send(input(move: Vec2(1, 0), aim: Vec2(0, 1), seq: 1), as: sim[0])
        try sim.step(10)
        XCTAssertEqual(sim.fighter(sim[0]).pos, start)
        XCTAssertEqual(sim.fighter(sim[0]).aim, Double.pi / 2, accuracy: 1e-9)
        try sim.step(PerkDuel.Tuning.countdownSteps - 10)
        XCTAssertEqual(sim.state.phase, .combat)
        try sim.send(input(move: Vec2(1, 0), seq: 2), as: sim[0])
        try sim.step(5)
        XCTAssertNotEqual(sim.fighter(sim[0]).pos, start)
    }

    // MARK: Damage, death, rounds

    func testKnockoutEndsTheRoundAndScores() {
        var s = combatState()
        s.fighters[1].hp = 15
        flick(&s, 0, at: topRight)
        var effects: [GameEffect] = []
        for _ in 0..<40 where s.phase == .combat { effects += simulate(&s) }
        XCTAssertFalse(s.f(1).alive)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.f(0).wins, 1)
        XCTAssertEqual(s.lastRoundWinner, s.f(0).id)
        XCTAssertTrue(effects.contains(.announce("Ava wins round 1!")))
        XCTAssertTrue(s.shots.isEmpty)

        simulate(&s, PerkDuel.Tuning.roundOverSteps)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertTrue(s.f(0).offer.isEmpty, "the round winner gets no perk")
        XCTAssertEqual(s.f(1).offer.count, 3)
        XCTAssertEqual(Set(s.f(1).offer).count, 3)
        XCTAssertEqual(PerkDuel.privateView(s, for: s.f(1).id).offer, s.f(1).offer)
        XCTAssertEqual(PerkDuel.privateView(s, for: s.f(0).id).offer, [])
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(view.fighters[1].pick, 1)
        XCTAssertNil(view.fighters[0].pick)
    }

    func testSimultaneousKnockoutIsATie() {
        var s = combatState()
        s.fighters[0].hp = 0.5
        s.fighters[1].hp = 0.5
        s.roundSteps = Int(PerkDuel.Tuning.zoneEnd * 30) + 1   // everyone wilts
        simulate(&s)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertNil(s.lastRoundWinner)
        XCTAssertEqual(s.f(0).wins + s.f(1).wins, 0)
        simulate(&s, PerkDuel.Tuning.roundOverSteps)
        XCTAssertEqual(s.f(0).offer.count, 3)
        XCTAssertEqual(s.f(1).offer.count, 3)
    }

    func testSafeZoneHurtsOutsideOnly() {
        var s = combatState(at: [Vec2(20, 20), PerkDuel.Arena.center])
        s.layout = 2   // tea time: the centre is open
        s.roundSteps = Int(22 * 30)
        XCTAssertLessThan(PerkDuel.Arena.zoneRadius(atRoundTime: 22), 160)
        simulate(&s, 30)
        XCTAssertLessThan(s.f(0).hp, 100 - PerkDuel.Tuning.zoneDPS * 0.9)
        XCTAssertEqual(s.f(1).hp, 100)
        XCTAssertNotNil(PerkDuel.publicView(s).zone)
    }

    func testWiltingAlwaysEndsTheRound() {
        var s = combatState()
        s.fighters[0].hp = 10_000   // only the hard stop can end this one
        s.fighters[1].hp = 9_000
        var steps = 0
        while s.phase == .combat && steps < 30 * 70 {
            simulate(&s)
            steps += 1
        }
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertLessThanOrEqual(Double(steps) * dt, PerkDuel.Tuning.roundCap + 0.1)
        XCTAssertEqual(s.lastRoundWinner, s.f(0).id)

        var idle = combatState()
        steps = 0
        while idle.phase == .combat && steps < 30 * 70 {
            simulate(&idle)
            steps += 1
        }
        XCTAssertLessThan(Double(steps) * dt, PerkDuel.Tuning.zoneEnd + 5, "the zone and wilting finish idle fighters")
    }

    func testRoundCapGivesTheRoundToTheHealthiest() {
        var s = combatState()
        s.fighters[1].hp = 300   // would outlast wilting
        s.fighters[0].hp = 400
        s.roundSteps = Int(PerkDuel.Tuning.roundCap * 30)
        simulate(&s)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.lastRoundWinner, s.f(0).id)
    }

    func testDodgeRollDodgesPeasAndHasACooldown() {
        var s = combatState()
        flick(&s, 0, at: topRight)
        simulate(&s, 18)
        control(&s, 1, move: Vec2(0, 1), dodges: 1)
        simulate(&s)
        XCTAssertGreaterThan(s.f(1).dodgeTime, 0)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[1].isDodging, true)
        let cooldown = s.f(1).dodgeCooldown
        XCTAssertGreaterThan(cooldown, 2)
        // A second press during the cooldown does nothing.
        simulate(&s, 7)
        control(&s, 1, move: Vec2(0, 1), dodges: 2)
        simulate(&s)
        XCTAssertEqual(s.f(1).dodgeTime, 0)
        XCTAssertEqual(s.f(1).dodgesSeen, 2)
        XCTAssertNotNil(PerkDuel.publicView(s).fighters[1].dodgeWait)
    }

    func testRollingFighterCannotBeHit() {
        var s = combatState()
        flick(&s, 0, at: topRight)
        simulate(&s, 15)
        s.fighters[1].dodgeTime = 1     // rolling in place for the test
        s.fighters[1].dodgeDir = .zero
        simulate(&s, 20)
        XCTAssertEqual(s.f(1).hp, 100)
    }

    func testReloadsWhenEmptyAndWhenIdle() {
        var s = combatState()
        s.fighters[0].ammo = 2
        flick(&s, 0, at: Vec2(40, 0))
        XCTAssertEqual(s.f(0).ammo, 1)
        simulate(&s, Int(PerkDuel.Tuning.idleReloadDelay * 30) + 2)
        XCTAssertGreaterThan(s.f(0).reload, 0, "an idle part-empty bowl refills")
        simulate(&s, Int(PerkDuel.Tuning.reloadTime * 30) + 1)
        XCTAssertEqual(s.f(0).ammo, PerkDuel.Tuning.magazine)
        // Holding fire with an empty bowl does nothing until the reload is done.
        s.fighters[0].ammo = 0
        s.fighters[0].reload = 1
        let before = s.nextShotID
        control(&s, 0, aimAt: Vec2(40, 0), fire: true)
        simulate(&s)
        XCTAssertEqual(s.nextShotID, before)
    }

    func testClutterBlocksPeas() {
        var s = combatState(at: [Vec2(40, 200), Vec2(280, 200)])
        s.layout = 0      // a cereal box in the middle
        s.mirror = false
        flick(&s, 0, at: Vec2(280, 200))
        simulate(&s, 40)
        XCTAssertEqual(s.f(1).hp, 100)
        XCTAssertFalse(PerkDuel.Arena.clearLine(Vec2(40, 200), Vec2(280, 200), obstacles: s.obstacles))
        XCTAssertTrue(PerkDuel.Arena.clearLine(topLeft, topRight, obstacles: s.obstacles))
    }

    func testFightersCantWalkThroughClutterOrOffTheTable() {
        var s = combatState(at: [Vec2(40, 200), Vec2(280, 40)])
        s.layout = 0
        s.mirror = false
        control(&s, 0, move: Vec2(1, 0))
        simulate(&s, 90)
        XCTAssertLessThanOrEqual(s.f(0).pos.x, 142 - 12 + 0.5)
        control(&s, 0, move: Vec2(-1, 0))
        simulate(&s, 90)
        XCTAssertGreaterThanOrEqual(s.f(0).pos.x, 12 - 1e-9)
    }

    // MARK: Perk picks

    /// A state in the picking phase after seat 0 won the round.
    private func pickingState(players: Int = 2) -> PerkDuel.State {
        let spots = [topLeft, topRight, bottomLeft, bottomRight]
        var s = combatState(at: Array(spots.prefix(players)))
        for i in 1..<players { s.fighters[i].hp = 0 }
        simulate(&s)
        simulate(&s, PerkDuel.Tuning.roundOverSteps)
        precondition(s.phase == .picking)
        return s
    }

    func testPickingAPerkStartsTheNextRound() throws {
        var s = pickingState()
        let offer = s.f(1).offer
        let effects = try PerkDuel.reduce(&s, .action(.pick(offer[1]), from: s.f(1).id))
        XCTAssertTrue(effects.contains(.haptic(.success, players: [s.f(1).id])))
        XCTAssertEqual(s.f(1).perks, [offer[1]])
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 2)
        XCTAssertTrue(s.f(1).alive)
        XCTAssertEqual(s.f(1).hp, s.f(1).stats.maxHP)
    }

    func testIllegalPicks() throws {
        var s = pickingState(players: 3)
        let offer = s.f(1).offer
        let notOffered = try XCTUnwrap(Perk.allCases.first { !offer.contains($0) })
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(notOffered), from: s.f(1).id))) {
            XCTAssertEqual(($0 as? GameError)?.message, "That perk isn't on offer")
        }
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(offer[0]), from: s.f(0).id))) {
            XCTAssertEqual(($0 as? GameError)?.message, "Round winners don't pick a perk")
        }
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(offer[0]), from: PlayerID("ghost")))) {
            XCTAssertEqual(($0 as? GameError)?.message, "You're not at the table")
        }
        _ = try PerkDuel.reduce(&s, .action(.pick(offer[0]), from: s.f(1).id))
        XCTAssertEqual(s.phase, .picking, "still waiting for seat 2")
        XCTAssertEqual(PerkDuel.publicView(s).fighters[1].pick, 2)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[1].picked, offer[0])
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(offer[1]), from: s.f(1).id))) {
            XCTAssertEqual(($0 as? GameError)?.message, "You already picked a perk")
        }
        XCTAssertEqual(s.f(1).perks, [offer[0]])

        var combat = combatState()
        XCTAssertThrowsError(try PerkDuel.reduce(&combat, .action(.pick(.sniffer), from: combat.f(0).id))) {
            XCTAssertEqual(($0 as? GameError)?.message, "It's not time to pick a perk")
        }
    }

    func testPickTimerAutoPicks() {
        var s = pickingState(players: 3)
        let offer1 = s.f(1).offer, offer2 = s.f(2).offer
        _ = try? PerkDuel.reduce(&s, .action(.pick(offer1[2]), from: s.f(1).id))
        simulate(&s, PerkDuel.Tuning.pickSteps - 1)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertEqual(PerkDuel.publicView(s).phaseTime, 0)
        simulate(&s)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.f(1).perks, [offer1[2]])
        XCTAssertEqual(s.f(2).perks, [PerkDuel.bestPerk(in: offer2, owned: [])!])
        XCTAssertTrue(s.f(0).perks.isEmpty)
    }

    func testOffersAreDeterministicAndSkipMaxedPerks() {
        var a = GameRNG(seed: 7), b = GameRNG(seed: 7)
        XCTAssertEqual(PerkDuel.makeOffer(for: [], rng: &a), PerkDuel.makeOffer(for: [], rng: &b))
        var rng = GameRNG(seed: 1)
        let owned: [Perk] = [.tinyTot, .tinyTot]
        for _ in 0..<200 { XCTAssertFalse(PerkDuel.makeOffer(for: owned, rng: &rng).contains(.tinyTot)) }
    }

    func testMatchEndsAtTheWinTarget() {
        var s = combatState()
        s.fighters[0].wins = 4
        s.fighters[1].hp = 0
        simulate(&s)
        XCTAssertEqual(s.f(0).wins, 5)
        simulate(&s, PerkDuel.Tuning.roundOverSteps)
        XCTAssertEqual(s.phase, .matchOver)
        XCTAssertEqual(s.matchWinner, s.f(0).id)
        XCTAssertNil(PerkDuel.result(s))
        simulate(&s, PerkDuel.Tuning.matchOverSteps)
        XCTAssertEqual(s.phase, .finished)
        let result = try! XCTUnwrap(PerkDuel.result(s))
        XCTAssertEqual(result.winners, [s.f(0).id])
        XCTAssertEqual(result.headline, "Ava takes the table!")
        XCTAssertEqual(result.standings[1].rank, 2)
        XCTAssertEqual(result.standings[0].score, 5)
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(.sniffer), from: s.f(1).id)))
    }

    // MARK: Input validation

    func testInputValidation() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        let p = sim[0]
        XCTAssertThrowsError(try sim.send(input(move: Vec2(.nan, 0)), as: p))
        XCTAssertThrowsError(try sim.send(input(aim: Vec2(.infinity, 0)), as: p))
        XCTAssertThrowsError(try sim.send(input(seq: -1), as: p))
        XCTAssertThrowsError(try sim.send(input(dodges: -3), as: p))
        XCTAssertThrowsError(try sim.send(input(), as: PlayerID("stranger")))
        try sim.send(input(move: Vec2(5, 0), seq: 1), as: p)
        XCTAssertEqual(sim.fighter(p).input.move.length, 1, accuracy: 1e-9)
        // Inputs are accepted quietly in every phase before the end (heartbeats during perk picks).
        try sim.send(input(seq: 2), as: p)
    }

    func testStaleInputsAreIgnoredButARestartIsAccepted() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        let p = sim[0]
        try sim.send(input(move: Vec2(1, 0), seq: 10), as: p)
        try sim.send(input(move: Vec2(-1, 0), seq: 5), as: p)
        XCTAssertEqual(sim.fighter(p).input.mx, 1)
        XCTAssertEqual(sim.fighter(p).lastSeq, 10)
        XCTAssertEqual(sim.privateView(for: p).ack, 10)
        try sim.send(input(move: Vec2(0, 1), seq: 200), as: p)
        try sim.send(input(move: Vec2(-1, 0), seq: 1), as: p)   // the phone restarted its numbering
        XCTAssertEqual(sim.fighter(p).input.mx, -1)
        XCTAssertEqual(sim.fighter(p).lastSeq, 1)
    }

    func testSilentPlayerGoesHandsOff() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        let p = sim[0]
        try sim.step(PerkDuel.Tuning.countdownSteps)
        try sim.send(input(move: Vec2(1, 0), aim: Vec2(0, 1), fire: true, dodges: 0, seq: 1), as: p)
        try sim.step(PerkDuel.Tuning.inputTimeoutSteps)
        XCTAssertTrue(sim.fighter(p).input.fire)
        try sim.step(2)
        XCTAssertFalse(sim.fighter(p).input.fire)
        XCTAssertEqual(sim.fighter(p).input.move, .zero)
        XCTAssertEqual(sim.fighter(p).aim, Double.pi / 2, accuracy: 1e-9)
    }

    // MARK: Leaving

    func testLeavingADuelEndsTheMatch() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        try sim.step(PerkDuel.Tuning.countdownSteps + 10)
        try sim.playerLeft(sim[1])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[0]])
        XCTAssertEqual(result.standings[1].detail, "Left the table")
        XCTAssertEqual(result.headline, "Ava wins — everyone else left")
        XCTAssertTrue(sim.effects.contains(.announce("Ben left the table")))
        XCTAssertThrowsError(try sim.send(input(seq: 9), as: sim[0])) {
            XCTAssertEqual($0 as? GameError, .gameOver)
        }
    }

    func testLeavingMidRoundWithThreePlayers() throws {
        var s = combatState(at: [topLeft, topRight, bottomLeft])
        _ = try PerkDuel.reduce(&s, .playerLeft(s.f(2).id))
        XCTAssertEqual(s.phase, .combat)
        XCTAssertEqual(PerkDuel.publicView(s).fighters.count, 2)
        XCTAssertEqual(PerkDuel.publicView(s).seatList, [0, 1])
        // Leaving twice (or an unknown player) is harmless.
        XCTAssertEqual(try PerkDuel.reduce(&s, .playerLeft(s.f(2).id)), [])
        XCTAssertEqual(try PerkDuel.reduce(&s, .playerLeft(PlayerID("nobody"))), [])
        // When only one is left standing in the round, it ends.
        s.fighters[1].hp = 0
        simulate(&s)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.lastRoundWinner, s.f(0).id)
    }

    func testLeavingTheLastRivalMidRoundEndsTheRound() throws {
        var s = combatState(at: [topLeft, topRight, bottomLeft])
        s.fighters[2].hp = 0
        simulate(&s)
        XCTAssertEqual(s.phase, .combat)
        _ = try PerkDuel.reduce(&s, .playerLeft(s.f(1).id))
        // Seat 2 is splatted but still at the table: the match goes on, seat 0 takes the round.
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.f(0).wins, 1)
    }

    func testLeavingDuringThePerkPick() throws {
        var s = pickingState(players: 3)
        let offer = s.f(1).offer
        _ = try PerkDuel.reduce(&s, .action(.pick(offer[0]), from: s.f(1).id))
        XCTAssertEqual(s.phase, .picking)
        _ = try PerkDuel.reduce(&s, .playerLeft(s.f(2).id))
        XCTAssertEqual(s.phase, .countdown, "nobody left to wait for")
        XCTAssertEqual(s.round, 2)
        XCTAssertTrue(s.f(2).offer.isEmpty)
        XCTAssertNil(PerkDuel.publicView(s).fighter(s.f(2).id))
    }

    func testEveryoneLeavingFinishesTheMatch() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 2)
        try sim.playerLeft(sim[0])
        XCTAssertNil(sim.result)
        try sim.playerLeft(sim[1])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[2]])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 2])
    }

    // MARK: Whole matches

    /// Scripted players who aim at the nearest rival, flick, strafe and pick the best perk — to a result.
    func testScriptedMatchReachesAResult() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 11)
        var seq = 0
        var guardSteps = 0
        while !sim.isOver && guardSteps < 30 * 60 * 15 {
            let view = sim.publicView()
            seq += 1
            for f in view.fighters {
                if view.phase == .picking {
                    let offer = sim.privateView(for: f.id).offer
                    if let perk = offer.last { try sim.send(.pick(perk), as: f.id) }
                    continue
                }
                guard f.alive, let target = PerkDuel.autoAimTarget(view, me: f.id) else { continue }
                let toward = target.position - f.position
                let strafe = (seq / 40) % 2 == 0 ? toward.perpendicular : -toward.perpendicular
                try sim.send(.input(PerkDuel.DuelInput(move: strafe.normalized, aim: toward.normalized, fire: true),
                                    seq: seq), as: f.id)
                if sim.publicView().phase == .picking { break }
            }
            try sim.step()
            guardSteps += 1
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(result.winners.count, 1)
        XCTAssertEqual(sim.state.fighters.first { $0.id == result.winners[0] }?.wins, 4)
    }

    // MARK: Coding

    func testCodableRoundTrip() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 5)
        try sim.step(PerkDuel.Tuning.countdownSteps + 3)
        try sim.send(input(aim: Vec2(1, 1), fire: true, seq: 1), as: sim[0])
        try sim.step(3)
        XCTAssertFalse(sim.state.shots.isEmpty)
        let decoded = try sim.codableRoundTrip()
        XCTAssertEqual(decoded, sim.state)

        let view = sim.publicView()
        let data = try GameCoding.encode(view)
        XCTAssertEqual(try GameCoding.decode(PerkDuel.PublicView.self, from: data), view)
        let priv = PerkDuel.PrivateView(offer: [.popcorn, .syrup, .skewer], ack: 4)
        XCTAssertEqual(try GameCoding.decode(PerkDuel.PrivateView.self, from: GameCoding.encode(priv)), priv)
        for action in [input(move: Vec2(0.5, 0.5), fire: true, dodges: 2, seq: 3), .pick(.leftovers)] {
            XCTAssertEqual(try GameCoding.decode(PerkDuel.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    func testSnapshotStaysSmall() throws {
        // A typical duel moment.
        var s = combatState()
        flick(&s, 0, at: topRight)
        let typical = try GameCoding.encode(PerkDuel.publicView(s)).count
        XCTAssertLessThan(typical, 500)

        // The worst case: four fighters with long perk lists, every flag set, every list full.
        var big = combatState(at: [topLeft, topRight, bottomLeft, bottomRight],
                              perks: Array(repeating: Perk.allCases + Perk.allCases.prefix(10), count: 4))
        for i in big.fighters.indices {
            big.fighters[i].pos = Vec2(123.456 + Double(i), 234.567)
            big.fighters[i].vel = Vec2(-123.45, 111.11)
            big.fighters[i].reload = 0.5
            big.fighters[i].dodgeTime = 0.1
            big.fighters[i].dodgeCooldown = 1.3
            big.fighters[i].slowTime = 1
            big.fighters[i].wins = 4
        }
        for k in 0..<100 {
            big.shots.append(PerkDuel.Shot(id: 9000 + k, owner: k % 4, pos: Vec2(123.4, 321.9), vel: .zero, radius: 12.6,
                                           damage: 1, bounces: 0, pierce: 0, life: 1, splits: 0, homing: 0, splash: 0,
                                           slow: 0, knock: 0, lifesteal: 0))
            big.slicks.append(PerkDuel.Slick(pos: Vec2(311.2, 399.9), owner: 3, life: 1))
            big.pops.append(PerkDuel.Pop(pos: Vec2(311.2, 399.9), kind: .knockout, steps: 3))
        }
        big.roundSteps = Int(20 * 30)
        let view = PerkDuel.publicView(big)
        XCTAssertEqual(view.shots.count, PerkDuel.Tuning.maxShots)
        XCTAssertEqual(view.slicks.count, PerkDuel.Tuning.maxSlicks)
        XCTAssertEqual(view.pops.count, PerkDuel.Tuning.maxPops)
        let bytes = try GameCoding.encode(view).count
        print("worst-case snapshot \(bytes) bytes, typical \(typical)")
        XCTAssertLessThan(bytes, 2400, "worst-case snapshot is \(bytes) bytes")
    }

    // MARK: Interpolation

    func testInterpolationBlendsFightersAndPeasById() {
        var s = combatState()
        flick(&s, 0, at: topRight)
        let a = PerkDuel.publicView(s)
        control(&s, 1, move: Vec2(0, 1))
        simulate(&s, 3)
        let b = PerkDuel.publicView(s)
        let mid = PerkDuel.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.fighters[1].y, (a.fighters[1].y + b.fighters[1].y) / 2, accuracy: 1e-9)
        XCTAssertEqual(mid.shots[0].x, (a.shots[0].x + b.shots[0].x) / 2, accuracy: 1e-9)
        // A new round is never blended with the last one.
        var c = b
        c.round += 1
        XCTAssertEqual(PerkDuel.interpolate(a, c, 0.5), c)
    }

    // MARK: Restarts, credit, results, determinism

    /// A phone that rebuilt its screen sends its dodge counter from 0 again: that is not a roll.
    func testRestartedPhoneDoesNotFireAStrayDodge() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        let p = sim[0]
        try sim.step(PerkDuel.Tuning.countdownSteps)
        XCTAssertEqual(sim.state.phase, .combat)
        try sim.send(input(dodges: 3, seq: 100), as: p)
        try sim.step()
        XCTAssertGreaterThan(sim.fighter(p).dodgeTime, 0, "a real press rolls")
        try sim.step(80)   // roll over, cooldown done
        XCTAssertEqual(sim.fighter(p).dodgeTime, 0)
        XCTAssertEqual(sim.fighter(p).dodgeCooldown, 0)
        try sim.send(input(dodges: 0, seq: 1), as: p)   // restarted numbering and counter
        try sim.step()
        XCTAssertEqual(sim.fighter(p).dodgeTime, 0, "no roll from the counter starting again")
        XCTAssertEqual(sim.fighter(p).lastSeq, 1)
        try sim.send(input(dodges: 1, seq: 2), as: p)   // the first press on the new screen
        try sim.step()
        XCTAssertGreaterThan(sim.fighter(p).dodgeTime, 0)
    }

    /// Restarting in the first seconds (the host has seen fewer than 60 inputs) is accepted at once; a copy a
    /// few numbers late is still dropped.
    func testAnEarlyRestartIsAcceptedAtOnce() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 1)
        let p = sim[0]
        for seq in 1...40 { try sim.send(input(move: Vec2(1, 0), seq: seq), as: p) }
        try sim.send(input(move: Vec2(0, 1), seq: 33), as: p)   // late copy
        XCTAssertEqual(sim.fighter(p).input.mx, 1)
        XCTAssertEqual(sim.fighter(p).lastSeq, 40)
        try sim.send(input(move: Vec2(-1, 0), seq: 1), as: p)   // restarted
        XCTAssertEqual(sim.fighter(p).input.mx, -1)
        XCTAssertEqual(sim.fighter(p).lastSeq, 1)
        XCTAssertEqual(sim.privateView(for: p).ack, 1)
        XCTAssertTrue(PerkDuel.Tuning.isStale(seq: 9, last: 12))
        XCTAssertFalse(PerkDuel.Tuning.isStale(seq: 1, last: 12))
        XCTAssertFalse(PerkDuel.Tuning.isStale(seq: 0, last: 12), "unnumbered inputs are never stale")
        XCTAssertTrue(PerkDuel.Tuning.isStale(seq: 150, last: 200))
        XCTAssertFalse(PerkDuel.Tuning.isStale(seq: 1, last: 200))
    }

    func testKnockoutsAreCreditedByName() {
        var s = combatState()
        s.fighters[1].hp = 15
        flick(&s, 0, at: topRight)
        var effects: [GameEffect] = []
        for _ in 0..<40 where s.phase == .combat { effects += simulate(&s) }
        XCTAssertFalse(s.f(1).alive)
        XCTAssertTrue(effects.contains(.announce("Ava splatted Ben!")), "\(effects)")
        XCTAssertEqual(s.f(0).knockouts, 1)
        XCTAssertEqual(s.f(1).knockouts, 0)

        // Nobody's pea: wilting.
        var w = combatState()
        w.fighters[1].hp = 0.5
        w.roundSteps = Int(PerkDuel.Tuning.zoneEnd * 30) + 1
        let wilt = simulate(&w)
        XCTAssertTrue(wilt.contains(.announce("Ben wilted!")), "\(wilt)")
        XCTAssertEqual(w.f(0).knockouts, 0)
    }

    func testResultsCountRoundsAndDescribeSplatsAndPerks() throws {
        var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight])
        s.phase = .finished
        s.matchWinner = s.f(0).id
        s.fighters[0].wins = 4
        s.fighters[0].knockouts = 6
        s.fighters[1].wins = 1
        s.fighters[1].knockouts = 1
        s.fighters[1].perks = [.rubberBand, .sniffer, .rubberBand]
        s.fighters[2].perks = [.tinyTot, .popcorn, .syrup, .popcorn]
        s.fighters[3].hasLeft = true
        let result = try XCTUnwrap(PerkDuel.result(s))
        XCTAssertEqual(result.scoreUnit, .rounds)
        XCTAssertEqual(result.standings.map(\.score), [4, 1, 0, 0])
        XCTAssertEqual(result.standings.map(\.detail), [
            "6 splats",
            "1 splat · Rubber Band ×2, Sniffer Sprout",
            "4 perks",
            "Left the table",
        ])
        var quiet = s
        quiet.fighters[0].knockouts = 0
        quiet.fighters[2].perks = [.tinyTot]
        let again = try XCTUnwrap(PerkDuel.result(quiet))
        XCTAssertNil(again.standings[0].detail, "nothing to add to the round count")
        XCTAssertEqual(again.standings[2].detail, "Tiny Tot")
        XCTAssertEqual(PerkDuel.resultDetail({ var f = s.f(2); f.perks = [.syrup]; f.knockouts = 0; return f }()),
                       "Sticky Syrup")
    }

    func testPeaIdsWrapLateAndInterpolationMatchesTheShooterToo() {
        var s = combatState()
        s.nextShotID = PerkDuel.Tuning.maxShotID
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.last?.id, PerkDuel.Tuning.maxShotID)
        XCTAssertEqual(s.nextShotID, 1)
        XCTAssertGreaterThan(PerkDuel.Tuning.maxShotID, 9999)

        let a = PerkDuel.publicView(s)
        var b = a
        b.shots[0].owner = 1   // a different pea that happens to reuse the id
        b.shots[0].x += 10
        let mid = PerkDuel.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.shots[0].x, b.shots[0].x, "unrelated peas are never blended")
    }

    /// Same seed and inputs give the same match, step for step (host simulation is deterministic).
    func testSimulationIsDeterministic() throws {
        func play() throws -> PerkDuel.State {
            var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: 21)
            for step in 0..<1500 {
                if sim.isOver { break }
                let view = sim.publicView()
                for (i, id) in sim.ids.enumerated() {
                    if view.phase == .picking {
                        if let perk = sim.privateView(for: id).offer.first { try sim.send(.pick(perk), as: id) }
                        continue
                    }
                    let a = Double(step + i * 13) / 17
                    try sim.send(input(move: Vec2(cos(a), sin(a)), aim: Vec2(-sin(a), cos(a)),
                                       fire: (step + i) % 7 != 0, dodges: step / 45, seq: step + 1), as: id)
                }
                try sim.step()
            }
            return sim.state
        }
        let first = try play()
        XCTAssertGreaterThan(first.round, 1, "the script gets past the first round")
        XCTAssertEqual(first, try play())
    }
}
