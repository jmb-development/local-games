import Foundation
import GameCore
import RealtimeKit

// MARK: - Drawing real flight

/// With real flight on, every phone draws the ball along the very flight the host judged (`BallFlight`): to the
/// glove, on past a glove that missed it, off the wall, rolling to whoever picks it up, over the wall. The only
/// difference from the flight is a nudge of a few hundredths of a unit, eased in, onto the spots the records keep
/// to a tenth (the glove spot, the pick-up spot), so the ball and the fielders meet exactly where the records say.
extension Baseball {
    /// The ball on a real flight's way to a fielding chance's glove spot: the flight, nudged onto `chance.point`
    /// (the flight's own spot at `chance.time`, to a tenth) evenly along the way.
    static func flightToGlove(_ chance: FieldChance, _ flight: BallFlight, at time: Double)
        -> (position: Vec2, height: Double) {
        let t = min(max(time, 0), chance.time)
        let q = flight.position(at: t)
        let nudge = chance.point - flight.point(at: chance.time)
        return (Vec2(q.x, q.y) + nudge * (t / max(chance.time, 0.01)), q.z)
    }

    /// Seconds over which the ball is eased onto a record's spot, or off the glove's (`flightInPlay`).
    static let flightNudgeSeconds = 0.3

    /// A settled real-flight play after any fielding chance's glove (`ballInPlay` for those plays): a home run
    /// flies its flight over the wall and on; a ball caught in the air is tossed back in from the glove; any other
    /// ball goes on along its flight (off a glove that missed it: `misplayFlight`) to where it is
    /// picked up (`fieldX`, `fieldY` at `fieldTime`, eased onto), then is scooped up and thrown in as before.
    static func flightInPlay(_ hit: HitRecord, _ flight: BallFlight, at time: Double)
        -> (position: Vec2, height: Double) {
        if hit.kind == .homeRun {
            let q = flight.position(at: time)
            return (Vec2(q.x, q.y), q.z)
        }
        let field = Vec2(hit.fieldX, hit.fieldY)
        if let chance = hit.chance, hit.fielded == true, chance.hang > 0 {
            // Caught: in the glove at the height it met it, then tossed back in to the pitcher.
            let held = waitingAtGlove(chance, after: 0)
            let toss = Easing.clamp01((time - chance.time - 0.35) / 0.7)
            return (Vec2.lerp(field, fielderHomes[0], toss), held + (2 - held) * toss + 3 * 4 * toss * (1 - toss))
        }
        // Past a glove that didn't hold it: glancing off it (`misplayFlight`), as the host judged the pick-up.
        let missed = hit.chance.flatMap { hit.fielded == true ? nil : misplayFlight($0) }
        if let missed, let chance = hit.chance, time > chance.time {
            if time <= hit.fieldTime {
                let q = missed.position(at: time)
                // Onto the pick-up spot over the last `flightNudgeSeconds` (or all the way from the glove).
                let start = max(chance.time, hit.fieldTime - flightNudgeSeconds)
                let onto = hit.fieldTime > start ? Easing.clamp01((time - start) / (hit.fieldTime - start)) : 1
                return (Vec2(q.x, q.y) + (field - missed.point(at: hit.fieldTime)) * onto, q.z)
            }
        }
        if time <= hit.fieldTime {
            let q = flight.position(at: time)
            var p = Vec2(q.x, q.y)
            // Onto the pick-up spot over the last `flightNudgeSeconds` (or all the way from contact or the glove,
            // when that is sooner), so the ball is exactly there at `fieldTime`.
            let start = max(hit.chance?.time ?? 0, hit.fieldTime - flightNudgeSeconds)
            let onto = hit.fieldTime > start ? Easing.clamp01((time - start) / (hit.fieldTime - start)) : 1
            if let chance = hit.chance {
                // Off the glove: the nudge onto the glove spot eases back out.
                let fade = max(0, 1 - (time - chance.time) / flightNudgeSeconds) * (1 - onto)
                p = p + (chance.point - flight.point(at: chance.time)) * fade
            }
            return (p + (field - flight.point(at: hit.fieldTime)) * onto, q.z)
        }
        // Scooped up into the throwing hand (from where the flight was), then thrown: to first on a ground out /
        // double play, otherwise back to second.
        let target = hit.kind == .groundOut || hit.kind == .doublePlay ? basePosition(1) : basePosition(2)
        let held = time - hit.fieldTime
        let from = (missed ?? flight).height(at: hit.fieldTime)
        if held < pickupSeconds {
            let k = Easing.easeOut(Easing.clamp01(held / pickupSeconds))
            return (field, from + (throwHeight - from) * k)
        }
        let throwTime = max(0.3, (target - field).length / throwSpeed)
        let u = Easing.clamp01((held - pickupSeconds) / throwTime)
        return (Vec2.lerp(field, target, u), throwHeight + 3 * 4 * u * (1 - u))
    }

