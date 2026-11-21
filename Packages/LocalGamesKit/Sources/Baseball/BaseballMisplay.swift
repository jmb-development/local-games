import Foundation
import GameCore
import RealtimeKit

// MARK: - Misplays (real flight; platform-free, tested in BaseballMisplayTests)

/// **Misplays**: a ball a fielder tried for and didn't hold doesn't stop at the glove or sail on through it as if it
/// weren't there. It glances off: off the glove reaching for a ball in the air, off the end of the glove on a dive,
/// off the glove or the body on the ground (a grounder knocked down or booted). Its speed into the glove or body is
/// mostly soaked up (`MisplayContact.restitution`), most of its speed along the face is kept (`grip`), and the face
/// is turned by where the ball struck it (`side`: square in the middle, glancing toward an edge) and tipped up a
/// little (`tilt`), so it pops up or squirts away to one side. From there it is a ball like any other
/// (`BallFlight(launch:from:velocity:at:)`): it falls, bounces and rolls out with friction, and caroms off the wall.
///
/// It is one function, `misplay`, of the ball's velocity at the contact, where it struck (the point and the side of
/// the glove or body), what it struck (`MisplayContact`) and which way the fielder faced, so whatever decides that a
/// try failed (a tap out of time, or a steered fielder's bobble on the stick) gets the same ball. Real flight's rules
/// follow that ball (`flightPlay`'s missed try): whoever gets to it first, while it is low enough to glove, picks it
/// up, and the batter's bases come from when and where.
///
/// Only arithmetic and square roots, so the host and every phone compute the same ball.
extension Baseball {
    /// What a missed try's ball glanced off.
    public enum MisplayContact: String, Codable, Sendable, Hashable, CaseIterable {
        /// The glove, reaching for a ball in the air.
        case glove
        /// The end of the glove, at full stretch on a dive.
        case dive
        /// The glove or the body, down for a ball on the ground: knocked down, or booted.
        case body

        /// The share of the ball's speed into the face that comes back out of it.
        public var restitution: Double {
            switch self {
            case .glove: return 0.3
            case .dive: return 0.3
            case .body: return 0.2
            }
        }
        /// The share of its speed along the face it keeps.
        public var grip: Double {
            switch self {
            case .glove: return 0.6
            case .dive: return 0.65
            case .body: return 0.4
            }
        }
        /// How far round (tangent of the angle) the face is turned when the ball strikes its very edge
        /// (`side` ±1): about 50° for a glove, 55° at the end of a dive, 35° off the body.
        public var glance: Double {
            switch self {
            case .glove: return 1.19
            case .dive: return 1.43
            case .body: return 0.7
            }
        }
        /// How far up (tangent of the angle) the face is tipped: a glove held up and out pops the ball up (25°), a
        /// diving glove skims it (10°), a body over a grounder knocks it down in front (15°).
        public var tilt: Double {
            switch self {
            case .glove: return 0.47
            case .dive: return 0.18
            case .body: return 0.27
            }
        }
    }

    /// The ball off a fielder who didn't hold it (see the comment on this extension), as a flight on from the
    /// contact.
    ///
    /// - Parameters:
    ///   - velocity: the ball's velocity as it met the fielder (field units a second: x, y on the field, z up).
    ///   - point: where it met them (x, y on the field, z its height).
    ///   - time: when, in seconds after it left the spoon (the flight goes on from there).
    ///   - contact: what it glanced off.
    ///   - facing: the way the fielder faced, on the field (toward the ball; any length but zero).
    ///   - side: where on the glove or body it struck, -1 (the fielder's left edge) to 1 (their right edge), 0 square
    ///     in the middle.
    ///   - touch: how firmly the glove met it, 0 a brush (the ball keeps most of its way and speed) to 1 all but
    ///     held (it dies at the fielder's feet); 0.5 is the plain tap model's.
    ///   - launch: the batted ball the flight is known by.
    public static func misplay(velocity: SIMD3<Double>, at point: SIMD3<Double>, time: Double,
                               contact: MisplayContact, facing: Vec2, side: Double, touch: Double = 0.5,
                               launch: BallLaunch) -> BallFlight {
        BallFlight(launch: launch, from: SIMD3(point.x, point.y, max(point.z, 0)),
                   velocity: misplayVelocity(velocity, contact: contact, facing: facing, side: side, touch: touch),
                   at: time)
    }

    /// The ball's velocity off the glove or body (`misplay`): the face's normal turned toward `side` and tipped up,
    /// the speed into it `restitution` of the way back out, `grip` of the speed along it kept; a brush (`touch` 0)
    /// turns it half as much and keeps more of its speed, a firm touch (1) soaks up more of it.
    public static func misplayVelocity(_ v: SIMD3<Double>, contact: MisplayContact, facing: Vec2,
                                       side: Double, touch: Double = 0.5) -> SIMD3<Double> {
        let firm = min(max(touch, 0), 1)
        let f = facing.length > 1e-9 ? facing * (1 / facing.length) : Vec2(0, -1)
        let right = Vec2(f.y, -f.x)
        let turn = min(max(side, -1), 1) * contact.glance * (0.5 + firm)
        let flat = f + right * turn
        var n = SIMD3(flat.x, flat.y, flat.length * contact.tilt)
        n /= (n * n).sum().squareRoot()
        var into = (v * n).sum()
        if into > 0 {
            // Coming from behind the face (a ball over the shoulder): it glances off the back of the glove.
            n = -n
            into = -into
        }
        let along = v - n * into
        let grip = min(0.9, contact.grip * (1.3 - 0.6 * firm))
        let restitution = contact.restitution * (1.2 - 0.4 * firm)
        return along * grip - n * (into * restitution)
    }

