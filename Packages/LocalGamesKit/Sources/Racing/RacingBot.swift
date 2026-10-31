import Foundation
import GameCore
import RealtimeKit

/// Computer driver for `Racing`. Every host tick it reads the public snapshot (exactly what a phone sees), works
/// out steering and throttle, and sends the same `.input(steer:throttle:seq:)` action a phone sends: numbered,
/// at once when the controls change and at least every `RaceInputSender.heartbeat` otherwise.
///
/// Strategy:
/// - **Line.** `RaceLine` precomputes a racing line per circuit (an elastic band pulled tight inside the road) and
///   a speed profile from the car's turn rate and planned braking.
/// - **Steering.** Pure pursuit: aim at a point on the line a speed-dependent distance ahead and turn by the
///   curvature that reaches it, converted to a steer value with the car's own turn-rate rule.
/// - **Throttle.** Hold the target speed (the lower of a skill-scaled top speed and a skill-scaled share of the
///   profile's corner speed); brake in proportion when too fast. Slow right down to turn round when facing away.
/// - **Traffic.** A slower car close ahead in its lane makes the bot move across to the roomier side to pass.
/// - **Recovery.** Stuck (nearly stopped for a second: a wall, a pile-up, facing the grass) means back out while
///   turning toward the road, then drive on.
/// - **Racing a human.** When a human is in the race, the bot eases off a little if it is far ahead of the best
///   human and pushes a little if far behind (at most 7%, so `.expert` still wins on merit and `.easy` still loses).
/// - **Knowing the human's pace.** With laps learned in earlier races (`known`, `RacingHabits`), the bot also aims
///   its own pace at the person's expected pace on a circuit this twisty: a little slower than them at low skill, a
///   little faster at high skill, by at most 10% either way, and only as much as the laps seen make it sure.
///
/// Skill (continuous 0...1) scales: top speed (50% to 100% of the car's maximum), how close to the corner limit it
/// drives (62% to 97%), how much of the racing line it uses (20% to 100%, the rest is the centreline), sideways
/// wander (±26 units down to ±1), steering reaction delay (5 ticks down to 0), how soon it reacts to "GO", how far
/// ahead it sees traffic, and occasional mistakes (lifting off, running wide, braking late; none at expert).
public struct RacingBot: GameBot {
    public typealias Game = Racing

    public let me: PlayerID
    public let skill: BotSkill
    /// Seats driven by people (rubber-banding is measured against them).
    public let humans: Set<PlayerID>
    /// Lap paces learned about those people in earlier races.
    public let known: [PlayerID: RacingHabits]
    /// Pace multiplier aimed at the people's expected pace on this circuit (1 when nothing is known).
    private var paceScale = 1.0
    private var rng: GameRNG

    // Inputs
    private var sender = RaceInputSender()
    private var seq = 0

    // Driving memory
    private var segment: Int?
    /// The circuit and its racing line, looked up once per race instead of every tick.
    private var course: (id: RaceTrackID, track: Track, line: RaceLine)?
    private var goTime: TimeInterval?
    private let startDelay: TimeInterval
    private var steerHistory: [Double] = []
    private var steerOut = 0.0
    private var wander = 0.0
    private var wanderTarget = 0.0
    private var nextWanderAt: TimeInterval = 0
    private var dodge = 0.0
    private var mistake: Mistake?
    private var slowSince: TimeInterval?
    private var reverseUntil: TimeInterval?
    private var reverseSteer = 0.0

    private enum Mistake: Sendable {
        /// Ease off the throttle until `until`.
        case lift(until: TimeInterval)
        /// Run `bias` units off the line until `until`.
        case wide(bias: Double, until: TimeInterval)
        /// Brake late into corners until `until`.
        case lateBrake(until: TimeInterval)

        var until: TimeInterval {
            switch self {
            case let .lift(t), let .wide(_, t), let .lateBrake(t): return t
            }
        }
    }

    public init(me: PlayerID, skill: BotSkill, humans: Set<PlayerID> = [], seed: UInt64,
                known: [PlayerID: RacingHabits] = [:]) {
        self.me = me
        self.skill = skill
        self.humans = humans
        self.known = known
        var rng = GameRNG(seed: seed)
        self.startDelay = skill.scaled(weakest: 0.65, strongest: 0.06) + Double.random(in: 0...0.12, using: &rng)
        self.rng = rng
    }

