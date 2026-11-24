import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// **Between pitches** (the aim phase): the ball goes back to the pitcher and never floats at the mound on its own.
/// It is tossed from where it was last drawn (the fielder who ended the play, or the catcher after a take, a foul
/// out of sight or a home run) into the pitcher's mitt, carried in the mitt while he gets back to the rubber, and
/// once he is set there it goes from the mitt into his throwing hand. Only then is the next pitch offered
/// (`BaseballClient.pitchOffered`). Each phone draws this on its own clock from what it drew; nothing is sent and
/// no rule or pitch timing changes. Platform-free, so it is unit-tested (`BaseballReturnTests`).
public struct SpoonBallReturn: Sendable, Equatable {
    /// Where the ball is in the return.
    public enum Stage: Sendable, Equatable {
        /// On its way to the pitcher's mitt (`u`: 0 at the toss ... 1 caught).
        case toss(u: Float)
        /// In the pitcher's mitt while he gets back to the rubber.
        case inGlove
        /// From the mitt into the throwing hand, once he is set (`u`: 0 ... 1).
        case transfer(u: Float)
        /// In the throwing hand, the pitch on offer.
        case ready
    }

    /// The pitch number (and pitcher) of the aim this return belongs to.
    public let key: String
    /// When the aim began on this phone's clock.
    public let began: Double
    /// Where the toss leaves from (world).
    public let from: SIMD3<Float>
    public let tossSeconds: Double
    /// When the pitcher was set on the rubber with the ball caught (nil: not yet).
    public private(set) var setAt: Double?

    /// The toss's pace (world units a second) and its shortest and longest flight: a firm toss, never a lob that
    /// hangs, and from far out a throw that still gets in quickly.
    public static let tossSpeed: Float = 40
    public static let shortestToss = 0.4
    public static let longestToss = 0.9
    /// Seconds from the mitt to the hand once he is set.
    public static let transferSeconds = 0.3
    /// After this long the return is over whatever the pitcher's figure did (a phone that stopped drawing, a
    /// figure that never quite stopped): the ball goes to the hand and the pitch is offered.
    public static let longestReturn = 2.6

    public init(key: String, began: Double, from: SIMD3<Float>, to: SIMD3<Float>) {
        self.key = key
        self.began = began
        self.from = from
        tossSeconds = Self.tossSeconds(distance: simd_distance(from, to))
    }

    /// The toss's flight time for a toss `distance` long.
    public static func tossSeconds(distance: Float) -> Double {
        min(max(Double(distance / tossSpeed), shortestToss), longestToss)
    }

    /// How high the toss rises over its straight line, for a toss `distance` long: a gentle arc.
    public static func arcHeight(distance: Float) -> Float {
        min(max(distance * 0.12, 0.6), 5)
    }

    /// The toss `u` of the way (0 ... 1) from `from` to `to`: along the line, lifted by a parabola.
    public static func arc(from: SIMD3<Float>, to: SIMD3<Float>, u: Float) -> SIMD3<Float> {
        let c = min(max(u, 0), 1)
        let lift = 4 * c * (1 - c) * arcHeight(distance: simd_distance(from, to))
        return from + (to - from) * c + SIMD3<Float>(0, lift, 0)
    }

    /// Notes at `now` whether the pitcher stands set on the rubber (`pitcherSet`); the ball has to be in his mitt
    /// first. After `longestReturn` he counts as set whatever the figure did.
    public mutating func step(at now: Double, pitcherSet: Bool) {
        guard setAt == nil else { return }
        let caught = now >= began + tossSeconds
        if (caught && pitcherSet) || now >= began + Self.longestReturn { setAt = max(now, began + tossSeconds) }
    }

    public func stage(at now: Double) -> Stage {
        let t = now - began
        if t < tossSeconds { return .toss(u: Float(max(t, 0) / tossSeconds)) }
        guard let setAt else { return .inGlove }
        let u = (now - setAt) / Self.transferSeconds
        return u >= 1 ? .ready : .transfer(u: Float(max(u, 0)))
    }

    /// Whether the pitch is on offer at `now`: the ball is in the pitcher's hand on the rubber.
    public func ready(at now: Double) -> Bool { stage(at: now) == .ready }

    /// The ball at `now`, with the pitcher's mitt at `glove` and his throwing hand's set spot at `hand` (world).
    public func ball(at now: Double, glove: SIMD3<Float>, hand: SIMD3<Float>) -> SIMD3<Float> {
        switch stage(at: now) {
        case let .toss(u): return Self.arc(from: from, to: glove, u: u)
        case .inGlove: return glove
        case let .transfer(u):
            let s = u * u * (3 - 2 * u)
            return glove + (hand - glove) * s
        case .ready: return hand
        }
    }

    /// Whether the pitcher stands set: within `setRadius` of his spot and all but stopped.
    public static func isSet(at spot: Vec2, target: Vec2, speed: Double) -> Bool {
        (spot - target).length < setRadius && speed < setSpeed
    }
    /// Field units, and field units a second.
    public static let setRadius = 0.3
    public static let setSpeed = 0.8

    // MARK: The pitcher

    /// The pitcher between pitches: the set stance (`SpoonBallFigure.pitching` before the wind-up) with his legs
    /// running while he gets back to the rubber (`run`, `stride`). The mitt reaches for the ball tossed back to him
    /// and the throwing hand comes over to meet it; caught, the hand rests on the ball in the mitt; once he is set
    /// the hand takes the ball out to where he holds it. `ball` is in the body's frame. The hands move
    /// continuously from each stage into the next (`BaseballReturnTests`).
    public static func pitcherDrive(_ stage: Stage, ball: SIMD3<Float>?, run: Float, stride: Float,
                                    glove: SpoonBallFigure.Side) -> SpoonBallFigure.Drive {
        typealias Fig = SpoonBallFigure
        var d = Fig.pitching(ball: nil, time: 0, glove: glove)
        let rest = d.hand
        func smooth(_ u: Float) -> Float {
            let c = min(max(u, 0), 1)
            return c * c * (3 - 2 * c)
        }
        switch stage {
        case let .toss(u):
            if let ball {
                let chest = SIMD3<Float>(0, Fig.hipY + Fig.shoulderUp, 0)
                let reach = Fig.reachWeight(distance: simd_distance(ball, chest) * SpoonBallProportions.figure)
                d.glove = Fig.gloveTarget(ball: ball, weight: reach, side: glove)
            }
            // Over the last of the toss the throwing hand comes over to the mitt to take the ball.
            if let rest, let mitt = d.glove {
                let k = smooth((u - 0.6) / 0.4)
                d.hand = rest + (handOnBall(mitt, glove: glove) - rest) * k
            }
        case .inGlove:
            d.hand = d.glove.map { handOnBall($0, glove: glove) } ?? rest
        case let .transfer(u):
            if let mitt = d.glove, let ball {
                let start = handOnBall(mitt, glove: glove)
                d.hand = start + (ball - start) * smooth(u)
            }
        case .ready:
            d.hand = ball ?? rest
        }
        d.run = run
        d.stride = stride
        d.strideReach = Fig.sprintStride(run)
        return d
    }

    /// The throwing hand resting on the ball in the mitt at `mitt` (the body's frame): just beside it, on the
    /// throwing-hand side.
    public static func handOnBall(_ mitt: SIMD3<Float>, glove: SpoonBallFigure.Side) -> SIMD3<Float> {
        mitt + SIMD3<Float>(0, 0.1, -glove.sign * 0.3)
    }
}
