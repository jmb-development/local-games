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
        var worst: Float = 0, stretch: Float = 1
        for kind in SpoonBallPieces.Kind.allCases {
            for i in 0...2 { for j in 0...2 {
                let limit = Baseball.batLimit
                let aim = Vec2(-limit + 2 * limit * Double(i) / 2, -limit + 2 * limit * Double(j) / 2)
                for (load, progress) in moments {
                    let (gap, p) = Self.gap(Fig.batting(S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)))
                    worst = max(worst, gap)
                    stretch = max(stretch, p.stretchLeft, p.stretchRight)
                }
            } }
        }
        print("tiny batter: hands at most \(worst) off the spoon, arms \(stretch) times as long")
        XCTAssertLessThan(worst, 0.15)
        XCTAssertLessThan(stretch, TinyPerson.mostStretch + 0.001)
    }

    /// The batter's forearms and hands never go into the head, wherever the ring is, and getting out of their way is smooth.
    func testTheArmsStayOutOfTheHead() {
        let limit = Baseball.batLimit
        var moments: [(Float, Double?)] = [(0, nil), (0.5, nil), (1, nil)]
        for k in 0...12 { moments.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 12)) }
        for i in 0...2 { for j in 0...6 {
            let aim = Vec2(-limit + limit * Double(i), -limit + 2 * limit * Double(j) / 6)
            for (load, progress) in moments {
                let p = TinyPerson.pose(game: Fig.batting(S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: load, progress: progress)))
                for (elbow, hand) in [(p.foreLeft.position, p.handLeft), (p.foreRight.position, p.handRight)] {
                    for k in 0...8 {
                        let along: Float = Float(k) / 8, middle = p.head.point([0, TinyPerson.headUp, 0])
                        let q: SIMD3<Float> = elbow + (hand - elbow) * along - middle
                        // The skull and the thickness of an arm.
                        let far = simd_length(p.head.rotation.conjugate.act(q) / SIMD3<Float>(1.12, 1.10, 1.18))
                        XCTAssertGreaterThan(far, 0.97, "aim \(aim), load \(load), at \(progress ?? -1)")
                    }
                }
            }
        } }
        for y in [-limit, 0, 0.8, limit] {
            var last: SIMD3<Float>?
            for k in 0...120 {
                let at = S.atTap + (1.1 - S.atTap) * Double(k) / 120
                let head = TinyPerson.pose(game: Fig.batting(S.pose(aim: Vec2(0.3, y), kind: .tomatoes, difficulty: .easy, load: 0, progress: at))).head.position
                if let last { XCTAssertLessThan(simd_distance(last, head), 0.2, "aim \(y) at \(at)") }
                last = head
            }
        }
    }

    /// The pitcher has the tomato in the hand (or the fingertips) through the wind-up, from either side of the mound.
    func testThePitcherHoldsTheTomato() {
        var worst: Float = 0
        for third in [false, true] {
            let feet = SpoonBallFraming.world(Baseball.fielderHomes[0], height: SpoonBallFraming.moundTop) + [Fig.pitcherStep * (third ? -1 : 1), 0, 0]
            let pitch = Baseball.PitchRecord(number: 1, kind: .sizzler, x: 0.5, y: -0.5, aimX: 0, aimY: 0, grade: nil, third: third)
            for k in 0..<48 {
                let t = Baseball.windup * Double(k) / 48
                let place = Fig.Placement(feet: feet, yaw: Fig.pitcherYaw, tip: Fig.pitcherRock(time: t), scale: SpoonBallProportions.figure)
                let ball = place.local(SpoonBallPitchPath.drawn(pitch, at: t))
                let p = TinyPerson.pose(game: Fig.pitching(ball: ball, time: t, glove: Fig.pitcherGlove(third: third)))
                worst = max(worst, simd_distance(third ? p.handRight : p.handLeft, ball))
            }
        }
        print("tiny pitcher: the tomato at most \(worst) from the hand")
        XCTAssertLessThan(worst, 0.45)
    }

    /// The catcher's hand is in the big mitt at rest and for every pitch, from either hand.
    func testTheCatchersHandIsInTheMitt() {
        for x in stride(from: -1.9, through: 1.9, by: 0.95) {
            for y in stride(from: -1.9, through: 1.9, by: 0.95) {
                let pitch = Baseball.PitchRecord(number: 1, kind: .sizzler, x: x, y: y, aimX: x, aimY: y, grade: nil)
                for mitt in [SpoonBallFraming.mittRest, SpoonBallPitchPath.mitt(pitch)] {
                    let drive = Fig.catcher(mitt: mitt, spot: SpoonBallFraming.catcherSpot).drive, p = TinyPerson.pose(game: drive)
                    XCTAssertLessThan(simd_distance(p.handRight, drive.glove!), 0.1, "mitt \(mitt)")
                }
            }
        }
    }

    /// A fielder's mitt is on a ball at its feet, at its belt and beside its head, and its shoes stay on the ground.
    func testTheMittIsOnTheBall() {
        for ball in [SIMD3<Float>(1.25, 0.45, 0.1), [1.25, 1.2, -0.4], [1.3, 2.4, 0], [1.5, 3.6, -0.6], [1.5, 0.6, 0.8]] {
            let drive = Fig.fielding(ball: ball, weight: 1, side: .left, throwing: nil, run: 0, stride: 0, look: 0)
            let p = TinyPerson.pose(game: drive)
            XCTAssertLessThan(simd_distance(p.handLeft, drive.glove!), 0.2, "ball at \(ball): \(p.handLeft)")
            XCTAssertGreaterThan(TinyPerson.lowest(p), -0.05, "ball at \(ball)")
        }
    }

    /// Slides, dives and stretches rest on the ground, and lying down is feet first or head first as it should be.
    func testOnTheGround() {
        let model = TinyPerson.model(.init(AvatarLook(), teamCap: true), .game)
        for k in 0...10 {
            let down = Float(k) / 10
            let slide = TinyPerson.pose(game: Fig.sliding(down: down)), tip = -Fig.slideTip * down
            let turn = Quat(angle: -tip, axis: [0, 0, 1]), lift = TinyPerson.settle(slide, tip: tip)
            let low = model.posed(slide).positions.map { turn.act($0).y }.min()! + lift
            XCTAssertGreaterThan(low, -0.12, "\(down) of the way down")
            XCTAssertLessThan(low, 0.12, "\(down) of the way down")
        }
        let slide = TinyPerson.pose(game: Fig.sliding(down: 1)), turn = Quat(angle: Fig.slideTip, axis: [0, 0, 1])
        XCTAssertGreaterThan(turn.act(slide.footRight.position).x, turn.act(slide.head.position).x + 1.5)
    }
}