    // MARK: Skill knobs

    /// Top speed as a share of the car's maximum.
    var topSpeedFraction: Double { skill.scaled(weakest: 0.5, strongest: 1) }
    /// Share of the profile's corner speed the bot dares to carry.
    var cornerFraction: Double { skill.scaled(weakest: 0.62, strongest: 0.97) }
    /// How much of the racing line's offset it uses (the rest of the time it sticks closer to the centreline).
    var lineUse: Double { skill.scaled(weakest: 0.2, strongest: 1) }
    /// Largest sideways wander off its intended line.
    var wanderAmplitude: Double { skill.scaled(weakest: 26, strongest: 1) }
    /// Steering acts on what the bot decided this many ticks ago.
    var reactionTicks: Int { max(0, skill.scaled(weakest: 5, strongest: 0)) }
    /// Mistakes per second of racing.
    var mistakeRate: Double { max(0, skill.scaled(weakest: 0.07, strongest: 0)) }

    // MARK: Driving

    public mutating func act(_ ctx: BotContext<Racing>) -> BotDecision<Racing.Action> {
        let view = ctx.publicView
        guard view.phase != .finished, let car = view.car(me), car.finishTime == nil else { return .wait }
        let now = ctx.now
        _ = prepareCourse(view.trackID)   // during the countdown, so a new circuit's line is ready at "GO"
        guard view.phase == .racing else { return send(.none, at: now) }   // hands off during the countdown
        if goTime == nil { goTime = now }
        guard now - (goTime ?? now) >= startDelay else { return send(.none, at: now) }
        return send(drive(car, view: view, now: now, dt: max(ctx.tickElapsed, 1e-3)), at: now)
    }

    /// The controls for this tick.
    private mutating func drive(_ car: Racing.CarView, view: Racing.PublicView, now: TimeInterval,
                                dt: TimeInterval) -> CarInput {
        let params = RacePhysics.params
        let (track, line) = prepareCourse(view.trackID)
        let proj = RacePhysics.project(car.position, track: track, segment: segment)
        segment = proj.segmentIndex
        let s = proj.distanceAlong
        let speed = car.speed
        let forwardSpeed = max(speed, 0)

        updateWander(now: now)
        updateMistake(now: now, dt: dt)

        // Where to aim: the racing line ahead, nudged by wander, mistakes and traffic.
        let lookahead = min(max(35 + 0.42 * forwardSpeed, 45), 140)
        let aimAt = s + lookahead
        var lateral = line.offset(atDistance: aimAt) * lineUse + wander
        if case let .wide(bias, _) = mistake { lateral += bias }
        let myLateral = (car.position - line.point(atDistance: s, lateral: 0)).dot(line.normal(atDistance: s))
        updateDodge(car, view: view, myLateral: myLateral, baseLateral: lateral)
        lateral += dodge
        let edge = track.halfWidth - 14
        lateral = min(max(lateral, -edge), edge)
        let target = line.point(atDistance: aimAt, lateral: lateral)

        // Pure pursuit: the arc through the target, as a steer value under the car's turn-rate rule.
        let toTarget = target - car.position
        let alpha = AngleMath.shortestDifference(from: car.heading, to: toTarget.angle)
        var steer: Double
        if abs(alpha) > .pi / 2 {
            steer = alpha > 0 ? 1 : -1
        } else {
            let curvature = 2 * sin(alpha) / max(toTarget.length, 1)
            steer = curvature * max(forwardSpeed, params.fullTurnSpeed) / params.turnRate
        }
        steer = CarInput.clampAxis(steer)

        // Reaction delay and a little hand smoothing.
        steerHistory.append(steer)
        if steerHistory.count > reactionTicks + 1 { steerHistory.removeFirst(steerHistory.count - reactionTicks - 1) }
        let delayed = steerHistory.first ?? steer
        steerOut += (delayed - steerOut) * skill.scaled(weakest: 0.5, strongest: 1)

        // Stuck: back out, turning the nose toward the target (reversing inverts the steering).
        if let until = reverseUntil {
            if now < until { return CarInput(steer: reverseSteer, throttle: -1) }
            reverseUntil = nil
            slowSince = now
        }
        if abs(speed) < 15 {
            if let since = slowSince {
                if now - since > 1.0 {
                    reverseUntil = now + 0.6 + Double.random(in: 0...0.4, using: &rng)
                    reverseSteer = alpha >= 0 ? -1 : 1
                    slowSince = nil
                    return CarInput(steer: reverseSteer, throttle: -1)
                }
            } else {
                slowSince = now
            }
        } else {
            slowSince = nil
        }

        // Throttle toward the target speed.
        let band = rubberBand(car, view: view, lapLength: line.length) * paceScale
        var corner = min(1, cornerFraction * band)
        if case .lateBrake = mistake { corner *= 1.3 }
        let anticipate = s + forwardSpeed * dt * 3
        var targetSpeed = min(params.maxSpeed * min(1, topSpeedFraction * band),
                              line.speedLimit(atDistance: anticipate) * corner)
        if case .lift = mistake { targetSpeed *= 0.5 }
        if abs(alpha) > 1.0 { targetSpeed = min(targetSpeed, 55) }    // turning round: slow and tight
        let throttle: Double
        if speed > targetSpeed + 10 {
            throttle = -min(1, (speed - targetSpeed) / 80)
        } else {
            throttle = targetSpeed / params.maxSpeed
        }
        return CarInput(steer: steerOut, throttle: throttle)
    }

