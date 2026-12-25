import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// Info, setup, round flow to a match result, inputs and their validation, departures, coding.
final class BumperGameTests: XCTestCase {
    // MARK: Info and setup

    func testInfo() {
        let info = Bumper.info
        XCTAssertEqual(info.id, "bumper")
        XCTAssertEqual(info.tickRate, 30)
        XCTAssertTrue(info.sendsViewsUnreliably)
        XCTAssertTrue(info.sendsActionsUnreliably, "every action is a heartbeat-resent latest-state input")
        XCTAssertEqual(info.minPlayers, 2)
        XCTAssertEqual(info.maxPlayers, 6)
        XCTAssertLessThanOrEqual(info.maxPlayers, PlayerPalette.count)
        XCTAssertFalse(GameCategory.allCases.map(\.symbol).contains(info.symbol))
        XCTAssertTrue(info.categories.contains(.realtime))
        XCTAssertEqual(Bumper.botSupport.opponents, 1...5)
        // A big table needs fewer round wins (so it stays short), never fewer than two, and the rules say so.
        XCTAssertLessThan(Bumper.winsNeeded(players: 6), Bumper.winsNeeded(players: 2))
        XCTAssertGreaterThanOrEqual(Bumper.winsNeeded(players: 6), 2)
        XCTAssertTrue(info.rules.contains("Win \(Bumper.winsNeeded(players: 2)) rounds"))
        XCTAssertTrue(info.rules.contains("\(Bumper.winsNeeded(players: 4)) rounds when four or more"))
        // The safety net never cuts off a match that is still being decided by round wins: with every player one
        // win short, one more round decides it.
        for players in 2...6 {
            XCTAssertGreaterThanOrEqual(Bumper.maxRounds, players * (Bumper.winsNeeded(players: players) - 1) + 1)
        }
    }

