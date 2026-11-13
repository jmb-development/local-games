import XCTest
import RealtimeKit
@testable import Football

/// The salt shakers and pepper mills: sizes that keep the old footprint and height (collisions, camera framing and
/// name tags still fit), silhouettes that tell the teams apart, a readable front, and pieces that tip on their rim.
final class FootballPiecesTests: XCTestCase {
    typealias P = FootballPieces
    let kinds: [P.Kind] = [.saltShaker, .pepperMill]

    func testTeamsPlayDifferentPieces() {
        XCTAssertEqual(P.kind(team: 0), .saltShaker)
        XCTAssertEqual(P.kind(team: 1), .pepperMill)
    }

    func testFootprintAndHeightStayCloseToTheOldFigurine() {
        for kind in kinds {
            let foot = P.footRadius(kind)
            XCTAssertLessThanOrEqual(foot, Float(Football.figureRadius), "\(kind) fits the collision circle")
            XCTAssertGreaterThanOrEqual(foot, 13, "\(kind) keeps about the old 14 base")
            XCTAssertTrue((32...50).contains(P.height(kind)), "\(kind) is about the old 43 tall: \(P.height(kind))")
            // Every lathe part stays inside the foot's circle.
            let parts = kind == .saltShaker ? [P.saltFoot, P.saltBody, P.saltCap] : [P.millFoot, P.millBody, P.millBand, P.millCap]
            for part in parts {
                XCTAssertLessThanOrEqual(part.map(\.x).max() ?? 0, foot + 0.01)
            }
        }
    }

    func testSilhouettesDiffer() {
        // The salt is short and round, the mill clearly taller.
        XCTAssertGreaterThan(P.height(.pepperMill) - P.height(.saltShaker), 8)
        // The mill has a turned waist: much narrower than its base bulb and its shoulder.
        let waist = P.radius(of: P.millBody, at: 18) ?? 0
        let base = P.radius(of: P.millBody, at: 5.5) ?? 0
        let shoulder = P.radius(of: P.millBody, at: 31) ?? 0
        XCTAssertLessThan(waist, base * 0.7)
        XCTAssertLessThan(waist, shoulder * 0.8)
        // The salt has none: its body never pinches in below its widest point by more than a little until the neck.
        let saltLow = P.radius(of: P.saltBody, at: 6.5) ?? 0
        let saltMid = P.radius(of: P.saltBody, at: 15.5) ?? 0
        XCTAssertGreaterThan(saltMid, saltLow * 0.9)
    }

    func testCreamBandStandsProudOfTheMill() {
        for point in P.millBand.dropFirst().dropLast() {
            let body = P.radius(of: P.millBody, at: point.y) ?? .infinity
            XCTAssertGreaterThan(point.x, body + 0.2, "band at \(point.y) shows over the body")
            XCTAssertLessThan(point.x, body + 1, "and hugs it")
        }
    }

    func testTheFrontReadsSideOn() {
        // The spout tip and the crank handle stick out past the cap they sit on, toward the front.
        let s = P.saltSpout
        let tipX = s.centre.x + cos(s.tilt) * s.length / 2
        let tipY = s.centre.y + sin(s.tilt) * s.length / 2
        let capThere = P.radius(of: P.saltCap, at: min(tipY, 35.9)) ?? 0
        XCTAssertGreaterThan(tipX - capThere, 3, "the spout shows past the dome")
        let baseX = s.centre.x - cos(s.tilt) * s.length / 2
        let baseY = s.centre.y - sin(s.tilt) * s.length / 2
        XCTAssertLessThan(baseX, P.radius(of: P.saltCap, at: baseY) ?? 0, "and starts inside it")
        let c = P.millCrank
        XCTAssertGreaterThan(c.reach - (P.radius(of: P.millCap, at: 36) ?? 0), 4, "the crank reaches past the cap")
        XCTAssertLessThan(c.height + c.thickness / 2 + c.handleHeight, P.height(.pepperMill) + 0.5)
    }

