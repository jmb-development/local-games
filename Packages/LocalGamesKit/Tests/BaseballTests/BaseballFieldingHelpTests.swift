import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// What a fielding phone has under its thumbs on a ball in play, and what it says when there is nothing to press
/// (John's playtest: "the Catch/Dive buttons aren't always there", "the throw stuff wasn't always showing up").
/// Every moment of a live play, from the crack to the board, a phone on the fielding side either has the controls
/// for what it can do, or the play line says why not (`SpoonBallFieldingWait`).
final class BaseballFieldingHelpTests: XCTestCase {
    typealias B = Baseball

    /// A table with base running on and a ball in play that `accept` likes (from random swings), at contact.
    private func ballInPlay(bases: Int, seeds: Int = 3000, _ accept: (Table) -> Bool) throws -> Table {
        var rng = GameRNG(seed: 11)
        for seed in 1...UInt64(seeds) {
            var sim = Table(playerCount: 2, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true))
            sim.state.bases = bases
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            let over = Double.random(in: -0.35...0.35, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                         as: try XCTUnwrap(sim.state.batter))
            if sim.state.phase == .play, sim.state.chance != nil || sim.state.hit != nil, accept(sim) { return sim }
        }
        throw XCTSkip("no such play found")
    }

    /// A phone for `me` that has followed the play from its start (its clock is the play clock).
    private func phone(_ me: PlayerID, _ sim: Table) -> BaseballClient {
        let phone = BaseballClient(me: me)
        phone.steeringEnabled = true
        phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        return phone
    }

    /// The fielding side's player (one a side: they field every chance).
    private func fielder(_ sim: Table) -> PlayerID { sim.state.teams[1 - sim.state.half][0] }

    /// A clean hit nobody can reach: the fielder has nothing to press while the ball is loose ("Getting the ball",
    /// the column stepped aside for the play line), then the throw pad comes up at the pick-up for as long as
    /// anyone is on the bases, even when no throw could get anyone yet, and any base takes the throw. Was: no pad
    /// at all on such a hit (no base where a throw would get someone), and the host threw for the player.
    func testAHitNobodyReachesGivesTheFielderThePadAtThePickUp() throws {
        var sim = try ballInPlay(bases: 0) {
            $0.state.chance == nil && $0.state.hit.map { $0.kind != .homeRun && $0.fieldTime > 1.5 } == true
        }
        let me = fielder(sim)
        // Two phones of mine from the crack (their clocks start with the play): one throws, one only watches.
        let p = phone(me, sim), watching = phone(me, sim)
        let view = sim.publicView()
        XCTAssertEqual(SpoonBallControlSet.current(p, view: view), .idle)
        XCTAssertEqual(p.fieldingWait(at: B.phaseElapsed(sim.state)), .gettingTheBall)
        XCTAssertTrue(SpoonBallPlayLine.isUp(view, me: me), "the column steps aside for the play line")
        XCTAssertFalse(SpoonBallPlayLine.isUp(view, me: sim.state.batter!), "the batting side keeps its column")
        // Until the pick-up.
        while sim.state.throwChoice == nil, sim.state.phase == .play { try sim.tick(B.dt) }
        let choice = try XCTUnwrap(sim.state.throwChoice, "the fielder picks it up and the throw is picked")
        XCTAssertEqual(choice.thrower, me)
        p.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        XCTAssertTrue(p.showsThrowPad, "the pad is up the moment the ball is in hand (targets \(choice.targets))")
        XCTAssertEqual(SpoonBallControlSet.current(p, view: sim.publicView()), .throwPick(pad: true))
        XCTAssertNil(p.fieldingWait(at: B.phaseElapsed(sim.state)), "the pad is the thing to press")
        // Every base takes a throw on a live play; the star only where a throw would get someone.
        let at = max(choice.opens, B.phaseElapsed(sim.state) + BaseballClient.throwAfterChoice) + 0.05
        for base in SpoonBallThrowPad.bases {
            let look = p.throwPadLook(base, at: at)
            XCTAssertTrue(look == .live || look == .best, "base \(base): \(look)")
            if look == .best { XCTAssertTrue(choice.targets.contains(base)) }
        }
        if choice.targets.isEmpty { XCTAssertNil(p.recommendedThrow, "no star when a throw gets nobody") }
        let base = (1...4).first { !choice.targets.contains($0) } ?? 2
        // A tap on the pad throws there at once (no timing check, Nov 24).
        let action = try XCTUnwrap(p.pressThrowPad(base, at: at))
        while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
        try sim.send(action, as: me)
        XCTAssertEqual(sim.state.hit?.throwTo, base, "the host takes a throw to any base on a live play")
        // Thrown: nothing to press; my throw's note, then the call.
        p.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        XCTAssertEqual(SpoonBallControlSet.current(p, view: sim.publicView()), .idle)
        // My own throw too (the play line says where it went for a beat first, then this): it used to be nil, and
        // the line fell back on how my catch went ("Juggled it, got it!") until the call.
        XCTAssertEqual(p.fieldingWait(at: B.phaseElapsed(sim.state)), .throwOnItsWay)
        // A phone that didn't make the throw waits for it.
        watching.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        XCTAssertEqual(watching.fieldingWait(at: B.phaseElapsed(sim.state)), .throwOnItsWay)
    }

    /// A ball caught with nobody left on the bases (a fly with them empty): no pad, nothing to throw.
    func testACaughtFlyWithTheBasesEmptyHasNoPad() throws {
        var sim = try ballInPlay(bases: 0) { sim in
            guard let chance = sim.state.chance, chance.hang > 0 else { return false }
            return sim.state.ifFielded?.kind == .flyOut
        }
        let me = fielder(sim)
        let chance = try XCTUnwrap(sim.state.chance)
        while B.phaseElapsed(sim.state) < chance.time { try sim.tick(B.dt) }
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: me)
        XCTAssertNotNil(sim.state.throwChoice)
        let p = phone(me, sim)
        XCTAssertFalse(p.showsThrowPad, "the batter is out and nobody is on")
    }

    /// Two on a side: the ball is the fielder's, not the pitcher's. The pitcher's phone has nothing to press (no
    /// dead Catch disc any more) and says whose ball it is; the fielder's has the stick.
    func testATeammatesBallSaysWhose() throws {
        for seed in UInt64(1)...400 {
            var rng = GameRNG(seed: seed)
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true))
            let pitcher = try XCTUnwrap(sim.state.pitcher)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
            let p = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y + Double.random(in: 0...0.4, using: &rng),
                                        power: 0.5)), as: try XCTUnwrap(sim.state.batter))
            guard let chance = sim.state.chance, let by = chance.by, by != pitcher else { continue }
            let view = sim.publicView()
            let mound = phone(pitcher, sim)
            XCTAssertEqual(SpoonBallControlSet.current(mound, view: view), .idle)
            XCTAssertEqual(mound.fieldingWait(at: 0.1), .teammatesBall(by))
            XCTAssertEqual(mound.fieldingWait(at: 0.1)?.words { $0 == by ? "Sam" : "?" }, "Sam's ball")
            let glove = phone(by, sim)
            XCTAssertEqual(SpoonBallControlSet.current(glove, view: view), .stickFielding)
            XCTAssertNil(glove.fieldingWait(at: 0.1))
            return
        }
        throw XCTSkip("no teammate's chance found")
    }

    /// Dive is never a second button: the one button says Dive exactly when a dive is the try
    /// (`diveIsTheTry`), and the right thumb's press is then the dive, one press.
    func testDiveIsTheOneButtonsPress() throws {
        // Somewhere in the sweep: a run coming up just short, where the press dives.
        for seed in UInt64(1)...3000 {
            var rng = GameRNG(seed: seed)
            var sim = Table(playerCount: 2, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true))
            // Pro: a fielder whose run is opened on the stick and then let be stands where they are.
            sim.state.difficulty = .pro
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let pitch = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < pitch.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime,
                                        height: pitch.y + Double.random(in: -0.3...0.4, using: &rng),
                                        power: Double.random(in: 0.3...1, using: &rng))), as: try XCTUnwrap(sim.state.batter))
            guard let chance = sim.state.chance, chance.dive else { continue }
            let me = fielder(sim)
            let p = phone(me, sim)
            _ = p.stickOpened(now: B.phaseElapsed(sim.state))
            let band = B.chaseBandOpens(chance) + 0.01
            guard p.diveIsTheTry(at: band) else { continue }
            let sent = p.rightThumbPress(at: band)
            guard case let .field(attempt)? = sent.last else { return XCTFail("\(sent)") }
            XCTAssertNotNil(attempt.diveToward, "the press is the dive")
            return
        }
        throw XCTSkip("no dive found")
    }
}
