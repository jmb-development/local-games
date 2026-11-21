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
                let at = t.live + 0.05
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
            let at = t.live + 0.05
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
            // The pad waits out its guard after it came up (and, with steering, after the catch).
            let open = t.live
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

    /// On a live play (base running) the star is the throw the host makes if nobody picks (`ThrowChoice.auto`,
    /// `Baseball.bestLiveThrow`: the computer's own), on a base runners are running for; any base may be thrown to.
    func testTheBestLiveThrowIsLit() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase, bases: 1, running: true)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            XCTAssertEqual(t.phone.recommendedThrow, choice.auto)
            XCTAssertTrue(choice.targets.contains(choice.auto), "\(choice.targets)")
            XCTAssertTrue(choice.targets.contains(1), "the batter is running for first")
            let lit = Pad.bases.filter { t.phone.throwPadLook($0, at: t.live + 0.05) == .best }
            XCTAssertEqual(lit, [choice.auto])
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
                let at = t.live + 0.05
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

    /// The pad takes only a fresh, deliberate touch, steering or not: one that came down at least
    /// `BaseballClient.throwAfterChoice` (0.3 s) after the pad came up (the throw choice reached the phone), and,
    /// with steering (a catch can be a lift), at least `throwAfterCatch` after the catch (a backstop: it never ends
    /// later than the pad's own guard). Inside that it waits, a touch there throws nothing, and so does a touch that
    /// came down there and lifts once the pad is live (a tap counts from when it came down, not when it lifted).
    /// The next tap counts once the pad is live and `padTouchGap` has passed since that touch.
    func testThePadTakesOnlyATouchThatCameDownAfterItCameUp() throws {
        XCTAssertEqual(BaseballClient.throwAfterChoice, 0.3)
        XCTAssertEqual(BaseballClient.throwAfterCatch, 0.25)
        for chase in [true, false] {
            for caughtAfter in [0, 0.1] {
                let t = try spoonBallThrowing(chase: chase, caughtAfter: caughtAfter)
                let choice = try XCTUnwrap(t.sim.state.throwChoice)
                let shown = try XCTUnwrap(t.phone.throwChoiceAt)
                XCTAssertEqual(shown, t.chance.time + caughtAfter + 0.01, accuracy: 1e-9, "it came up with the view")
                let live = t.live
                XCTAssertGreaterThanOrEqual(live, shown + BaseballClient.throwAfterChoice - 1e-9)
                if chase {
                    let caught = try XCTUnwrap(t.phone.myCatchAt)
                    XCTAssertGreaterThanOrEqual(live, caught + BaseballClient.throwAfterCatch - 1e-9)
                }
                let early = shown + BaseballClient.throwAfterChoice - 0.01
                if early >= choice.opens {
                    XCTAssertEqual(t.phone.throwPadLook(1, at: early), .waiting, "steering \(chase)")
                }
                XCTAssertNil(t.phone.pressThrowPad(1, at: early), "inside the guard, steering \(chase)")
                XCTAssertNil(t.phone.pressThrowPad(1, at: live + 0.1, touchBegan: early),
                             "came down inside the guard, lifted after it")
                XCTAssertNil(t.phone.pressThrowPad(1, at: live + 0.1, touchBegan: live + 0.2), "not a touch to come")
                let look = t.phone.throwPadLook(1, at: live + 0.01)
                XCTAssertTrue(look == .live || look == .best, "\(look)")
                let after = max(choice.opens, try XCTUnwrap(t.phone.throwPadLive))
                XCTAssertEqual(after, max(live, early + BaseballClient.padTouchGap), accuracy: 1e-9)
                XCTAssertNotNil(t.phone.pressThrowPad(1, at: after + 0.1, touchBegan: after + 0.01), "a fresh tap")
            }
        }
    }

    /// The pad sits where the Catch disc was. A kid still mashing it as the ball arrives (a tap every 0.08 s, from
    /// before the catch until just short of the guard's end) throws nothing, steering or not: no tap that came down
    /// before the pad had been up `throwAfterChoice` reaches any base. Nor does a kid who keeps mashing well past
    /// the guard (8 taps a second, to 0.7 s past it): a tap counts only after a `padTouchGap` pause with no touch on
    /// the pad. The first tap after such a pause throws.
    func testMashingTheCatchDiscDoesNotThrowAsThePadComesUp() throws {
        XCTAssertEqual(BaseballClient.padTouchGap, 0.25)
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let shown = try XCTUnwrap(t.phone.throwChoiceAt)
            /// Steering: the button throws as the thumb comes down; without it, as it lifts.
            func tap(_ base: Int, down: Double) -> Baseball.Action? {
                t.phone.pressThrowPad(base, at: chase ? down : down + 0.05, touchBegan: down)
            }
            var down = t.chance.time - 0.4
            var taps = 0
            while down < shown + BaseballClient.throwAfterChoice - 1e-6 {
                for base in [1, 4] {
                    XCTAssertNil(tap(base, down: down), "a mash at \(down) threw to \(base), steering \(chase)")
                    taps += 1
                }
                down += 0.08
            }
            XCTAssertGreaterThan(taps, 10)
            // Still mashing, 8 a second, well past the guard: nothing.
            let past = shown + BaseballClient.throwAfterChoice + 0.7
            XCTAssertLessThan(past + 0.5, choice.lastPick, "the pick is still open after the pause")
            var last = down
            var pastGuard = 0
            while down < past {
                XCTAssertNil(tap(pastGuard % 2 == 0 ? 1 : 4, down: down), "a mash at \(down), steering \(chase)")
                if down >= max(choice.opens, shown + BaseballClient.throwAfterChoice) { pastGuard += 1 }
                last = down
                down += 0.125
            }
            XCTAssertGreaterThanOrEqual(pastGuard, 5, "taps after the guard")
            XCTAssertNil(t.phone.myThrow, "nothing thrown while mashing")
            XCTAssertEqual(try XCTUnwrap(t.phone.throwPadLive), last + BaseballClient.padTouchGap, accuracy: 1e-9)
            // Too short a pause is still mashing; a full one, then a tap, throws: picking still works.
            XCTAssertNil(tap(1, down: last + BaseballClient.padTouchGap - 0.02), "a pause too short")
            let after = last + BaseballClient.padTouchGap - 0.02 + BaseballClient.padTouchGap + 0.01
            XCTAssertNotNil(tap(1, down: after), "the tap after a pause")
        }
    }

    /// Each button takes the whole square round its circle (not only the circle): a touch anywhere in a button's
    /// square is that button, the nearer centre wins where two squares meet at the diamond's corners, and the
    /// middle of the diamond and the pad's corners are no button. The gaps between the circles are wider than they
    /// were (14 pt).
    func testEachButtonTakesItsWholeSquare() {
        XCTAssertEqual(Pad.gap, 14)
        for screen in Self.screens {
            for side in [Pad.buttonSide, Pad.largestButton] {
                let layout = Pad.Layout(size: screen.size, leading: screen.leading, trailing: screen.trailing,
                                        bottom: screen.bottom, buttonSide: side)
                let half = layout.buttonSide / 2
                for base in Pad.bases {
                    let c = layout.localCentre(of: base)
                    XCTAssertEqual(layout.base(atLocal: c), base)
                    // Just inside the circle's edge, every way.
                    for (dx, dy) in [(half - 1, 0), (0, half - 1), (1 - half, 0), (0, 1 - half)] as [(CGFloat, CGFloat)] {
                        XCTAssertEqual(layout.base(atLocal: CGPoint(x: c.x + dx, y: c.y + dy)), base)
                    }
                    // The two corners of the square on the button's outer side, outside its circle, are its own.
                    let out: (x: CGFloat, y: CGFloat)
                    switch Pad.spot(of: base)! {
                    case .top: out = (0, -1)
                    case .bottom: out = (0, 1)
                    case .left: out = (-1, 0)
                    case .right: out = (1, 0)
                    }
                    for sign in [-1, 1] as [CGFloat] {
                        let dx = out.x == 0 ? sign * (half - 1) : out.x * (half - 1)
                        let dy = out.y == 0 ? sign * (half - 1) : out.y * (half - 1)
                        XCTAssertEqual(layout.base(atLocal: CGPoint(x: c.x + dx, y: c.y + dy)), base,
                                       "\(Pad.label(base))'s outer corner")
                    }
                }
                // Every point of a square is that button or a nearer neighbour's, never nothing.
                var own = 0
                for base in Pad.bases {
                    let c = layout.localCentre(of: base)
                    for i in 0...8 {
                        for j in 0...8 {
                            let p = CGPoint(x: c.x - half + CGFloat(i) / 8 * 2 * half,
                                            y: c.y - half + CGFloat(j) / 8 * 2 * half)
                            guard let hit = layout.base(atLocal: p) else { XCTFail("\(p) is no button"); continue }
                            if hit == base {
                                own += 1
                            } else {
                                let other = layout.localCentre(of: hit)
                                XCTAssertLessThanOrEqual(hypot(p.x - other.x, p.y - other.y),
                                                         hypot(p.x - c.x, p.y - c.y) + 1e-9)
                            }
                        }
                    }
                }
                XCTAssertGreaterThan(own, 4 * 70, "nearly all of each square is its own button")
                // The middle of the diamond and the pad's own corners are no button.
                XCTAssertNil(layout.base(atLocal: CGPoint(x: layout.bounds.width / 2, y: layout.bounds.height / 2)))
                XCTAssertNil(layout.base(atLocal: CGPoint(x: 1, y: 1)))
                XCTAssertNil(layout.base(atLocal: CGPoint(x: layout.bounds.width - 1, y: layout.bounds.height - 1)))
            }
        }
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
        XCTAssertEqual(se.bounds.minX, 461, accuracy: 1)
        XCTAssertEqual(se.bounds.maxX, 655, accuracy: 1)
        XCTAssertEqual(se.bounds.minY, 171, accuracy: 1)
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

    /// When a touch coming down on the pad first counts (`BaseballClient.throwPadLive`, never before the pick
    /// opens; the phone's play clock started at 0, so its clock and the play's agree).
    var live: Double {
        max(sim.state.throwChoice?.opens ?? 0, phone.throwPadLive ?? .infinity)
    }
}

/// A grounder with runners on `bases`, fielded on the thrower's phone right as it reaches the glove, so a
/// throw choice is open on the host and the phone has the view with it (arrived 0.01 s later).
/// `caughtAfter`: the catch is made this long after the ball reaches the glove (inside the window), so the pick can open
/// before the fresh-touch guard on the catcher's phone has run out.
func spoonBallThrowing(chase: Bool, bases: Int = 7, seeds: ClosedRange<UInt64> = 1...800,
                       caughtAfter: Double = 0, running: Bool = false) throws -> SpoonBallThrowing {
    for seed in seeds {
        var rng = GameRNG(seed: seed &* 17 &+ 3)
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(Baseball.initialState(players: sim.players, seed: seed, chase: chase, running: running))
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
