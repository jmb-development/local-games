import XCTest
import GameCore
@testable import RealtimeKit
@testable import Baseball
#if canImport(simd)
import simd
#endif

/// Spoon Ball's poses on the tiny people: their hands are on the spoon, the ball and in the big mitt, all through.
final class BaseballTinyPersonTests: XCTestCase {
    typealias Fig = SpoonBallFigure
    typealias S = SpoonBallSwing

    static func gap(_ drive: Fig.Drive) -> (Float, TinyPerson.Pose) {
        let p = TinyPerson.pose(game: drive)
        return (max(simd_distance(p.handLeft, drive.grip!.lead), simd_distance(p.handRight, drive.grip!.rear)), p)
    }

    func testBothHandsStayOnTheSpoon() {
        var moments: [(Float, Double?)] = [(0, nil), (0.3, nil), (0.6, nil), (1, nil)]
        for k in 0...12 { moments.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 12)) }
        var worst: Float = 0, stretch: Float = 1, lowest: Float = 9, far: Float = 0
        for kind in SpoonBallPieces.Kind.allCases {
            for i in 0...4 { for j in 0...4 {
                let limit = Baseball.batLimit
                let aim = Vec2(-limit + 2 * limit * Double(i) / 4, -limit + 2 * limit * Double(j) / 4)
                for (load, progress) in moments {
                    let (gap, p) = Self.gap(Fig.batting(S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)))
                    if gap > 0.1 || max(p.stretchLeft, p.stretchRight) > 1.25 { print("aim \(aim.x) \(aim.y) load \(load) swing \(progress ?? -1): gap \(gap) hands \(p.handLeft) \(p.handRight) hips \(p.hips.position) long \(p.stretchLeft) \(p.stretchRight)") }
                    worst = max(worst, gap); stretch = max(stretch, p.stretchLeft, p.stretchRight); lowest = min(lowest, p.hips.position.y)
                    far = max(far, simd_length(p.hips.position * SIMD3(1, 0, 1)))
                }
            } }
        }
        print("spoon: gap \(worst) stretch \(stretch) hips \(lowest) shift \(far)")
        XCTAssertLessThan(worst, 0.12)
    }
}