    /// The circuit and its racing line, looked up once per race.
    private mutating func prepareCourse(_ id: RaceTrackID) -> (track: Track, line: RaceLine) {
        if let course, course.id == id { return (course.track, course.line) }
        let fresh = (id: id, track: RaceTracks.track(id), line: RaceLine.line(id))
        course = fresh
        segment = nil
        paceScale = Self.paceScale(skill: skill, known: known, bucket: RaceDifficultyBucket(RaceTracks.info(id).stats))
        return (fresh.track, fresh.line)
    }

    /// Sends `input` when it changed or the heartbeat is due, numbered like a phone's inputs.
    private mutating func send(_ input: CarInput, at now: TimeInterval) -> BotDecision<Racing.Action> {
        guard sender.shouldSend(input, at: now) else { return .wait }
        seq += 1
        return .play(.input(steer: input.steer, throttle: input.throttle, seq: seq))
    }

    private mutating func updateWander(now: TimeInterval) {
        if now >= nextWanderAt {
            wanderTarget = Double.random(in: -1...1, using: &rng) * wanderAmplitude
            nextWanderAt = now + Double.random(in: 1.2...2.6, using: &rng)
        }
        wander += (wanderTarget - wander) * 0.04
    }

    private mutating func updateMistake(now: TimeInterval, dt: TimeInterval) {
        if let m = mistake, now >= m.until { mistake = nil }
        guard mistake == nil, mistakeRate > 0, Double.random(in: 0..<1, using: &rng) < mistakeRate * dt else { return }
        switch rng.int(in: 0...2) {
        case 0: mistake = .lift(until: now + Double.random(in: 0.6...1.4, using: &rng))
        case 1: mistake = .wide(bias: (rng.int(in: 0...1) == 0 ? -1 : 1) * Double.random(in: 30...50, using: &rng),
                                until: now + Double.random(in: 1...2, using: &rng))
        default: mistake = .lateBrake(until: now + Double.random(in: 1...2, using: &rng))
        }
    }

    /// Moves across to pass a slower car close ahead in the bot's lane; drifts back to the line otherwise.
    private mutating func updateDodge(_ car: Racing.CarView, view: Racing.PublicView, myLateral: Double,
                                      baseLateral: Double) {
        let forward = car.forward, right = forward.perpendicular
        let sight = skill.scaled(weakest: 0.6, strongest: 1)
        var desired = 0.0
        var nearest = Double.infinity
        for other in view.cars where other.id != me && other.finishTime == nil {
            let rel = other.position - car.position
            let ahead = rel.dot(forward)
            let side = rel.dot(right)
            let closing = car.speed - other.speed * cos(AngleMath.shortestDifference(from: car.heading, to: other.heading))
            let range = (70 + max(0, closing) * 0.6) * sight
            guard ahead > 0, ahead < range, abs(side) < 28, closing > -5, ahead < nearest else { continue }
            nearest = ahead
            let theirs = myLateral + side
            let edge = RaceTracks.halfWidth - RaceLine.edgeMargin
            var pass = theirs >= 0 ? theirs - 40 : theirs + 40
            if abs(pass) > edge { pass = theirs >= 0 ? theirs + 40 : theirs - 40 }
            desired = min(max(pass, -edge), edge) - baseLateral
        }
        dodge += (desired - dodge) * (nearest.isFinite ? 0.15 : 0.05)
    }

