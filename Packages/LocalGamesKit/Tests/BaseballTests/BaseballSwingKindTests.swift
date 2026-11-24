import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The three swings (`Baseball.SwingKind`): their shapes, the wire, the spoon's neck, bunts, and the after-swing
/// words. The outcome rates for a modelled person are in `BaseballFlightBalanceTests`.
final class BaseballSwingKindTests: XCTestCase {
    typealias B = Baseball

    /// Swing is the old half-power swing exactly; Power a smaller bowl and a tighter window with the old full
    /// load's boost and some lift; the bunt a wide, flat bowl. A swing with no kind is judged as it always was.
    func testTheShapes() {
        let swing = B.swingShape(kind: .swing, power: 0)
        let half = B.swingShape(kind: nil, power: B.mediumSwingPower)
        XCTAssertEqual(swing.reachX, half.reachX, accuracy: 1e-12)
        XCTAssertEqual(swing.window, half.window, accuracy: 1e-12)
        XCTAssertEqual(swing.power, half.power)
        let power = B.swingShape(kind: .power, power: 0)
        XCTAssertLessThan(power.reachX, swing.reachX)
        XCTAssertLessThan(power.window, swing.window)
        XCTAssertGreaterThan(B.powerBoost(power.power), B.powerBoost(1), "more than the old full load's boost")
        XCTAssertGreaterThan(power.lift, 0)
        let bunt = B.swingShape(kind: .bunt, power: 0)
        XCTAssertGreaterThan(bunt.reachX, bunt.reachY, "wide and flat: the spoon held level")
        XCTAssertGreaterThan(bunt.reachX, swing.reachX)
        // An older phone's swing keeps the old maths.
        for p in [0.15, 0.5, 1.0] {
            let old = B.swingShape(kind: nil, power: p)
            XCTAssertEqual(old.reachX, B.reachScale(power: p), accuracy: 1e-12)
            XCTAssertEqual(B.timingWindow(flight: 1, shape: old, difficulty: .easy),
                           B.timingWindow(flight: 1, power: p, difficulty: .easy), accuracy: 1e-12)
        }
    }