    func testInitialStateLinesPucksUpInARingDuringTheCountdown() throws {
        var sim = GameSimulator<Bumper>(playerCount: 6, seed: 3)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .countdown)
        XCTAssertEqual(view.countdown, 3)
        XCTAssertEqual(view.round, 1)
        XCTAssertEqual(view.pucks.count, 6)
        for (i, a) in view.pucks.enumerated() {
            XCTAssertEqual(a.position.length, Bumper.panRadius * 0.55, accuracy: 0.1)
            for b in view.pucks[(i + 1)...] {
                XCTAssertGreaterThan(a.position.distance(to: b.position), 2 * Bumper.puckRadius)
            }
        }
        XCTAssertLessThan(view.butter.length, Bumper.panRadius * 0.45 + 0.1)
        // Pushing the stick during the countdown doesn't move anyone.
        try sim.stick(1, 0, seq: 1, as: sim[0])
        try sim.step(Bumper.firstCountdownSteps - 1)
        XCTAssertEqual(sim.publicView().phase, .countdown)
        XCTAssertEqual(sim.publicView().pucks[0], view.pucks[0])
        try sim.step()
        XCTAssertEqual(sim.publicView().phase, .fight)
        XCTAssertTrue(sim.effects.contains(.haptic(.medium, players: [])), "GO buzz")
        XCTAssertEqual(sim.publicView().timeLeft, Double(Bumper.roundTimeLimitSteps) * Bumper.dt)
    }

    func testEmptyMatchIsOverAtOnce() {
        let s = Bumper.initialState(players: [], seed: 1)
        XCTAssertEqual(s.phase, .finished)
        XCTAssertNotNil(Bumper.result(s))
    }

    func testTicksUseFixedStepsAndCapTheBacklog() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 3)
        try sim.tick(Bumper.dt * 0.5)
        XCTAssertEqual(sim.publicView().tick, 0)
        try sim.tick(Bumper.dt * 0.5)
        XCTAssertEqual(sim.publicView().tick, 1)
        try sim.tick(10)   // a long stall runs at most 5 steps
        XCTAssertEqual(sim.publicView().tick, 6)
        try sim.tick(.nan)
        XCTAssertEqual(sim.publicView().tick, 6)
    }

    // MARK: Round flow

    /// Ava chases Ben and bonks him off every round: round cards, fresh line-ups, then the match result.
    func testRoundFlowToMatchResult() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 5)
        let ava = sim[0], ben = sim[1]
        var seq = 0, dash = 0
        var roundsSeen: [Int] = []
        var guardSteps = 0
        while !sim.isOver, guardSteps < 30 * 600 {
            guardSteps += 1
            let view = sim.publicView()
            if view.phase == .fight, let a = view.puck(ava), let b = view.puck(ben), a.isActive, b.isActive {
                let dir = (b.position - a.position).normalized
                let ready = sim.privateView(for: ava).cooldown == 0
                if ready && a.position.distance(to: b.position) < 120 { dash += 1 }
                seq += 1
                try sim.stick(dir.x, dir.y, dash: dash, seq: seq, as: ava)
            }
            if view.phase == .roundOver, roundsSeen.last != view.round {
                roundsSeen.append(view.round)
                XCTAssertNotNil(view.roundWinner)
                XCTAssertEqual(view.countdown, Double(Bumper.roundOverSteps) * Bumper.dt, accuracy: 0.05)
            }
            try sim.step()
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [ava])
        XCTAssertEqual(result.standings.first?.score, sim.state.winsNeeded)
        XCTAssertEqual(result.headline, "Ava wins the match")
        XCTAssertEqual(result.standings.last?.playerID, ben)
        XCTAssertEqual(roundsSeen.count, sim.state.round)
        XCTAssertGreaterThanOrEqual(sim.state.round, sim.state.winsNeeded)
        let said = announcements(sim.effects)
        XCTAssertTrue(said.contains("Ava wins round 1"), "\(said)")
        XCTAssertTrue(said.contains("Ava knocked Ben off the pan"), "\(said)")
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [ava])))
        XCTAssertGreaterThan(sim.puck(ava).knockouts, 0)
        XCTAssertEqual(result.scoreUnit, .rounds)
        let kos = sim.puck(ava).knockouts
        XCTAssertEqual(result.standings[0].detail, kos == 1 ? "1 knockout" : "\(kos) knockouts",
                       "the detail adds knockouts rather than repeating the round wins")
    }

    func testANewRoundResetsThePan() {
        var s = fightState(players: 3, positions: [Vec2(0, 0), Vec2(Bumper.panRadius + 5, 0), Vec2(0, Bumper.panRadius + 5)])
        s.contestants = 3
        s.pucks[0].effect = .iron
        s.pucks[0].effectLeft = 100
        s.pucks[0].cooldown = 30
        s.fightSteps = 400
        simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.roundWinner, s.pucks[0].id)
        XCTAssertEqual(s.pucks[0].wins, 1)
        XCTAssertFalse(s.matchDecided)
        XCTAssertEqual(Bumper.publicView(s).roundWinner, s.pucks[0].id)
        simulate(&s, steps: Bumper.roundOverSteps)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 2)
        XCTAssertEqual(s.phaseSteps, Bumper.countdownSteps)
        XCTAssertEqual(s.radius, Bumper.panRadius)
        XCTAssertNil(Bumper.publicView(s).roundWinner)
        for p in s.pucks {
            XCTAssertEqual(p.status, .active)
            XCTAssertEqual(p.position.length, Bumper.panRadius * 0.55, accuracy: 1e-6)
            XCTAssertNil(p.effect)
            XCTAssertEqual(p.cooldown, 0)
        }
        XCTAssertEqual(s.pucks[0].wins, 1, "wins carry over")
    }

    func testTimeLimitGivesTheRoundToThePuckClosestToTheMiddle() {
        var s = fightState(players: 3, positions: [Vec2(-90, 0), Vec2(30, 20), Vec2(0, 100)])
        s.contestants = 3
        s.fightSteps = Bumper.roundTimeLimitSteps - 1
        s.radius = Bumper.minRadius
        s.pucks[0].position = Vec2(-50, 0)
        s.pucks[2].position = Vec2(0, 60)
        let effects = simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.roundWinner, s.pucks[1].id)
        XCTAssertTrue(announcements(effects).contains("Time is up. Closest to the middle wins"))
    }

    func testDoubleSplashScoresNobody() {
        var s = fightState(players: 2, positions: [Vec2(Bumper.panRadius - 1, 0), Vec2(-Bumper.panRadius + 1, 0)])
        s.contestants = 2
        s.fightSteps = Bumper.hotStep
        s.pucks[0].velocity = Vec2(100, 0)
        s.pucks[1].velocity = Vec2(-100, 0)
        let effects = simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertNil(s.roundWinner)
        XCTAssertEqual(s.pucks.map(\.wins), [0, 0])
        XCTAssertTrue(announcements(effects).contains("Nobody is left. Nobody wins round 1"))
    }

    func testMatchEndsAfterMaxRoundsEvenWithoutAWinner() throws {
        var s = fightState(players: 2, positions: [Vec2(Bumper.panRadius - 1, 0), Vec2(-Bumper.panRadius + 1, 0)])
        s.contestants = 2
        s.fightSteps = Bumper.hotStep
        s.round = Bumper.maxRounds
        s.pucks[0].wins = 1
        s.pucks[1].wins = 1
        s.pucks[0].velocity = Vec2(100, 0)
        s.pucks[1].velocity = Vec2(-100, 0)
        simulate(&s, steps: 1)
        XCTAssertTrue(s.matchDecided)
        XCTAssertEqual(Bumper.publicView(s).matchDecided, true)
        XCTAssertNil(Bumper.result(s), "the match-over card shows first")
        simulate(&s, steps: Bumper.roundOverSteps)
        XCTAssertEqual(s.phase, .finished)
        let result = try XCTUnwrap(Bumper.result(s))
        XCTAssertEqual(result.headline, "It's a tie")
        XCTAssertEqual(result.standings.map(\.rank), [1, 1])
    }

    func testWinnerCoastsSafelyThroughTheRoundOverCard() {
        var s = fightState(players: 2, positions: [Vec2(Bumper.panRadius - 30, 0), Vec2(-Bumper.panRadius + 1, 0)])
        s.contestants = 2
        s.fightSteps = Bumper.hotStep
        s.pucks[0].velocity = Vec2(400, 0)   // heading for the rim as the round ends
        s.pucks[1].velocity = Vec2(-100, 0)
        simulate(&s, steps: 1)
        XCTAssertEqual(s.roundWinner, s.pucks[0].id)
        simulate(&s, steps: 20)
        XCTAssertEqual(s.pucks[0].status, .active)
        XCTAssertLessThanOrEqual(s.pucks[0].position.length, s.radius)
    }

    // MARK: Inputs

    func testIllegalActions() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        XCTAssertThrowsError(try sim.stick(0, 1, seq: 1, as: PlayerID("stranger"))) {
            XCTAssertEqual(($0 as? GameError)?.message, "You're not playing in this match")
        }
        XCTAssertThrowsError(try sim.stick(.nan, 0, seq: 1, as: sim[0]))
        XCTAssertThrowsError(try sim.stick(0, .infinity, seq: 1, as: sim[0]))
        XCTAssertThrowsError(try sim.stick(0, -.infinity, seq: 1, as: sim[0]))
        XCTAssertThrowsError(try sim.stick(0, 1, seq: -3, as: sim[0])) {
            XCTAssertEqual(($0 as? GameError)?.message, "Those controls arrived scrambled")
        }
        XCTAssertThrowsError(try sim.stick(0, 1, dash: -1, seq: 1, as: sim[0]))
        XCTAssertEqual(sim.puck(sim[0]).stick, .zero, "rejected input changed nothing")
        XCTAssertEqual(sim.puck(sim[0]).lastSeq, 0)
        try sim.playerLeft(sim[1])
        XCTAssertTrue(sim.isOver)
        XCTAssertThrowsError(try sim.stick(0, 1, seq: 2, as: sim[0])) {
            XCTAssertEqual($0 as? GameError, .gameOver)
        }
    }

    func testDepartedPlayerCannotPlay() throws {
        var sim = GameSimulator<Bumper>(playerCount: 3, seed: 4)
        try sim.playerLeft(sim[2])
        XCTAssertThrowsError(try sim.stick(0, 1, seq: 1, as: sim[2]))
    }

    func testOutOfRangeSticksAreShortenedToFullPush() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        try sim.stick(5, 0, seq: 1, as: sim[0])
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(1, 0))
        try sim.stick(-30, 40, seq: 2, as: sim[0])
        XCTAssertTrue(sim.puck(sim[0]).stick.isApproximatelyEqual(to: Vec2(-0.6, 0.8)))
        try sim.stick(1e300, 1e300, seq: 3, as: sim[0])
        XCTAssertEqual(sim.puck(sim[0]).stick.length, 1, accuracy: 1e-9)
        try sim.stick(0.3, -0.4, seq: 4, as: sim[0])
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(0.3, -0.4), "in range: kept as is")
    }

    func testStaleInputsAreIgnoredAndARestartedSequenceIsAccepted() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        // During the countdown: the Bonk count is taken (no dash), the stick is held for "GO".
        try sim.stick(1, 0, dash: 4, seq: 70, as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 70)
        XCTAssertEqual(sim.privateView(for: sim[0]).dashAck, 4)
        try sim.skipCountdown()
        try sim.stick(0, 1, dash: 4, seq: 66, as: sim[0])   // a late copy: ignored, no error
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(1, 0))
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 70)
        // The phone rebuilt its screen: numbering (and the Bonk counter) start again.
        try sim.stick(0, 1, dash: 1, seq: 1, as: sim[0])
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(0, 1))
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 1)
        XCTAssertEqual(sim.privateView(for: sim[0]).dashAck, 1)
        XCTAssertGreaterThan(sim.puck(sim[0]).dashQueued, 0, "the restarted counter's first press still bonks")
    }

    /// A phone that rebuilds its screen in the first seconds (the host has seen fewer than 60 inputs) is not shut
    /// out until its new numbering catches up; late copies are still dropped.
    func testAnEarlyRestartIsAcceptedAtOnce() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let ava = sim[0]
        for seq in 1...40 { try sim.stick(1, 0, seq: seq, as: ava) }
        try sim.stick(0, 1, seq: 32, as: ava)   // a late copy
        XCTAssertEqual(sim.puck(ava).stick, Vec2(1, 0))
        XCTAssertEqual(sim.privateView(for: ava).ack, 40)
        try sim.skipCountdown()
        try sim.stick(-1, 0, seq: 1, as: ava)   // restarted numbering
        XCTAssertEqual(sim.puck(ava).stick, Vec2(-1, 0))
        XCTAssertEqual(sim.privateView(for: ava).ack, 1)
        XCTAssertEqual(sim.puck(ava).dashQueued, 0, "no Bonk from the restart itself")
        try sim.stick(0, -1, seq: 2, as: ava)
        XCTAssertEqual(sim.puck(ava).stick, Vec2(0, -1))
        // Early on, a copy a few numbers late is still a late copy.
        for seq in 3...12 { try sim.stick(0, -1, seq: seq, as: ava) }
        try sim.stick(1, 1, seq: 9, as: ava)
        XCTAssertEqual(sim.puck(ava).stick, Vec2(0, -1))
        XCTAssertEqual(sim.privateView(for: ava).ack, 12)
    }

    func testInputsExpireAfterOneSecondOfSilence() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        try sim.skipCountdown()
        try sim.stick(0.5, 0, seq: 1, as: sim[0])
        try sim.step(Bumper.inputTimeoutSteps)
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(0.5, 0), "still held after 29 silent steps")
        try sim.step()
        XCTAssertEqual(sim.puck(sim[0]).stick, .zero, "hands off after a second of silence")
        try sim.step(40)
        XCTAssertLessThan(sim.puck(sim[0]).velocity.length, 5, "and the puck coasts to a stop")
        try sim.stick(0, -1, seq: 2, as: sim[0])
        XCTAssertEqual(sim.puck(sim[0]).stick, Vec2(0, -1))
    }

    // MARK: Bonk

    func testDashFiresOnceThenNeedsToRecharge() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let me = sim[0]
        try sim.skipCountdown()
        try sim.stick(1, 0, dash: 1, seq: 1, as: me)
        try sim.step()
        let boosted = sim.puck(me).velocity.length
        XCTAssertGreaterThan(boosted, Bumper.dashBoost * 0.9)
        XCTAssertEqual(sim.publicView().puck(me)?.dashing, true)
        XCTAssertTrue(sim.effects.contains(.haptic(.light, players: [me])))
        XCTAssertEqual(sim.privateView(for: me).cooldown, Double(Bumper.dashCooldownSteps - 1) * Bumper.dt,
                       accuracy: 0.01)
        // Pressed again too early: nothing (the press is dropped once its short buffer runs out).
        try sim.stick(0, 0, dash: 2, seq: 2, as: me)
        try sim.step(Bumper.dashBufferSteps + 1)
        XCTAssertEqual(sim.puck(me).dashQueued, 0)
        let speedBefore = sim.puck(me).velocity.length
        try sim.step(Bumper.dashCooldownSteps)
        XCTAssertLessThan(sim.puck(me).velocity.length, speedBefore, "no second dash happened")
        XCTAssertEqual(sim.privateView(for: me).cooldown, 0)
        XCTAssertNil(sim.publicView().puck(me)?.dashing)
        // Ready again.
        try sim.stick(0, 1, dash: 3, seq: 3, as: me)
        try sim.step()
        XCTAssertGreaterThan(sim.puck(me).velocity.y, Bumper.dashBoost * 0.9)
    }

    func testAPressJustBeforeTheRechargeEndsStillFires() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let me = sim[0]
        try sim.skipCountdown()
        try sim.stick(0, 0, dash: 1, seq: 1, as: me)
        try sim.step(Bumper.dashCooldownSteps - 2)
        XCTAssertEqual(sim.puck(me).cooldown, 2)
        try sim.stick(1, 0, dash: 2, seq: 2, as: me)
        try sim.step(4)
        XCTAssertGreaterThan(sim.puck(me).velocity.x, Bumper.dashBoost * 0.8, "buffered press fired")
    }

    func testBonkPressesSurviveLostPacketsAndMergedPressesFireOnce() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let me = sim[0]
        try sim.skipCountdown()
        try sim.stick(0, 0, dash: 0, seq: 1, as: me)
        // seq 2 (dash 1) was lost on the unreliable channel; the heartbeat seq 3 repeats the count.
        try sim.stick(0, 0, dash: 1, seq: 3, as: me)
        try sim.step()
        XCTAssertGreaterThan(sim.puck(me).velocity.length, Bumper.dashBoost * 0.9)
        // The late seq 2 copy arrives afterwards: ignored.
        try sim.stick(1, 0, dash: 1, seq: 2, as: me)
        XCTAssertEqual(sim.puck(me).stick, .zero)
        // Three presses merged into one packet after the recharge: one dash.
        try sim.step(Bumper.dashCooldownSteps)
        try sim.stick(0, 0, dash: 4, seq: 4, as: me)
        try sim.step()
        XCTAssertEqual(sim.puck(me).cooldown, Bumper.dashCooldownSteps - 1)
        XCTAssertEqual(sim.puck(me).lastDash, 4)
    }

    func testBonkDuringTheCountdownIsIgnored() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let me = sim[0]
        try sim.stick(1, 0, dash: 1, seq: 1, as: me)
        try sim.skipCountdown()
        try sim.step()
        XCTAssertEqual(sim.puck(me).cooldown, 0, "no dash was spent")
        XCTAssertEqual(sim.privateView(for: me).dashAck, 1)
    }

    // MARK: Departures

    func testPlayerLeftMidRound() throws {
        var sim = GameSimulator<Bumper>(playerCount: 3, seed: 6)
        try sim.skipCountdown()
        try sim.step(30)
        try sim.playerLeft(sim[1])
        XCTAssertFalse(sim.isOver)
        XCTAssertEqual(sim.state.phase, .fight)
        XCTAssertNil(sim.publicView().puck(sim[1]))
        XCTAssertEqual(Bumper.privateView(sim.state, for: sim[1]), Bumper.PrivateView())
        XCTAssertTrue(announcements(sim.effects).contains("Ben left the game"))
        // Two left on the pan: the round carries on.
        try sim.step()
        XCTAssertEqual(sim.state.phase, .fight)
        try sim.playerLeft(sim[2])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[0]])
        XCTAssertEqual(result.headline, "Ava wins — everyone else left")
        XCTAssertEqual(result.standings.map(\.detail).suffix(2), ["Left the game", "Left the game"])
        try sim.playerLeft(sim[0])   // after the end: harmless
    }

    func testLeavingWithOnePuckLeftOnThePanEndsTheRoundForIt() throws {
        var s = fightState(players: 4, positions: [Vec2(0, 0), Vec2(100, 0), Vec2(-100, 0), Vec2(0, 100)])
        s.contestants = 4
        s.pucks[2].status = .out
        s.pucks[3].status = .out
        _ = try Bumper.reduce(&s, .playerLeft(s.pucks[1].id))
        XCTAssertEqual(s.phase, .fight)
        simulate(&s, steps: 1)
        XCTAssertEqual(s.phase, .roundOver)
        XCTAssertEqual(s.roundWinner, s.pucks[0].id)
    }

    func testEveryoneLeaving() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 6)
        try sim.playerLeft(sim[0])
        try sim.playerLeft(sim[1])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 2)
    }

    // MARK: Coding and views

    func testCodableRoundTripAndViewDecoding() throws {
        var sim = GameSimulator<Bumper>(playerCount: 3, seed: 8)
        try sim.skipCountdown()
        try sim.stick(0.5, -0.5, dash: 1, seq: 1, as: sim[0])
        try sim.step(20)
        let decoded = try sim.codableRoundTrip()
        XCTAssertEqual(decoded, sim.state)
        let pub = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Bumper.PublicView.self, from: GameCoding.encode(pub)), pub)
        let priv = sim.privateView(for: sim[0])
        XCTAssertEqual(try GameCoding.decode(Bumper.PrivateView.self, from: GameCoding.encode(priv)), priv)
        let action = Bumper.Action.input(x: 0.25, y: -1, dash: 7, seq: 9)
        XCTAssertEqual(try GameCoding.decode(Bumper.Action.self, from: GameCoding.encode(action)), action)
    }

    /// Six pucks with long ids, mid-round with a pickup, dashes and effects: the snapshot stays small and rounded.
    func testSnapshotForSixPucksIsSmall() throws {
        let long = (0..<6).map { PlayerInfo(id: PlayerID("Player-\($0)-8F3A2C9E1B"), name: "Toy \($0)", colorIndex: $0) }
        var s = Bumper.initialState(players: long, seed: 11)
        s.phase = .fight
        s.fightSteps = 300
        s.pickup = Bumper.Pickup(kind: .jelly, position: Vec2(12.345, -67.891), expiresAt: 400)
        s.roundWinner = long[0].id
        for i in s.pucks.indices {
            s.pucks[i].position = Vec2(-123.456 + Double(i) * 41.234, 98.765 - Double(i) * 33.3)
            s.pucks[i].velocity = Vec2(-234.567, 345.678)
            s.pucks[i].heading = -3.14159
            s.pucks[i].dashing = 3
            s.pucks[i].hitFlash = 2
            s.pucks[i].effect = .iron
            s.pucks[i].effectLeft = 77
            s.pucks[i].wins = 1
        }
        let pub = Bumper.publicView(s)
        let size = try GameCoding.encode(pub).count
        print("Bumper busy 6-puck snapshot: \(size) bytes")
        XCTAssertLessThan(size, 1100, "public view is \(size) bytes")
        for p in pub.pucks {
            for v in [p.x, p.y, p.vx, p.vy] { XCTAssertEqual(v, (v * 10).rounded() / 10) }
            XCTAssertEqual(p.heading, (p.heading * 100).rounded() / 100)
        }
        XCTAssertLessThan(try GameCoding.encode(Bumper.privateView(s, for: long[0].id)).count, 60)
        // A quiet moment (no flags) is much smaller.
        var quiet = Bumper.initialState(players: long, seed: 11)
        quiet.phase = .fight
        XCTAssertLessThan(try GameCoding.encode(Bumper.publicView(quiet)).count, 800)
    }

    /// No raw controls, RNG or input bookkeeping in the public view; a private view only describes its player.
    func testNoInformationLeak() throws {
        var sim = GameSimulator<Bumper>(playerCount: 3, seed: 8)
        try sim.skipCountdown()
        try sim.stick(0.73, 0.45, dash: 0, seq: 9137, as: sim[1])
        try sim.step()
        let json = String(decoding: try GameCoding.encode(sim.publicView()), as: UTF8.self)
        for secret in ["0.73", "0.45", "9137", "stick", "rng", "seq", "input", "s0", "lastHit", "knockouts"] {
            XCTAssertFalse(json.contains(secret), "public view leaks \(secret): \(json)")
        }
        XCTAssertEqual(sim.privateView(for: sim[1]).ack, 9137)
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 0, "ack is per player")
        XCTAssertEqual(sim.privateView(for: PlayerID("stranger")), Bumper.PrivateView())
    }

    func testSimulationIsDeterministic() throws {
        func play() throws -> Bumper.State {
            var sim = GameSimulator<Bumper>(playerCount: 4, seed: 21)
            try sim.skipCountdown()
            for step in 0..<500 {
                for (i, id) in sim.ids.enumerated() where sim.publicView().puck(id)?.isActive == true {
                    let a = Double(step + i * 13) / 17
                    try sim.stick(cos(a), sin(a), dash: step / 40, seq: step + 1, as: id)
                }
                try sim.step()
                if sim.isOver { break }
            }
            return sim.state
        }
        XCTAssertEqual(try play(), try play())
    }
}
