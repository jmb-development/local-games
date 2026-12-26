import XCTest
import GameCore
@testable import RealtimeKit
@testable import Football
#if canImport(simd)
import simd
#endif

/// Table Kickabout's poses on the tiny people: they stay on the board, a slide lies on it, and nothing snaps.
final class FootballTinyPersonTests: XCTestCase {
    typealias K = KickaboutFigure

    private let model = TinyPerson.model(.init(AvatarLook(), teamCap: true), .game)

    /// The lowest point of the person as drawn.
    private func low(_ s: K.Shown) -> Float {
        let turn = Quat(angle: -s.tip, axis: [0, 0, 1]) * Quat(angle: s.roll, axis: [1, 0, 0])
        return model.posed(s.person).positions.map { turn.act($0).y }.min()! + s.personLift
    }

    func testNothingSinksIntoTheBoard() {
        for step in 0..<12 {
            let stride = Float(step) / 12 * 2 * .pi, u = Float(step) / 11
            for s in [K.shown(run: 1, stride: stride, lean: 0.3), K.shown(run: 1, stride: stride, lean: -0.3, roll: 0.25),
                      K.shown(run: 0.5, stride: stride, slide: u), K.shown(run: 0.5, stride: stride, dive: u),
                      K.shown(run: 0, stride: 0, lunge: u), K.shown(run: 0, stride: 0, aim: u), K.shown(run: 1 - u, stride: stride, kick: u),
                      K.shown(run: 0, stride: 0, dizzy: 1, time: stride)] {
                XCTAssertGreaterThan(low(s), -0.12)
            }
        }
        // Down in a slide it lies on the board; diving it is off it, but not flying.
        XCTAssertEqual(low(K.shown(run: 0, stride: 0, slide: 1)), 0, accuracy: 0.12)
        XCTAssertLessThan(low(K.shown(run: 0, stride: 0, dive: 1)), 1.1)
    }

    /// A slide goes in feet first and a kick's foot comes through in front.
    func testItReadsAsWhatItIs() {
        let slide = K.shown(run: 0, stride: 0, slide: 1), turn = Quat(angle: -slide.tip, axis: [0, 0, 1])
        let foot = turn.act(slide.person.footRight.position).x, head = turn.act(slide.person.head.position).x
        XCTAssertGreaterThan(foot, head + 1.5)
        XCTAssertGreaterThan(K.shown(run: 0, stride: 0, kick: K.kickSwing).person.footRight.position.x, 0.7)
        XCTAssertLessThan(K.shown(run: 0, stride: 0, aim: 1).person.footRight.position.x, -0.4)
    }

    /// Frame by frame through a run, a slide, a kick and a stop, no hand or foot moves further than the pose it follows
    /// asks (a kick is quick).
    func testNothingSnaps() {
        var animator = FigureAnimator(), motion = K.Motion(), last: K.Shown?, at = Vec2(0, 0)
        for frame in 0..<240 {
            let t = Double(frame) / 60, speed = t < 1 ? 160 * t : t < 2.8 ? 160.0 : 0
            at = at + Vec2(speed / 60, 0)
            let input = FigureAnimator.Input(position: at, velocity: Vec2(speed, 0), facing: 0, sliding: t > 1.5 && t < 2.1)
            if frame == 150 { motion.kick() }
            let pose = animator.update(input, dt: 1.0 / 60, scale: 1, reduceMotion: false)
            let shown = motion.update(input, animated: pose, ball: Vec2(at.x + 60, 30), dt: 1.0 / 60)
            if let last {
                let a = last.person, b = shown.person, c = last.pose, d = shown.pose
                let moved = [simd_distance(a.handLeft, b.handLeft), simd_distance(a.handRight, b.handRight),
                             simd_distance(a.footLeft.position, b.footLeft.position), simd_distance(a.footRight.position, b.footRight.position)]
                let asked = [simd_distance(c.handLeft, d.handLeft), simd_distance(c.handRight, d.handRight),
                             simd_distance(c.footLeft.position, d.footLeft.position), simd_distance(c.footRight.position, d.footRight.position)]
                XCTAssertLessThan(moved.max()!, asked.max()! * 1.1 + 0.08, "frame \(frame): \(moved), asked \(asked)")
                XCTAssertLessThan(simd_distance(a.head.position, b.head.position), 0.3, "frame \(frame)")
            }
            last = shown
        }
    }
}