    /// Where on the glove or body a missed try at `chance` struck (`misplay`'s `side`, -1...1): the same for the
    /// host and every phone, spread evenly over the face from one chance to the next (a hash of the chance's own
    /// numbers, in whole hundredths and tenths, so no rounding can split two devices).
    static func misplaySide(_ chance: FieldChance) -> Double {
        let t: Int = Int((chance.time * 100).rounded()) &* 7919
        let x: Int = Int((chance.x * 10).rounded()) &* 104_729
        let y: Int = Int((chance.y * 10).rounded()) &* 1_299_709
        let mixed: Int = t &+ x &+ y &+ chance.fielder &* 31
        var h = UInt64(bitPattern: Int64(mixed))
        h = (h ^ (h >> 33)) &* 0xff51afd7ed558ccd
        h ^= h >> 33
        return Double(h % 2001) / 1000 - 1
    }

    /// What a missed try at `chance` glanced off: the glove for a ball in the air, the end of it on a dive, the
    /// glove or the body on the ground.
    static func misplayContact(_ chance: FieldChance) -> MisplayContact {
        chance.dive ? .dive : chance.hang > 0 ? .glove : .body
    }

    /// The ball off the glove after a missed try at `chance` (real flight; nil for the rules table's chance): a
    /// steered fielder's own misplay when the host put one on the chance (`FieldChance.steeredMisplay`), otherwise
    /// the tap model's, from the glove spot at the ball's height there, at the flight's velocity then, the fielder
    /// squared up to it, with a touch of 0.5.
    public static func misplayFlight(_ chance: FieldChance) -> BallFlight? {
        if let m = chance.steeredMisplay { return misplayFlight(chance, misplay: m) }
        return misplayFlight(chance, glove: nil, time: chance.time, touch: 0.5)
    }

    /// The ball off a steered fielder's glove (`Baseball.misplay`'s `Misplay` for the try on `chance`): from where
    /// the ball met it, off the edge the fielder's glove put it on.
    public static func misplayFlight(_ chance: FieldChance, misplay m: Misplay) -> BallFlight? {
        misplayFlight(chance, glove: m.spot, time: m.time, touch: m.touch, hand: m.glove)
    }

    /// How far (field units) the fielder's glove may be off the ball's line and still meet it square on: the edge
    /// it struck is then the chance's own (`misplaySide`).
    static let misplayCentred = 0.05

    /// The ball off the glove after a try at `chance` that got a glove on it at `glove` (field units: where the
    /// ball met the glove, `Baseball.Misplay`'s `spot`) at `time` (play clock, `Misplay.time`) with `touch` (0 a
    /// brush ... 1 all but held): the steered fielder's misplay. The loose ball starts from that spot. Which edge of
    /// the glove it struck is where the fielder's glove was (`hand`, `Misplay.glove`): off to one side of the ball,
    /// across the fielder's front, the ball strikes its other edge, the more so the further off over their reach,
    /// and glances that way; square on (within `misplayCentred`) or not known, it is the chance's own
    /// (`misplaySide`, as for a tap). Turned more the firmer the touch. `glove` nil: the tap model's
    /// (`misplayFlight(_:)`), from the chance's glove spot.
    public static func misplayFlight(_ chance: FieldChance, glove: Vec2?, time: Double,
                                     touch: Double, hand: Vec2? = nil) -> BallFlight? {
        guard let launch = chance.flight else { return nil }
        var key = MisplayKey(chance: chance)
        key.glove = glove
        key.hand = hand
        key.at = time
        key.touch = touch
        return misplayCache.flight(key) {
            let flight = ballFlight(launch)
            let at = glove == nil ? chance.time : time
            let v = flight.velocity(at: at)
            let q = flight.position(at: at)
            // Where the ball met the glove: the steered try's spot, else the chance's glove spot (or, at another
            // moment, wherever the ball is then).
            let ball = glove ?? (at == chance.time ? chance.point : Vec2(q.x, q.y))
            let toward = Vec2(-v.x, -v.y)
            let facing = toward.length > 1 ? toward : ball.length > 1e-9 ? ball * -1 : Vec2(0, -1)
            var side = misplaySide(chance)
            if let hand {
                let f = facing * (1 / facing.length)
                let right = Vec2(f.y, -f.x)
                let across = (ball - hand).dot(right)
                if abs(across) > misplayCentred { side = min(max(across / fielderReach, -1), 1) }
            }
            return misplay(velocity: v, at: SIMD3(ball.x, ball.y, q.z), time: at, contact: misplayContact(chance),
                           facing: facing, side: side, touch: touch, launch: launch)
        }
    }

    /// What a missed try's ball depends on (not who tried, nor the window).
    struct MisplayKey: Hashable {
        var launch: BallLaunch?
        var fielder: Int
        var x: Double
        var y: Double
        var time: Double
        var hang: Double
        var dive: Bool
        var glove: Vec2?
        var hand: Vec2?
        var at: Double = 0
        var touch: Double = 0.5

        init(chance: FieldChance) {
            launch = chance.flight
            fielder = chance.fielder
            x = chance.x
            y = chance.y
            time = chance.time
            hang = chance.hang
            dive = chance.dive
        }
    }

    /// The last few misplays computed (a phone draws one many times a frame).
    final class MisplayCache: @unchecked Sendable {
        private let lock = NSLock()
        private var flights: [MisplayKey: BallFlight] = [:]
        private var order: [MisplayKey] = []

        func flight(_ key: MisplayKey, make: () -> BallFlight) -> BallFlight {
            lock.lock()
            defer { lock.unlock() }
            if let known = flights[key] { return known }
            let made = make()
            flights[key] = made
            order.append(key)
            if order.count > 8 { flights[order.removeFirst()] = nil }
            return made
        }
    }

    static let misplayCache = MisplayCache()
}
