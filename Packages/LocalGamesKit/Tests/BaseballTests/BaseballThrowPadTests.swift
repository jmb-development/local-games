import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// The throw pad (`SpoonBallThrowPad`): four buttons under the right thumb, laid out like the diamond, that replace
/// tapping base rings on the field. Each button throws to its own base, only the player who made the catch gets
/// it and only while the pick is open, the fresh-touch guard after a steered catch still holds, the host throws
/// for a player who doesn't pick exactly as before, and the pad fits a 667 x 375 phone (and bigger ones, either
/// way round) clear of the HUD. Played with steering on and off, as the throw and camera suites are.
final class BaseballThrowPadTests: XCTestCase {
    typealias B = Baseball
    typealias Pad = SpoonBallThrowPad

    // MARK: The mapping

    /// Top second, right first, left third, bottom home: the diamond as seen from home plate, and each button is
    /// drawn where its spot says.
    func testEachSpotIsItsBase() {
        XCTAssertEqual(Pad.base(at: .top), 2)
        XCTAssertEqual(Pad.base(at: .right), 1)
        XCTAssertEqual(Pad.base(at: .left), 3)
        XCTAssertEqual(Pad.base(at: .bottom), 4)
        for spot in Pad.Spot.allCases { XCTAssertEqual(Pad.spot(of: Pad.base(at: spot)), spot) }
        XCTAssertNil(Pad.spot(of: 0))
        XCTAssertNil(Pad.spot(of: 5))
        XCTAssertEqual(Set(Pad.bases), [1, 2, 3, 4])
        XCTAssertEqual(Pad.bases.map(Pad.label), ["1st", "2nd", "3rd", "Home"])
        let layout = Pad.Layout(size: CGSize(width: 667, height: 375))
        let first = layout.frame(of: 1), second = layout.frame(of: 2), third = layout.frame(of: 3), home = layout.frame(of: 4)
        XCTAssertLessThan(second.midY, first.midY, "second above first")
        XCTAssertEqual(second.midX, home.midX, accuracy: 1e-9)
        XCTAssertGreaterThan(home.midY, first.midY, "home at the bottom")
        XCTAssertGreaterThan(first.midX, second.midX, "first on the right")
        XCTAssertLessThan(third.midX, second.midX, "third on the left")
        XCTAssertEqual(first.midY, third.midY, accuracy: 1e-9)
    }

