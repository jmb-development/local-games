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
/// - **Karting.** Throttle is scaled to the kart's current top speed, so boosts are used on straights and still
///   braked off for corners. From skill 0.4 the bot holds the brake at the end of the countdown and lets go just
///   after "GO" (quicker the more skilled it is, always inside the window) for a rocket start; from 0.5 it drifts
///   through long corners exactly as a person does (holding Drift as it turns in, steering the slide while the
///   bend lasts, letting go of Drift for the mini-boost as it opens out). Items: from skill 0.4 it waits for the right moment (speed items
///   on a clear run, the shield when a cork or syrup is coming or a marble is ahead, a marble when a kart is close
///   behind, a cork when one is in range ahead, syrup when not leading); below that it uses whatever it has after
///   a moment. From skill 0.3 it steers round marbles like slow traffic. A "use item" press is counted into its
///   inputs exactly like a phone's.
/// - **The kitchen.** From skill 0.3 it steers round steaks and meatballs like slow traffic; from 0.4 it lines up
///   on spoon ramps when it is going fast enough to fly (and then jumps a steak lying in the landing zone instead
///   of steering round it). In the air its controls do nothing, exactly as for a person.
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
    private var course: (id: RaceTrackID, track: Track, line: RaceLine, obstacles: [CourseFeature],
                         scene: RaceSceneCourse?)?
    /// Which scene events are on (from my private view), for the hazards that wait for one.
    private var sceneEvents = RaceSceneMoment.none
    private var goTime: TimeInterval?
    private let startDelay: TimeInterval
    /// How long after "GO" a rocket-starting bot lets go of the brake (well inside `RaceKart.launchWindowSteps`,
    /// leaving room for the input to reach the host).
    private let launchDelay: TimeInterval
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

    // Karting memory
    /// "Use item" presses sent so far (rides on every input, like a phone's).
    private var uses = 0
    /// When the bot got the item it is holding, and how long it waits before it may use it.
    private var itemSince: TimeInterval?
    private var itemPatience: TimeInterval = 0
    /// Ticks in a row the pursuit steering has asked for a firm turn one way (signed).
    private var turnTicks = 0
    /// The Drift button is held.
    private var driftHeld = false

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
        let jitter = Double.random(in: 0...0.12, using: &rng)
        self.startDelay = skill.scaled(weakest: 0.65, strongest: 0.06) + jitter
        self.launchDelay = skill.scaled(weakest: 0.42, strongest: 0.03) + jitter * 0.5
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
    /// Skilled bots drift through long corners for mini-boosts.
    var drifts: Bool { skill.level >= 0.5 }
    /// Medium and better bots hold the brake through the countdown for a rocket start (and let go in time).
    var rocketStarts: Bool { skill.level >= 0.4 }
    /// Skilled bots wait for the right moment to use an item; others use it soon, wherever they are.
    var usesItemsWisely: Bool { skill.level >= 0.4 }
    /// Bots that see marbles steer round them (and round steaks and meatballs).
    var avoidsMarbles: Bool { skill.level >= 0.3 }
    /// Bots that line up on spoon ramps to fly.
    var takesRamps: Bool { skill.level >= 0.4 }
    /// Fast enough at a ramp to fly clean over a steak in its landing zone.
    static let steakJumpSpeed: Double = 200

    // MARK: Driving

    public mutating func act(_ ctx: BotContext<Racing>) -> BotDecision<Racing.Action> {
        let view = ctx.publicView
        guard view.phase == .countdown || view.phase == .racing else {
            // Picking the race, or the cup standings between races: people decide, the bot just gets ready for
            // the next start.
            if view.phase != .finished { resetForNextRace() }
            return .wait
        }
        guard let car = view.car(me), car.finishTime == nil else { return .wait }
        let now = ctx.now
        sceneEvents = RaceSceneMoment(wire: ctx.privateView.events)
        _ = prepareCourse(view.trackID)   // during the countdown, so a new circuit's line is ready at "GO"
        guard view.phase == .racing else {
            // Hands off during the countdown (holding the brake near the end for a rocket start).
            let brake = rocketStarts && view.countdown <= 1.5
            driftHeld = false
            return send(CarInput(steer: 0, throttle: brake ? -1 : 0), at: now)
        }
        if goTime == nil { goTime = now }
        // Reacting to "GO". A rocket-starting bot was holding the brake, so it only has to lift off: hands off
        // until its (short) reaction time is up, then full throttle, which fires the launch boost.
        guard now - (goTime ?? now) >= (rocketStarts ? launchDelay : startDelay) else { return send(.none, at: now) }
        var input = drive(car, view: view, now: now, dt: max(ctx.tickElapsed, 1e-3))
        if (car.launch ?? 0) > 0 { input.throttle = 1 }
        if wantsToUseItem(car, view: view, now: now) {
            uses += 1
            itemSince = nil
        }
        return send(input, at: now)
    }

    // MARK: Items

    /// Decides whether to use the held item now: a speed item on a straight, the shield when something is
    /// coming, a marble when a kart is close behind, a cork when one is in range ahead, syrup when not leading.
    /// Less skilled bots just use whatever they have after a moment.
    private mutating func wantsToUseItem(_ car: Racing.CarView, view: Racing.PublicView, now: TimeInterval) -> Bool {
        guard let item = car.item, (car.spin ?? 0) == 0 else {
            if car.item == nil { itemSince = nil }
            return false
        }
        if itemSince == nil {
            itemSince = now
            itemPatience = skill.scaled(weakest: 1.6, strongest: 0.2) + Double.random(in: 0...0.8, using: &rng)
        }
        let held = now - (itemSince ?? now)
        guard held >= itemPatience else { return false }
        guard usesItemsWisely else { return true }
        // Holding on too long wastes the next box: everything goes eventually.
        if held > 9 { return true }
        let (track, line) = prepareCourse(view.trackID)
        let s = RacePhysics.project(car.position, track: track, segment: segment).distanceAlong
        let lap = line.length
        let me = Self.raceDistance(car) * lap
        let rivals = view.cars.filter { $0.id != self.me && $0.finishTime == nil }
        switch item {
        case .pepperPuff, .toasterRocket:
            // A clear run ahead where the extra speed is usable.
            // Look most of the way down a Pepper Puff's burst (the rocket steers itself, so it needs less).
            let run = item == .toasterRocket
                ? Double(RaceKart.rocketSteps / 2) * Racing.dt * RaceKart.rocketSpeed
                : Double(RaceKart.pepperBoostSteps) * Racing.dt * RaceKart.boostSpeed
            let reach = max(3, Int(run * 0.6 / 90))
            return (1...reach).allSatisfy { line.speedLimit(atDistance: s + Double($0) * 90) >= RaceKart.boostSpeed }
                && !isOffRoad(car, track: track)
        case .jellyShield:
            let forward = Vec2(angle: car.heading)
            let threat = (view.shots ?? []).contains { shot in
                if shot.kind == .syrup { return shot.position.distance(to: car.position) < 30 }
                let rel = shot.position - car.position
                return rel.dot(forward) < 0 && rel.length < 260
            }
            let marbleAhead = (view.traps ?? []).contains { trap in
                let rel = trap.position - car.position
                return rel.dot(forward) > 0 && rel.length < 90
            }
            return threat || marbleAhead
        case .marbleDrop:
            return rivals.contains { other in
                let gap = me - Self.raceDistance(other) * lap
                return gap > 15 && gap < 140
            }
        case .corkShot:
            return rivals.contains { other in
                let gap = Self.raceDistance(other) * lap - me
                return gap > 30 && gap < 420 && !other.isShielded
            }
        case .syrupStorm:
            return car.place > 1 || held > 5
        }
    }

    private func isOffRoad(_ car: Racing.CarView, track: Track) -> Bool {
        RacePhysics.project(car.position, track: track, segment: segment).distance > track.halfWidth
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
        if let scene = course?.scene {
            lateral = sceneAim(lateral, scene: scene, at: s, ahead: aimAt, raceTime: view.raceTime)
        }
        let target = line.point(atDistance: aimAt, lateral: lateral)

        // Pure pursuit: the arc through the target, as a steer value under the car's turn-rate rule.
        let toTarget = target - car.position
        let alpha = AngleMath.shortestDifference(from: car.heading, to: toTarget.angle)
        var steer: Double
        if abs(alpha) > .pi / 2 {
            steer = alpha > 0 ? 1 : -1
        } else {
            let curvature = 2 * sin(alpha) / max(toTarget.length, 1)
            steer = curvature * max(forwardSpeed, params.fullTurnSpeed)
                / RacePhysics.turnRate(atSpeed: forwardSpeed, kart: car.kart)
        }
        steer = CarInput.clampAxis(steer)

        // Reaction delay and a little hand smoothing.
        steerHistory.append(steer)
        if steerHistory.count > reactionTicks + 1 { steerHistory.removeFirst(steerHistory.count - reactionTicks - 1) }
        let delayed = steerHistory.first ?? steer
        steerOut += (delayed - steerOut) * skill.scaled(weakest: 0.5, strongest: 1)
        let steerCommand: Double
        if drifts {
            (steerCommand, driftHeld) = driftSteer(steerOut, car: car, track: track, at: s)
        } else {
            steerCommand = steerOut
            driftHeld = false
        }

        // Stuck: back out, turning the nose toward the target (reversing inverts the steering).
        if let until = reverseUntil {
            driftHeld = false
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
                    driftHeld = false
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
        // Its kart's grip moves its corner speeds with it (a grippy build carries more speed through bends).
        var corner = min(1, cornerFraction * band) * car.kartBuild.gripFactor
        if case .lateBrake = mistake { corner *= 1.3 }
        let anticipate = s + forwardSpeed * dt * 3
        // A scene's slippery or skiddy road ahead (icing, flour, melting ice cream): a careful driver carries less
        // speed into the bend, as a person would.
        if let scene = course?.scene {
            corner *= Self.cornerShare(on: scene.surface(atDistance: anticipate + 40, events: sceneEvents))
        }
        // A boost raises the top speed for a moment: the same throttle share then means more speed, so aim at the
        // boosted top on straights and scale the pedal to it (corners still cap the speed).
        let topNow = RaceKart.params(for: car.kart).maxSpeed
        var targetSpeed = min(topNow * min(1, topSpeedFraction * band),
                              line.speedLimit(atDistance: anticipate) * corner)
        if case .lift = mistake { targetSpeed *= 0.5 }
        if abs(alpha) > 1.0 { targetSpeed = min(targetSpeed, 55) }    // turning round: slow and tight
        let throttle: Double
        if speed > targetSpeed + 10 {
            throttle = -min(1, (speed - targetSpeed) / 80)
        } else {
            throttle = max(targetSpeed / max(topNow, 1), 0.05)
        }
        return CarInput(steer: steerCommand, throttle: throttle)
    }

    /// Drifting through long corners, with the Drift button like a person: when the road ahead keeps turning one
    /// way for a good while and the bot is already turning firmly that way at speed, it holds Drift and turns in
    /// to start the slide, steers the slide (the drift's own steering, `RaceKart.steerForDrift`) while the corner
    /// lasts, and lets go of Drift as it opens out for the mini-boost. Returns the steering and the Drift button.
    private mutating func driftSteer(_ steer: Double, car: Racing.CarView, track: Track,
                                     at s: Double) -> (steer: Double, drift: Bool) {
        let side = steer > 0 ? 1 : (steer < 0 ? -1 : 0)
        if abs(steer) >= 0.18 && side != 0 && (turnTicks == 0 || (turnTicks > 0) == (side > 0)) {
            turnTicks += side
        } else {
            turnTicks = 0
        }
        let ahead = max(max(car.speed, 0) * 1.2, 150)
        let bend = AngleMath.shortestDifference(from: track.heading(atDistance: s),
                                                to: track.heading(atDistance: s + ahead))
        let kart = car.kart
        if kart.driftSide != 0 {
            // Keep it going while the corner does; let go as it opens out.
            let cornerGoesOn = abs(bend) > 0.25 && (bend > 0) == (kart.driftSide > 0)
            if cornerGoesOn && (car.spin ?? 0) == 0 {
                return (RaceKart.steerForDrift(wanted: steer, side: kart.driftSide), true)
            }
            return (steer, false)
        }
        let longCorner = abs(bend) > 0.6 && (bend > 0) == (side > 0)
        if longCorner && abs(turnTicks) >= 3 && car.speed >= RaceKart.driftMinSpeed + 10 && (car.spin ?? 0) == 0 {
            // Turn in firmly with Drift held: the slide starts on the host this step or the next.
            return (Double(side) * max(abs(steer), RaceKart.driftStartSteer + 0.05), true)
        }
        return (steer, false)
    }

    /// The circuit and its racing line, looked up once per race.
    private mutating func prepareCourse(_ id: RaceTrackID) -> (track: Track, line: RaceLine) {
        if let course, course.id == id { return (course.track, course.line) }
        let built = RaceCourse.course(id)
        let fresh = (id: id, track: RaceTracks.track(id), line: RaceLine.line(id), obstacles: built.obstacles,
                     scene: built.scene)
        course = fresh
        segment = nil
        paceScale = Self.paceScale(skill: skill, known: known, bucket: RaceDifficultyBucket(RaceTracks.info(id).stats))
        return (fresh.track, fresh.line)
    }

    /// Forgets everything about the last race (start, line position, mistakes, stuck timers, item timing), so the
    /// next race of a cup starts afresh. Input numbering and the item press count carry on, like a phone's.
    private mutating func resetForNextRace() {
        goTime = nil
        segment = nil
        steerHistory = []
        steerOut = 0
        dodge = 0
        mistake = nil
        slowSince = nil
        reverseUntil = nil
        itemSince = nil
        turnTicks = 0
        driftHeld = false
    }

    /// Sends `input` when it changed or the heartbeat is due, numbered like a phone's inputs.
    private mutating func send(_ input: CarInput, at now: TimeInterval) -> BotDecision<Racing.Action> {
        guard sender.shouldSend(input, uses: uses, drift: driftHeld, at: now) else { return .wait }
        seq += 1
        return .play(.input(steer: input.steer, throttle: input.throttle, seq: seq, uses: uses > 0 ? uses : nil,
                            drift: driftHeld ? true : nil))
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
        // Karts ahead, and (for bots that look out for them) marbles lying on the road, which never move.
        // Karts ahead, and (for bots that look out for them) marbles lying on the road, which never move, and the
        // steaks and meatballs. `half` is how far each reaches across the road, `long` how far along it.
        var obstacles: [(position: Vec2, speed: Double, heading: Double, half: Double, long: Double)] = []
        for other in view.cars where other.id != me && other.finishTime == nil && (other.air ?? 0) == 0 {
            obstacles.append((other.position, other.speed, other.heading, 11, 0))
        }
        let kitchen = course?.obstacles ?? []
        let ramps = kitchen.filter { $0.kind == .ramp }
        let flying = (car.air ?? 0) > 0
        // A ramp to line up on: close ahead, and only when going fast enough to fly.
        var ramp: CourseFeature?
        if takesRamps && !flying && car.speed >= RaceKart.rampMinSpeed + 60 {
            ramp = ramps.first { f in
                let ahead = (f.center - car.position).dot(forward)
                return ahead > 40 && ahead < 320 && Vec2(angle: f.heading).dot(forward) > 0.8
            }
        }
        if avoidsMarbles {
            // Marbles close together (a Marble Drop's fan) are one obstacle, so the bot steers round the whole fan
            // instead of dodging one marble into the next.
            var clusters: [[Vec2]] = []
            for trap in view.traps ?? [] {
                if let c = clusters.firstIndex(where: { $0.contains { $0.distance(to: trap.position) < 50 } }) {
                    clusters[c].append(trap.position)
                } else {
                    clusters.append([trap.position])
                }
            }
            for cluster in clusters {
                let middle = cluster.reduce(Vec2.zero, +) * (1 / Double(cluster.count))
                let spread = cluster.map { $0.distance(to: middle) }.max() ?? 0
                obstacles.append((middle, 0, car.heading, spread + 11, 0))
            }
            for f in kitchen where f.kind == .steak || f.kind == .meatball {
                // A steak in the landing zone of the ramp being taken at speed is flown over, not steered round.
                if f.kind == .steak, (ramp != nil || flying), car.speed >= Self.steakJumpSpeed,
                   ramps.contains(where: { abs($0.lateral - f.lateral) < 1 && f.center.distance(to: $0.center) < 200 }) {
                    continue
                }
                let size = f.halfSize
                obstacles.append((f.center, 0, f.heading, size.width, size.length))
            }
            // A stove burner that is glowing or lit is steered round like a steak; an unlit one is ignored.
            for f in kitchen where f.kind == .burner && RaceBurner.look(f, raceTime: view.raceTime).phase != .off {
                obstacles.append((f.center, 0, f.heading, RaceBurner.reach, RaceBurner.reach))
            }
            // A scene's hazards, once they warn: steered round the same way.
            if let scene = course?.scene {
                let step = view.raceTime / Racing.dt
                for t in scene.traps where scene.phase(t, step: step, events: sceneEvents).phase != .idle {
                    obstacles.append((t.center, 0, t.heading, t.hazard.halfWidth + 8, t.hazard.halfLength))
                }
            }
        }
        let edge = RaceTracks.halfWidth - RaceLine.edgeMargin
        for other in obstacles {
            let rel = other.position - car.position
            let ahead = rel.dot(forward)
            let side = rel.dot(right)
            let closing = car.speed - other.speed * cos(AngleMath.shortestDifference(from: car.heading, to: other.heading))
            let range = (70 + max(0, closing) * 0.6) * sight + other.long
            guard ahead > -other.long, ahead < range, abs(side) < other.half + 17, closing > -5,
                  ahead < nearest else { continue }
            nearest = ahead
            let theirs = myLateral + side
            let clear = other.half + 29
            var pass = theirs >= 0 ? theirs - clear : theirs + clear
            if abs(pass) > edge { pass = theirs >= 0 ? theirs + clear : theirs - clear }
            desired = min(max(pass, -edge), edge) - baseLateral
        }
        if !nearest.isFinite, let ramp {
            // Nothing in the way: aim the middle of the kart at the middle of the ramp.
            desired = min(max(ramp.lateral, -edge), edge) - baseLateral
            nearest = (ramp.center - car.position).dot(forward)
        }
        dodge += (desired - dodge) * (nearest.isFinite ? 0.15 : 0.05)
    }

    /// Where to aim across the road on a scene track: never near an open edge, and across a gap onto the
    /// platform coming up (where it will be about when the kart gets there).
    private func sceneAim(_ lateral: Double, scene: RaceSceneCourse, at s: Double, ahead: Double,
                          raceTime: Double) -> Double {
        let half = scene.track.halfWidth
        var low = -(half - 14), high = half - 14
        // Open edges from here to a little past the aim point.
        for d in stride(from: s, through: ahead + 60, by: 30) {
            guard let section = scene.stretch(atDistance: d)?.section else { continue }
            // A kart that skids needs more room from a drop.
            let margin = Self.openEdgeMargin + 40 * section.surface.slide
            if section.left == .open { low = max(low, -(half - margin)) }
            if section.right == .open { high = min(high, half - margin) }
        }
        var aim = min(max(lateral, low), high)
        // A gap with platforms: the next platform along that hasn't been driven past yet.
        if scene.isGap(atDistance: ahead) || scene.isGap(atDistance: s) {
            let step = raceTime / Racing.dt
            let lap = scene.lapLength
            var best: (gap: Double, lateral: Double)?
            for raft in scene.rafts {
                let spot = scene.platformSpot(raft, step: step + 6)
                var gap = spot.distance - s
                if gap < -lap / 2 { gap += lap } else if gap > lap / 2 { gap -= lap }
                guard gap > -raft.platform.halfLength * 0.6, gap < 400 else { continue }
                if best == nil || gap < best!.gap { best = (gap, spot.lateral) }
            }
            if let best { aim = best.lateral }
        }
        return aim
    }

    /// How far inside an open edge a bot keeps its kart's middle.
    static let openEdgeMargin: Double = 40

    /// The share of its usual corner speed a bot takes onto `surface`: all of it on ordinary road, less where the
    /// steering bites less or the kart skids (a slower corner keeps a sliding kart on the road).
    /// (Only skiddy road counts, so the bots on the circuits that came before drive exactly as they did.)
    static func cornerShare(on surface: RaceScene.Surface) -> Double {
        guard surface.slide > 0 else { return 1 }
        let grip = min(1, surface.grip)
        return min(1, max(0.55, grip.squareRoot() * (1 - 0.35 * surface.slide)))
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
    /// on the classic circuits in solo races, each bot in its own kart (`RacingLearningTests` re-measures it). Was
    /// [0.47, 0.6, 0.73, 0.85, 0.99] before drifting needed the Drift button (skilled bots now drift only where it
    /// pays, and get a tighter slide for it).
    static let paceBySkill: [Double] = [0.48, 0.61, 0.74, 0.88, 1.02]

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