    func testChevronSitsOnTheBody() {
        for kind in kinds {
            let chevron = P.chevron(kind)
            let body = kind == .saltShaker ? P.saltBody : P.millBody
            let low = chevron.apex - chevron.bar * sin(0.7)
            for y in stride(from: low, through: chevron.apex, by: 0.5) {
                let r = P.radius(of: body, at: y) ?? 0
                XCTAssertEqual(r, chevron.surface, accuracy: 0.6, "\(kind) chevron hugs the body at \(y)")
            }
        }
    }

    func testPointerAndStarsClearThePiece() {
        for kind in kinds {
            // The pointer bobs 2 down; the piece hops up to hopHeight and tips up to a few units on a lean.
            XCTAssertGreaterThan(P.pointerTip(kind) - 2, P.height(kind) + Float(FigureAnimator.hopHeight) + 3)
            XCTAssertGreaterThan(P.starsHeight(kind), P.height(kind))
            // The name card's bottom edge (72 - 21 / 2) stays above the stars.
            XCTAssertLessThan(P.starsHeight(kind) + 2.2, 61.5)
        }
    }

    // MARK: Tipping

    /// The drawn body's matrix, as the scene builds it: Rz(-pitch) * Rx(roll).
    private func rotate(_ p: SIMD3<Double>, pitch: Double, roll: Double) -> SIMD3<Double> {
        let rolled = SIMD3<Double>(p.x, p.y * cos(roll) - p.z * sin(roll), p.y * sin(roll) + p.z * cos(roll))
        let a = -pitch
        return SIMD3<Double>(rolled.x * cos(a) - rolled.y * sin(a), rolled.x * sin(a) + rolled.y * cos(a), rolled.z)
    }

    func testStandingStraightNeedsNoOffset() {
        let o = FigureAnimator.tipOffset(pitch: 0, roll: 0, radius: 14)
        XCTAssertEqual(o.forward, 0)
        XCTAssertEqual(o.up, 0)
        XCTAssertEqual(o.left, 0)
    }

    func testLeaningPiecesRestOnTheirRim() {
        let r = 14.0
        for (pitch, roll) in [(0.13, 0.0), (-0.13, 0.0), (0.5, 0.0), (1.2, 0.0), (0.0, 0.25), (0.0, -0.25),
                              (0.2, 0.1), (-0.1, -0.2)] {
            let o = FigureAnimator.tipOffset(pitch: pitch, roll: roll, radius: r)
            XCTAssertGreaterThanOrEqual(o.up, 0)
            var lowest = Double.infinity
            for k in 0..<360 {
                let a = Double(k) * .pi / 180
                let p = rotate(SIMD3(r * cos(a), 0, r * sin(a)), pitch: pitch, roll: roll)
                lowest = min(lowest, p.y + o.up)
            }
            XCTAssertEqual(lowest, 0, accuracy: 1e-3, "pitch \(pitch), roll \(roll): the foot touches and never sinks")
        }
        // A forward lean pivots on the front rim, which stays put.
        let o = FigureAnimator.tipOffset(pitch: 0.5, roll: 0, radius: r)
        let front = rotate(SIMD3(r, 0, 0), pitch: 0.5, roll: 0) + SIMD3(o.forward, o.up, o.left)
        XCTAssertEqual(front.x, r, accuracy: 1e-9)
        XCTAssertEqual(front.y, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(o.forward, 0)
    }

    func testTipOffsetIsFiniteForBadInput() {
        let o = FigureAnimator.tipOffset(pitch: .nan, roll: 0.1, radius: 14)
        XCTAssertEqual(o.up, 0)
        let p = FigureAnimator.tipOffset(pitch: 0.1, roll: 0.1, radius: 0)
        XCTAssertEqual(p.up, 0)
    }
}