    /// With the bases loaded every base is live: each button sends a throw to its own base, on either build.
    func testEachButtonThrowsToItsBase() throws {
        for chase in [true, false] {
            for spot in Pad.Spot.allCases {
                let t = try spoonBallThrowing(chase: chase)
                let choice = try XCTUnwrap(t.sim.state.throwChoice)
                XCTAssertEqual(choice.targets, [1, 2, 3, 4], "bases loaded: a force at every base")
                let at = max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) + 0.05
                let action = try XCTUnwrap(t.phone.pressThrowPad(Pad.base(at: spot), at: at), "\(spot), steering \(chase)")
                guard case let .throwTo(attempt) = action else { return XCTFail("\(action)") }
                XCTAssertEqual(attempt.base, Pad.base(at: spot), "\(spot)")
                XCTAssertEqual(attempt.time, at, accuracy: 1e-3)
                XCTAssertEqual(t.phone.throwPadLook(Pad.base(at: spot), at: at), .picked)
                for other in Pad.bases where other != Pad.base(at: spot) {
                    XCTAssertEqual(t.phone.throwPadLook(other, at: at), .done)
                }
                // The host takes it as it took a tapped ring.
                var sim = t.sim
                while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
                try sim.send(action, as: t.thrower)
                XCTAssertEqual(sim.state.hit?.throwTo, Pad.base(at: spot))
            }
        }
    }

    /// A base with no play on it is on the pad (the diamond never changes shape) but quiet, and takes no touch.
    func testABaseWithNoPlayIsQuietAndTakesNoTouch() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase, bases: 3)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            XCTAssertEqual(choice.targets, [1, 2, 3])
            let at = max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) + 0.05
            XCTAssertEqual(t.phone.throwPadLook(4, at: at), .idle)
            XCTAssertNil(t.phone.pressThrowPad(4, at: at), "no force at home")
            XCTAssertNil(t.phone.pressThrowPad(0, at: at), "not a pad button")
            XCTAssertNotNil(t.phone.pressThrowPad(3, at: at))
        }
    }

    // MARK: Who gets it, and when

    /// Only the player who made the catch sees the pad; everyone else (a teammate, the batting side) watches. On
    /// the thrower's phone the buttons wait until the pick opens, are live inside it, and close with it.
    func testOnlyTheThrowerGetsThePadAndOnlyInsideTheWindow() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let view = t.sim.publicView()
            for other in t.sim.state.players where other != t.thrower {
                let phone = BaseballClient(me: other)
                phone.steeringEnabled = chase
                phone.receive(view, at: 0)
                XCTAssertFalse(phone.showsThrowPad, "\(other) watches")
                for base in Pad.bases {
                    XCTAssertEqual(phone.throwPadLook(base, at: choice.opens + 0.5), .idle)
                    XCTAssertNil(phone.pressThrowPad(base, at: choice.opens + 0.5))
                }
                XCTAssertEqual(phone.throwTargets(at: choice.opens + 0.5), choice.targets, "the markers show it")
            }
            let phone = t.phone
            XCTAssertTrue(phone.showsThrowPad)
            // With steering the pad also waits out the fresh-touch guard after the catch.
            let open = chase ? max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) : choice.opens
            if open > t.chance.time + 0.02 {
                XCTAssertEqual(phone.throwPadLook(1, at: open - 0.01), .waiting, "steering \(chase)")
                XCTAssertNil(phone.pressThrowPad(1, at: open - 0.01))
            }
            for base in choice.targets {
                let look = phone.throwPadLook(base, at: open + 0.1)
                XCTAssertTrue(look == .live || look == .best, "base \(base): \(look)")
            }
            XCTAssertEqual(phone.throwPadLook(1, at: choice.lastPick + 0.01), .done, "the window has closed here")
            XCTAssertNil(phone.pressThrowPad(1, at: choice.lastPick + 0.01))
            XCTAssertNotNil(phone.pressThrowPad(1, at: choice.lastPick - 0.01))
            XCTAssertNil(phone.pressThrowPad(2, at: choice.lastPick - 0.005), "one throw per play")
        }
    }

    /// The best throw is lit on exactly one live button: the computer fielder's pick (`Baseball.bestThrow`), the
    /// lead runner's force when it beats them.
    func testTheBestThrowIsLit() throws {
        var leadForces = 0
        for chase in [true, false] {
            for bases in [1, 3, 7] {
                let t = try spoonBallThrowing(chase: chase, bases: bases)
                let choice = try XCTUnwrap(t.sim.state.throwChoice)
                let chance = try XCTUnwrap(t.sim.state.chance)
                let best = B.bestThrow(chance: chance, choice: choice, bases: bases, outs: t.sim.state.outs)
                XCTAssertEqual(t.phone.recommendedThrow, best)
                let at = max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) + 0.05
                let lit = Pad.bases.filter { t.phone.throwPadLook($0, at: at) == .best }
                XCTAssertEqual(lit, [best], "bases \(bases), steering \(chase)")
                XCTAssertTrue(choice.targets.contains(best))
                if best == choice.targets.max() { leadForces += 1 }
            }
        }
        XCTAssertGreaterThan(leadForces, 0, "the lead runner's force is lit when it beats them")
    }

    /// A player who doesn't pick: the host throws to the usual base when the window has closed on their phone and
    /// their round trip has had time, the same as before the pad (the pad sends nothing until it is touched).
    func testTheAutoThrowIsUnchanged() throws {
        for chase in [true, false] {
            var t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let record = try XCTUnwrap(t.sim.state.ifFielded)
            let chance = try XCTUnwrap(t.sim.state.chance)
            let bases = t.sim.state.bases, outs = t.sim.state.outs
            // The host waits out the window on the thrower's phone, their round trip and the call's jitter.
            let due = t.sim.state.phaseSteps
            XCTAssertGreaterThanOrEqual(due, Int(((choice.closes + choice.wait) * B.stepRate).rounded(.up)))
            while t.sim.state.throwChoice != nil {
                XCTAssertLessThan(t.sim.state.step - t.sim.state.phaseStep, due, "steering \(chase)")
                try t.sim.tick(B.dt)
            }
            XCTAssertEqual(t.sim.state.step - t.sim.state.phaseStep, due, "thrown for them right at the wait's end")
            let hit = try XCTUnwrap(t.sim.state.hit)
            let elapsed = Double(due) * B.dt
            let expected = B.throwResult(record, chance: chance, choice: choice, to: choice.auto, at: elapsed,
                                         bases: bases, outs: outs)
            XCTAssertEqual(hit.throwTo, choice.auto)
            XCTAssertEqual(hit.kind, expected.kind)
            XCTAssertEqual(hit.runners, expected.runners)
            XCTAssertEqual(try XCTUnwrap(hit.throwAt), try XCTUnwrap(expected.throwAt), accuracy: 0.011)
            // Every pad button is closed on the phone by then.
            for base in Pad.bases {
                XCTAssertNil(t.phone.pressThrowPad(base, at: choice.closes + choice.wait))
            }
        }
    }

    /// With steering (a catch can be a lift), the pad takes only a fresh touch: nothing within
    /// `BaseballClient.throwAfterCatch` (0.25 s) of the catch on this phone, so the catching thumb lifting or
    /// still sliding never throws. Without steering a button takes a tap straight away, as the rings did.
    func testTheFreshTouchGuardHoldsOffThePad() throws {
        XCTAssertEqual(BaseballClient.throwAfterCatch, 0.25)
        var guarded = 0
        for seeds in [1...800, 801...1600] as [ClosedRange<UInt64>] {
            for chase in [true, false] {
                // Caught a beat after the ball reached the glove: the host opens the pick a quarter second after
                // the ball, before the guard on this phone (a quarter second after the catch) has run out.
                guard let t = try? spoonBallThrowing(chase: chase, seeds: seeds, caughtAfter: 0.1) else { continue }
                let choice = try XCTUnwrap(t.sim.state.throwChoice)
                let caught = t.chance.time + 0.1
                let inGuard = caught + BaseballClient.throwAfterCatch - 0.01
                let after = caught + BaseballClient.throwAfterCatch + 0.01
                guard choice.opens < inGuard else { continue }
                if chase {
                    XCTAssertEqual(t.phone.throwPadLook(1, at: inGuard), .waiting)
                    XCTAssertNil(t.phone.pressThrowPad(1, at: inGuard), "the catch's own thumb")
                    XCTAssertNotNil(t.phone.pressThrowPad(1, at: max(after, choice.opens + 0.01)))
                    guarded += 1
                } else {
                    XCTAssertNotNil(t.phone.pressThrowPad(1, at: max(inGuard, choice.opens + 0.01)))
                }
            }
        }
        XCTAssertGreaterThan(guarded, 0, "a steered catch whose pick opens inside the guard")
    }

    // MARK: On screen

    /// The phones the game is played on in landscape, with their safe areas (leading, trailing, bottom): the SE
    /// (none), a 6.1-inch phone with a notch, Dynamic Island phones of two sizes, and an island on one side only,
    /// either way round (the game turns with the phone).
    static let screens: [(size: CGSize, leading: CGFloat, trailing: CGFloat, bottom: CGFloat)] = [
        (CGSize(width: 667, height: 375), 0, 0, 0),
        (CGSize(width: 844, height: 390), 47, 47, 21),
        (CGSize(width: 852, height: 393), 59, 59, 21),
        (CGSize(width: 932, height: 430), 59, 59, 21),
        (CGSize(width: 852, height: 393), 59, 0, 21),
        (CGSize(width: 852, height: 393), 0, 59, 21),
    ]

    /// `outer` holds `inner` (to a hundredth of a point).
    static func holds(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minX >= outer.minX - 0.01 && inner.maxX <= outer.maxX + 0.01
            && inner.minY >= outer.minY - 0.01 && inner.maxY <= outer.maxY + 0.01
    }

    /// Every button is at least 60 pt (72 by default, up to 88 with large text), wholly inside the safe area,
    /// apart from its neighbours, clear of the app chrome, the scoreboard and the bottom-left column, and in reach
    /// of a right thumb resting in the bottom-right corner.
    func testThePadFitsAndClearsTheHUD() {
        XCTAssertEqual(Pad.Layout(size: CGSize(width: 667, height: 375), buttonSide: 40).buttonSide, 72,
                       "never smaller than the default")
        XCTAssertEqual(Pad.Layout(size: CGSize(width: 667, height: 375), buttonSide: 200).buttonSide, 88,
                       "large text grows it only so far")
        for screen in Self.screens {
            for side in [Pad.buttonSide, 80, Pad.largestButton] {
                let layout = Pad.Layout(size: screen.size, leading: screen.leading, trailing: screen.trailing,
                                        bottom: screen.bottom, buttonSide: side)
                let safe = CGRect(x: screen.leading, y: 0, width: screen.size.width - screen.leading - screen.trailing,
                                  height: screen.size.height - screen.bottom)
                let at = "\(screen.size) \(screen.leading)/\(screen.trailing) at \(side)"
                XCTAssertTrue(Self.holds(safe, layout.bounds), at)
                for (rect, name) in layout.hud {
                    XCTAssertFalse(layout.bounds.intersects(rect), "the pad over the \(name) on \(at)")
                }
                let corner = CGPoint(x: safe.maxX, y: safe.maxY)
                var frames: [CGRect] = []
                for base in Pad.bases {
                    let f = layout.frame(of: base)
                    XCTAssertGreaterThanOrEqual(f.width, 60, at)
                    XCTAssertTrue(Self.holds(safe, f), "\(base) on \(at)")
                    XCTAssertTrue(Self.holds(layout.bounds, f), "\(base) inside the pad's square on \(at)")
                    XCTAssertLessThanOrEqual(hypot(f.midX - corner.x, f.midY - corner.y), 245,
                                             "\(Pad.label(base)) out of the thumb's reach on \(at)")
                    frames.append(f)
                }
                for (i, a) in frames.enumerated() {
                    for b in frames[(i + 1)...] {
                        // Circles: centre distance minus the two radii is the clear gap.
                        let gap = hypot(a.midX - b.midX, a.midY - b.midY) - a.width
                        XCTAssertGreaterThanOrEqual(gap, Pad.gap - 0.01, at)
                    }
                }
                // The local centres lay the same buttons out inside the pad's own square.
                for base in Pad.bases {
                    let c = layout.localCentre(of: base)
                    XCTAssertEqual(c.x + layout.bounds.minX, layout.frame(of: base).midX, accuracy: 1e-9)
                    XCTAssertEqual(c.y + layout.bounds.minY, layout.frame(of: base).midY, accuracy: 1e-9)
                }
            }
        }
        // The SE's numbers in the comments.
        let se = Pad.Layout(size: CGSize(width: 667, height: 375))
        XCTAssertEqual(se.bounds.minX, 467, accuracy: 1)
        XCTAssertEqual(se.bounds.maxX, 655, accuracy: 1)
        XCTAssertEqual(se.bounds.minY, 177, accuracy: 1)
        XCTAssertEqual(se.bounds.maxY, 365, accuracy: 1)
    }
}