    /// A foul pop-up nobody caught (`PublicView.foul`), `time` seconds into the play on the drawn play's clock
    /// (`BaseballClient.motionTime`, held at the glove until the miss arrives, as for a fair ball dropped): on its
    /// way to the glove spot as the chance drew it (`flightToGlove`), then glancing off the glove
    /// (`misplayFlight`), as off a glove that missed a fair ball (`flightInPlay`).
    public static func missedFoulBall(_ chance: FieldChance, at time: Double) -> (position: Vec2, height: Double) {
        guard let launch = chance.flight else { return ballToGlove(chance, at: time) }
        let flight = ballFlight(launch)
        if time <= chance.time { return flightToGlove(chance, flight, at: time) }
        // Off the glove (`misplayFlight`), from the glove spot.
        let q = (misplayFlight(chance) ?? flight).position(at: time)
        return (Vec2(q.x, q.y), q.z)
    }

    /// The ball of a fielding chance still open, `time` seconds into the play: on its way to the glove spot
    /// (`ballToGlove`), then held there while the call comes (a ball in the air juggling in the glove), or lifted
    /// into the hand for a throw being picked (`ballAfterGlove`).
    public static func openChanceBall(_ chance: FieldChance, choice: ThrowChoice?, at time: Double)
        -> (position: Vec2, height: Double) {
        if time <= chance.time { return ballToGlove(chance, at: time) }
        return (chance.point, ballAfterGlove(chance, choice: choice, at: time))
    }

    /// How high the moving camera keeps room for the ball on a real flight at `time` (nil: not a real flight, or
    /// past the chance's glove): its height until it first comes down or hits the wall, then nothing (a
    /// bouncing, rolling ball is kept just above the table, as before).
    static func flightAirHeight(chance: FieldChance?, hit: HitRecord?, at time: Double) -> Double? {
        guard let launch = chance?.flight ?? hit?.flightLaunch else { return nil }
        if let chance, time > chance.time { return nil }
        let flight = ballFlight(launch)
        guard time < flight.firstContact else { return 0 }
        return flight.height(at: time)
    }

    /// Where a hit first came down (a home run: on the cloth beyond the wall).
    public static func landingSpot(_ hit: HitRecord) -> Vec2 {
        if let launch = hit.flightLaunch, let landing = ballFlight(launch).landing { return landing.ground }
        return polar(hit.distance, hit.spray)
    }

    /// The bearing (degrees from centre, + = right field) a home run went over the wall at.
    public static func wallCrossingBearing(_ hit: HitRecord) -> Double {
        if let launch = hit.flightLaunch, let wall = ballFlight(launch).wall {
            return atan2(wall.point.x, wall.point.y) * 180 / .pi
        }
        return hit.spray
    }
}

extension Baseball.HitRecord {
    /// The launch real flight flew this play from (nil: the rules table's play).
    public var flightLaunch: Baseball.BallLaunch? {
        guard realFlight == true else { return nil }
        return Baseball.BallLaunch(speed: speed, launch: launch, spray: spray)
    }
}

// MARK: - The drawn ball on the ground

extension SpoonBallFraming {
    /// How far to raise a ball in play drawn at `scale` times its size (`ballScale`: the far boost and, at the toy
    /// scale, `ballMinimumScreen`) so its bottom stays where an unscaled ball's is: on the surface for a ball on
    /// the ground. The scene scales the tomato about its middle, which the field maths sets one unscaled
    /// `ballRadius` up. At the toy scale the tomato is 0.16 round and drawn 4.6 to 8 times that across the
    /// outfield (40 to 120 from the camera), so a rolling ball sank 0.6 to 1.1 into the cloth, most of it under
    /// the field (the Nov 23 playtest: "the ball sometimes glitches into the ground"). Negative in the batting shot,
    /// where the tomato is drawn smaller, so it sits on the board there too.
    public static func drawnBallLift(scale: Float) -> Float { ballRadius * (scale - 1) }
}
