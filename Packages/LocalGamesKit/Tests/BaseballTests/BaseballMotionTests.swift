import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The shared animation math every phone draws from, and the fielding outcomes behind it.
final class BaseballMotionTests: XCTestCase {
    typealias B = Baseball

    func testPitchFlightEndsOnItsSpot() {
        for kind in B.PitchKind.allCases {
            let p = B.PitchRecord(number: 1, kind: kind, x: -0.6, y: 0.4, aimX: 0, aimY: 0)
            let windup = B.pitchPoint(p, at: 0.2)
            XCTAssertFalse(windup.released)
            let atPlate = B.pitchPoint(p, at: p.plateTime)
            XCTAssertEqual(atPlate.x, -0.6, accuracy: 1e-9)
            XCTAssertEqual(atPlate.y, 0.4, accuracy: 1e-9)
            XCTAssertEqual(atPlate.depth, 1, accuracy: 1e-9)
            let mid = B.pitchPoint(p, at: B.windup + kind.flight / 2)
            XCTAssertEqual(mid.depth, 0.5, accuracy: 1e-9)
        }
        let swirl = B.PitchRecord(number: 1, kind: .swirl, x: 0.5, y: 0, aimX: 0, aimY: 0)
        XCTAssertLessThan(B.pitchPoint(swirl, at: B.windup + 0.5).x, 0, "a Swirl sweeps out on the far side first")
    }

    func testFieldingOutcomesCoverTheGame() {
        var rng = GameRNG(seed: 1)
        var kinds: [B.HitKind: Int] = [:]
        var fouls = 0
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        for _ in 0..<4000 {
            let late = Double.random(in: -0.2...0.2, using: &rng)
            let under = Double.random(in: -0.5...0.5, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + late, height: under, power: power)
            guard let contact = B.contact(pitch: pitch, swing: swing) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, rng: &rng)
            if ball.isFoul { fouls += 1; continue }
            let hit = B.fieldBall(ball, bases: Int.random(in: 0...7, using: &rng), outs: Int.random(in: 0...2, using: &rng),
                                  rng: &rng)
            kinds[hit.kind, default: 0] += 1
            XCTAssertEqual(hit.runners.count, 4)
            XCTAssertTrue(hit.duration > 1 && hit.duration <= 6.5)
            // Animation stays finite and ends where the record says.
            let (end, height) = B.ballInPlay(hit, at: hit.duration)
            XCTAssertTrue(end.x.isFinite && end.y.isFinite && height.isFinite)
        }
        let total = kinds.values.reduce(0, +)
        let hits = kinds.filter { $0.key.isHit }.values.reduce(0, +)
        print("Spoon Ball contact outcomes: \(kinds.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }), fouls=\(fouls), hit rate \(Double(hits) / Double(total))")
        for kind in [B.HitKind.single, .double, .homeRun, .groundOut, .flyOut] {
            XCTAssertGreaterThan(kinds[kind] ?? 0, 0, "\(kind) never happens")
        }
        XCTAssertGreaterThan(Double(hits) / Double(total), 0.3)
        XCTAssertLessThan(Double(hits) / Double(total), 0.7)
    }

    func testPerfectFullPowerSwingCanLeaveThePark() {
        var rng = GameRNG(seed: 2)
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        var homers = 0
        for _ in 0..<50 {
            let swing = B.Swing(pitch: 1, time: pitch.plateTime, height: -0.12, power: 1)
            let contact = try! XCTUnwrap(B.contact(pitch: pitch, swing: swing))
            let ball = B.battedBall(contact, pitch: pitch, rng: &rng)
            if !ball.isFoul, B.fieldBall(ball, bases: 0, outs: 0, rng: &rng).kind == .homeRun { homers += 1 }
        }
        XCTAssertGreaterThan(homers, 10)
    }

    func testForceAdvance() {
        XCTAssertEqual(B.forceAdvance(bases: 0).bases, 1)
        XCTAssertEqual(B.forceAdvance(bases: 1).bases, 3)
        XCTAssertEqual(B.forceAdvance(bases: 2).bases, 3)
        XCTAssertEqual(B.forceAdvance(bases: 4).bases, 5)
        XCTAssertEqual(B.forceAdvance(bases: 5).bases, 7)
        XCTAssertEqual(B.forceAdvance(bases: 7).bases, 7)
        XCTAssertEqual(B.forceAdvance(bases: 7).runs, 1)
        XCTAssertEqual(B.forceAdvance(bases: 6).runs, 0)
    }

    func testBasePath() {
        XCTAssertEqual(B.basePath(0), .zero)
        XCTAssertEqual(B.basePath(4).length, 0, accuracy: 1e-9)
        XCTAssertEqual((B.basePath(1) - B.basePosition(1)).length, 0, accuracy: 1e-9)
        XCTAssertEqual((B.basePath(2.5) - Vec2.lerp(B.basePosition(2), B.basePosition(3), 0.5)).length, 0, accuracy: 1e-9)
    }
}