    /// On the wire the kind is one letter (`k`); an older phone's swing (no `k`) still decodes, as a kind-less
    /// swing; a kind sends its own power too, for an older host.
    func testTheWire() throws {
        let swing = B.Swing(pitch: 3, time: 1.2345, height: 0.1, x: -0.2, kind: .power)
        XCTAssertEqual(swing.power, 1)
        let data = try JSONEncoder().encode(swing)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"k\":\"p\""), json)
        XCTAssertEqual(try JSONDecoder().decode(B.Swing.self, from: data), swing)
        let old = try JSONDecoder().decode(B.Swing.self, from: Data("{\"n\":3,\"t\":1.2,\"h\":0,\"p\":0.7,\"x\":0}".utf8))
        XCTAssertNil(old.kind)
        XCTAssertEqual(old.power, 0.7)
        XCTAssertEqual(B.Swing(pitch: 1, time: 1, x: 0, kind: .bunt).power, B.minimumSwingPower)
    }

    /// Timing is the skill: the same nearly-in-time swing that a Swing meets, Power misses (its window is
    /// tighter); the same spot off the middle that Swing's bowl takes, Power's smaller bowl misses.
    func testPowerIsTheTighterSwing() throws {
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        let window = B.timingWindow(flight: pitch.flight, shape: B.swingShape(kind: .swing, power: 0),
                                    difficulty: .easy)
        let late = B.Swing(pitch: 1, time: pitch.plateTime + 0.85 * window, x: 0, kind: .swing)
        XCTAssertNotNil(B.contact(pitch: pitch, swing: late, difficulty: .easy))
        var powerLate = late
        powerLate.kind = .power
        XCTAssertNil(B.contact(pitch: pitch, swing: powerLate, difficulty: .easy), "too late for Power")
        let off = B.Swing(pitch: 1, time: pitch.plateTime, height: 0.52, x: 0, kind: .swing)
        XCTAssertNotNil(B.contact(pitch: pitch, swing: off, difficulty: .easy))
        var powerOff = off
        powerOff.kind = .power
        XCTAssertNil(B.contact(pitch: pitch, swing: powerOff, difficulty: .easy), "off Power's smaller bowl")
        // Squared up, Power sends it further and higher than Swing.
        let flush = B.Swing(pitch: 1, time: pitch.plateTime, height: -0.1, x: 0, kind: .swing)
        var flushPower = flush
        flushPower.kind = .power
        let a = B.ballPreview(try XCTUnwrap(B.contact(pitch: pitch, swing: flush, difficulty: .easy)), pitch: pitch,
                              difficulty: .easy)
        let b = B.ballPreview(try XCTUnwrap(B.contact(pitch: pitch, swing: flushPower, difficulty: .easy)),
                              pitch: pitch, difficulty: .easy)
        XCTAssertGreaterThan(b.speed, a.speed * 1.1)
        XCTAssertGreaterThan(b.launch, a.launch)
    }

    /// The hit area is the spoon: the bowl, and its neck toward the batter's hands, where a ball is ticked foul
    /// (never a miss; Off the handle in the words); past the tip, or above or below the neck, it is a miss. An
    /// older phone's swing is judged by the bowl alone.
    func testTheNeckIsAJammedFoul() throws {
        let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 0, aimX: 0, aimY: 0)
        let r = B.reachRadii(B.swingShape(kind: .swing, power: 0), difficulty: .easy)
        func at(_ across: Double, _ under: Double, kind: B.SwingKind? = .swing) -> B.Contact? {
            // + across: the spoon's middle right of the ball, the ball toward the hands.
            B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime, height: under * r.y,
                                                   power: 0.5, x: across * r.x, kind: kind), difficulty: .easy)
        }
        let edge = try XCTUnwrap(at(0.99, 0))
        let neck = try XCTUnwrap(at(1.3, 0), "on the neck")
        XCTAssertLessThan(neck.quality, edge.quality, "jammed: softer than the bowl's edge")
        XCTAssertTrue(B.ballPreview(neck, pitch: pitch, difficulty: .easy).isFoul, "jammed off the handle: a foul")
        XCTAssertLessThan(neck.quality, B.foulTipQuality, "a foul with real flight too")
        XCTAssertNotNil(at(1 + B.neckLength - 0.01, 0))
        XCTAssertNil(at(1 + B.neckLength + 0.05, 0), "past the hands")
        XCTAssertNil(at(-(1.05 + B.ballOverlap / r.x), 0), "past the tip, the ball's edge too")
        XCTAssertNil(at(1.3, B.neckHalf + 0.05), "above the neck")
        XCTAssertNil(at(1.3, 0, kind: nil), "an older phone's swing: the bowl alone")
        XCTAssertEqual(B.neckHit(pitch: pitch, swing: B.Swing(pitch: 1, time: 1, x: 0.5 * r.x, kind: .swing),
                                 difficulty: .easy), nil, "in the bowl is not the neck")
        let words = B.contactReadout(neck, pitch: pitch, difficulty: .easy)
        XCTAssertEqual(words.part, .handle)
        XCTAssertTrue(words.detail.hasPrefix("Off the handle"), words.detail)
        // The mark draws exactly this neck.
        XCTAssertEqual(Double(SpoonBallSpoonMark.neckLength), B.neckLength, accuracy: 1e-6)
        XCTAssertEqual(Double(SpoonBallSpoonMark.neckHalf), B.neckHalf, accuracy: 1e-6)
    }

    /// The card names where the ball met the spoon when that is what made it: the top of the bowl pops it up,
    /// the bottom beats it down; the sweet spot says itself.
    func testTheCardSaysWhereOnTheSpoon() throws {
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        let r = B.reachRadii(B.swingShape(kind: .swing, power: 0), difficulty: .easy)
        func readout(under: Double) throws -> B.ContactReadout {
            let c = try XCTUnwrap(B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime,
                                                                         height: under * r.y, x: 0, kind: .swing),
                                            difficulty: .easy))
            return B.contactReadout(c, pitch: pitch, difficulty: .easy)
        }
        let top = try readout(under: -0.8)
        XCTAssertTrue(top.what.hasPrefix("Top of the spoon"), top.what)
        XCTAssertTrue(try readout(under: 0.8).what.hasPrefix("Bottom of the spoon"))
        // On the very edge it is a foul, and the card says which way (`Baseball.edgeFoul`).
        XCTAssertEqual(try readout(under: -0.95).what, "Fouled straight back")
        XCTAssertEqual(try readout(under: 0.95).what, "Chopped foul")
        XCTAssertNil(try readout(under: 0).part)
        // The card's titles say the swing.
        XCTAssertEqual(B.SwingReport(timing: .onTime, grade: .perfect, aim: nil, outsideRing: false, kind: .power)
                        .perfectTitle, "Perfect power")
        XCTAssertEqual(B.SwingReport(timing: .onTime, grade: .good, aim: nil, outsideRing: false, kind: .bunt).line,
                       "Good bunt")
    }

    /// A bunt: met if the ball's middle is in the wide, flat bowl, at the plate; soft and on the ground in front
    /// of the plate, toward third off the handle end and first off the tip; popped up if the spoon was well
    /// under it; ticked foul at the bowl's very edge.
    func testABuntComesOffSoft() throws {
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0, grade: .perfect)
        let r = B.reachRadii(B.swingShape(kind: .bunt, power: 0), difficulty: .easy)
        func bunt(_ across: Double, _ under: Double) -> B.BattedBall? {
            let s = B.Swing(pitch: 1, time: pitch.plateTime, height: under * r.y, x: across * r.x, kind: .bunt)
            return B.contact(pitch: pitch, swing: s, difficulty: .easy).map { B.ballPreview($0, pitch: pitch, difficulty: .easy) }
        }
        let square = try XCTUnwrap(bunt(0, 0))
        XCTAssertLessThan(square.launch, B.airborneLaunch, "on the ground")
        XCTAssertLessThan(square.speed, 30)
        XCTAssertFalse(square.isFoul)
        XCTAssertEqual(square.spray, 0, accuracy: 1e-9, "back at the pitcher")
        XCTAssertLessThan(try XCTUnwrap(bunt(0.6, 0)).spray, -10, "off the handle end: toward third")
        XCTAssertGreaterThan(try XCTUnwrap(bunt(-0.6, 0)).spray, 10, "off the tip: toward first")
        XCTAssertGreaterThan(try XCTUnwrap(bunt(0, -0.8)).launch, 30, "spoon under it: a pop-up")
        XCTAssertTrue(try XCTUnwrap(bunt(0.95, 0)).isFoul, "the very edge: foul")
        XCTAssertNil(bunt(0, 1.45), "off the spoon: no bunt")
        // Real flight: it dies in front of the plate, short of where the pitcher stands.
        let real = B.flightPreview(try XCTUnwrap(B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime,
                                                                                         x: 0, kind: .bunt),
                                                           difficulty: .easy)), pitch: pitch, difficulty: .easy)
        let stop = B.ballFlight(B.BallLaunch(speed: real.speed, launch: real.launch, spray: real.spray)).end.ground
        XCTAssertGreaterThan(stop.length, 5)
        XCTAssertLessThan(stop.length, B.fielderHomes[0].length, "short of the mound")
    }
}