    /// Speed multiplier that keeps a race with people close: below 1 when far ahead of the best human still
    /// racing, above 1 when far behind, exactly 1 with no human in the race.
    private func rubberBand(_ car: Racing.CarView, view: Racing.PublicView, lapLength: Double) -> Double {
        let people = view.cars.filter { humans.contains($0.id) && $0.finishTime == nil }
        guard let best = people.map(Self.raceDistance).max() else { return 1 }
        let gap = (Self.raceDistance(car) - best) * lapLength
        if gap > 200 { return 1 - 0.07 * min(1, (gap - 200) / 1500) }
        if gap < -200 { return 1 + 0.06 * min(1, (-gap - 200) / 1500) }
        return 1
    }

    // MARK: Pace

    /// Typical lap pace (ideal lap time / lap time) of a bot at each skill level 0, 0.25, 0.5, 0.75 and 1, measured
    /// on the classic circuits in solo races (`RacingLearningTests` re-measures it).
    static let paceBySkill: [Double] = [0.47, 0.6, 0.73, 0.85, 0.99]

    /// A bot's typical pace at `level`, interpolated from `paceBySkill`.
    public static func typicalPace(level: Double) -> Double {
        let t = min(1, max(0, level.isFinite ? level : 0)) * Double(paceBySkill.count - 1)
        let i = min(paceBySkill.count - 2, Int(t))
        return paceBySkill[i] + (paceBySkill[i + 1] - paceBySkill[i]) * (t - Double(i))
    }

    /// The level whose typical pace is `pace` (clamped to 0...1).
    public static func level(forPace pace: Double) -> Double {
        guard pace.isFinite else { return 0.5 }
        if pace <= paceBySkill[0] { return 0 }
        for i in 0..<(paceBySkill.count - 1) where pace <= paceBySkill[i + 1] {
            let f = (pace - paceBySkill[i]) / (paceBySkill[i + 1] - paceBySkill[i])
            return (Double(i) + f) / Double(paceBySkill.count - 1)
        }
        return 1
    }

    /// The multiplier that aims a bot's pace at the fastest known person's expected pace on this kind of circuit:
    /// 7% slower than them at skill 0, 4% faster at skill 1, within 0.9...1.1, scaled by how sure the estimate is.
    static func paceScale(skill: BotSkill, known: [PlayerID: RacingHabits], bucket: RaceDifficultyBucket) -> Double {
        var best: (pace: Double, sure: Double)?
        for habits in known.values where habits.evidence > 0 {
            let pace = habits.expectedPace(bucket)
            if pace > best?.pace ?? 0 {
                let laps = habits.pace(bucket).weight + 0.5 * habits.overall.weight
                best = (pace, HabitLearning.confidence(laps, halfAt: 3))
            }
        }
        guard let best else { return 1 }
        let aim = best.pace * skill.scaled(weakest: 0.93, strongest: 1.04)
        let wanted = min(1.1, max(0.9, aim / typicalPace(level: skill.level)))
        return 1 + (wanted - 1) * best.sure
    }

    /// Laps driven, counting a grid slot just behind the start line as slightly negative.
    static func raceDistance(_ car: Racing.CarView) -> Double {
        Double(car.lap) + (car.lap == 0 && car.progress > 0.5 ? car.progress - 1 : car.progress)
    }
}

private extension Racing.CarView {
    var forward: Vec2 { Vec2(angle: heading) }
}

extension Racing: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> RacingBot {
        makeBot(me: me, players: players, skill: skill, seed: seed, habits: [:])
    }
}