// MARK: - A table with a throw to pick (shared with `BaseballThrowMeterTests`)

struct SpoonBallThrowing {
    var sim: Table
    var chance: Baseball.FieldChance
    /// The player whose catch it is, and their phone (which made the catch at `chance.time`).
    var thrower: PlayerID
    var phone: BaseballClient
}

/// A grounder with runners on `bases`, fielded on the thrower's phone right as it reaches the glove, so a
/// throw choice is open on the host and the phone has the view with it (arrived 0.01 s later).
/// `caughtAfter`: the catch is made this long after the ball reaches the glove (inside the window), so the pick can open
/// before the fresh-touch guard on the catcher's phone has run out.
func spoonBallThrowing(chase: Bool, bases: Int = 7, seeds: ClosedRange<UInt64> = 1...800,
                       caughtAfter: Double = 0) throws -> SpoonBallThrowing {
    for seed in seeds {
        var rng = GameRNG(seed: seed &* 17 &+ 3)
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(Baseball.initialState(players: sim.players, seed: seed, chase: chase))
        sim.state.bases = bases
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
        let y = Double.random(in: -0.6...0.6, using: &rng)
        try sim.send(.pitch(Baseball.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { continue }
        let late = Double.random(in: -0.08...0.08, using: &rng)
        while Baseball.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(Baseball.dt) }
        try sim.send(.swing(Baseball.Swing(pitch: p.number, time: p.plateTime + late,
                                    height: p.y + Double.random(in: 0.15...0.4, using: &rng),
                                    power: Double.random(in: 0.2...0.7, using: &rng))), as: batter)
        guard let chance = sim.state.chance, chance.hang == 0, let fielded = sim.state.ifFielded,
              Baseball.throwTargets(for: fielded, bases: bases) != nil else { continue }
        let thrower = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        let phone = BaseballClient(me: thrower)
        phone.steeringEnabled = chase
        phone.receive(sim.publicView(), at: 0)
        while Baseball.phaseElapsed(sim.state) < chance.time + caughtAfter - 1e-9 { try sim.tick(Baseball.dt) }
        guard case let .field(attempt)? = phone.field(at: chance.time + caughtAfter), phone.myCatchMade == true else { continue }
        try sim.send(.field(attempt), as: thrower)
        guard sim.state.throwChoice != nil else { continue }
        phone.receive(sim.publicView(), at: chance.time + caughtAfter + 0.01)
        return SpoonBallThrowing(sim: sim, chance: chance, thrower: thrower, phone: phone)
    }
    throw XCTSkip("no throw to pick")
}
