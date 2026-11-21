import Foundation
import RealtimeKit

/// Everything about a kart beyond where it is and how fast it goes: drift charge, boosts, spin-outs, bump wobble and
/// knockback. It lives next to the `CarState` in the shared physics (`RacePhysics.step`), so the host and the
/// client's prediction run exactly the same rules; the public snapshot carries it (`Racing.CarView`), so the
/// prediction restarts from the host's numbers on every snapshot. Counters are in simulation steps (1/30 s).
public struct KartState: Codable, Hashable, Sendable {
    /// Steps spent in the current drift (0 when not drifting).
    public var drift: Int = 0
    /// Which way the kart is drifting: -1 left, +1 right, 0 not drifting.
    public var driftSide: Int = 0
    /// Steps of boost left (drift mini-boost, boost pad, Pepper Puff or rocket start).
    public var boost: Int = 0
    /// Steps of Toaster Rocket left (faster than a boost, and nothing can spin the kart out).
    public var rocket: Int = 0
    /// Steps of spin-out left (hit by an item): no control, losing speed, nose wobbling.
    public var spin: Int = 0
    /// Steps of syrup left: top speed cut while it drips off.
    public var sticky: Int = 0
    /// Steps of bump wobble left (after a knock from another kart).
    public var wobble: Int = 0
    /// Knockback velocity (units/s) on top of the kart's own motion; it fades quickly.
    public var push: Vec2 = .zero
    /// Steps left to let go of the brake for a rocket start (set at "GO" for karts holding the brake).
    public var launch: Int = 0
    /// What the kart is built from (its parts set its top speed, acceleration, grip and bump weight). It rides
    /// along so the host, the client's prediction and the bots all drive exactly the same kart.
    public var build: KartBuild = .standard
    /// Steps left in the air after flying off a spoon ramp (0 = on the ground). No steering or grip up there.
    public var air: Int = 0
    /// How many steps the whole flight lasts (set at take-off; 0 on the ground). With `air` it gives the height.
    public var airSteps: Int = 0
    /// Extra top speed in thousandths, from tucking in behind another kart and from being far behind
    /// (`RaceKart.lift`). Set by the host every step; rides along so my phone's prediction drives the same kart.
    public var lift: Int = 0
    /// Steps of a fall left (off an open edge or into a gap on a scene track; 0 = not falling): dropping out of
    /// sight, then giant tongs lowering the kart back onto the road (`RaceSceneRules.fallSteps`). No control.
    public var fall: Int = 0

    public init() {}

    /// A kart with nothing going on, built from `build`.
    public init(build: KartBuild) { self.build = build }

    /// A kart with nothing going on.
    public static let none = KartState()

    /// The drift charge tier reached so far (0 none, 1–3).
    public var driftTier: Int { RaceKart.tier(forDrift: drift) }
    /// True while any kind of boost is pushing the kart.
    public var isBoosting: Bool { boost > 0 || rocket > 0 }
    /// True while flying off a spoon ramp.
    public var isAirborne: Bool { air > 0 }
    /// True while falling or being put back by the tongs.
    public var isFalling: Bool { fall > 0 }
    /// Height above the road (world units), `partial` of a step after this state: up off a ramp, or down off an
    /// edge and back up in the tongs.
    public func airHeight(partial: Double = 0) -> Double {
        if fall > 0 { return RaceSceneRules.fallHeight(left: fall, partial: partial) }
        return RaceKart.airHeight(left: air, total: airSteps, partial: partial)
    }
}

/// Kart tuning shared by the physics, the host, the bots and the views.
public enum RaceKart {
    // MARK: Drift
    //
    // A drift is something a player does on purpose: hold the Drift button while turning at speed. A held turn on
    // its own never drifts (it used to: any hard turn at speed started one within a frame or two, so ordinary
    // cornering kept sliding and scrubbing speed). With the button held the kart slides round the bend toward the
    // side it started on, charging blue, orange and purple sparks; the steering then only sets how tight the slide
    // is (into the bend: tight, hands off: medium, away: wide), so a thumb can stay off the arrows mid-drift. Let
    // go of Drift to cash the charge in as a mini-boost.

    /// Steering at least this hard (either way), with Drift held, at speed starts a drift.
    public static let driftStartSteer: Double = 0.5
    /// Slowest speed a drift starts or continues at.
    public static let driftMinSpeed: Double = 140
    /// While drifting the kart turns this much more sharply at full lock than it can on grip alone: the reward for
    /// committing to a slide (paid for with `driftSpeedFactor`).
    public static let driftTurnBonus: Double = 1.15
    /// ...but scrubs off speed: its top speed drops to this share (the mini-boost gives it back with interest).
    public static let driftSpeedFactor: Double = 0.88
    /// Mid-drift, steering `u` (-1...1, positive = into the bend) turns the kart by `driftSteerBase +
    /// driftSteerRange * u` of full lock toward the bend: 1 into it, 0.55 hands off, 0.1 steering away.
    public static let driftSteerBase: Double = 0.55
    public static let driftSteerRange: Double = 0.45
    /// Drift steps needed for each charge tier (blue, orange, purple sparks).
    public static let driftTierSteps: [Int] = [20, 40, 66]
    /// Boost steps given when a drift of each tier is let go.
    public static let driftBoostSteps: [Int] = [12, 21, 30]

    /// The steering the physics applies while drifting toward `side` when the player steers `steer`.
    public static func driftSteer(_ steer: Double, side: Int) -> Double {
        guard side != 0, steer.isFinite else { return steer }
        let into = min(max(steer * Double(side), -1), 1)
        return Double(side) * (driftSteerBase + driftSteerRange * into)
    }

    /// The steering a driver should give mid-drift to turn by `wanted` (a steer value, -1...1) while drifting
    /// toward `side`: the inverse of `driftSteer`, clamped to what the drift allows.
    public static func steerForDrift(wanted: Double, side: Int) -> Double {
        guard side != 0, wanted.isFinite else { return wanted }
        let into = (wanted * Double(side) - driftSteerBase) / driftSteerRange
        return Double(side) * min(max(into, -1), 1)
    }

    /// The input the physics drives with for kart `kart`: the drift's steering while sliding, as given otherwise.
    public static func effectiveInput(_ input: CarInput, kart: KartState) -> CarInput {
        guard kart.driftSide != 0, kart.spin == 0 else { return input }
        return CarInput(steer: driftSteer(input.steer, side: kart.driftSide), throttle: input.throttle)
    }

    /// The charge tier (0 none, 1–3) after `steps` of drifting.
    public static func tier(forDrift steps: Int) -> Int {
        driftTierSteps.lastIndex(where: { steps >= $0 }).map { $0 + 1 } ?? 0
    }

    // MARK: Boosts

    /// Top speed and acceleration while boosting.
    public static let boostSpeed: Double = 300
    public static let boostAcceleration: Double = 560
    /// Top speed and acceleration of the Toaster Rocket.
    public static let rocketSpeed: Double = 370
    public static let rocketAcceleration: Double = 800
    /// The fastest any kart can ever go (the rocket).
    public static var topSpeed: Double { rocketSpeed }
    /// Boost from driving over a boost pad.
    public static let padBoostSteps = 24
    /// Boost from a Pepper Puff (2.2 s).
    public static let pepperBoostSteps = 66
    /// Toaster Rocket length.
    public static let rocketSteps = 90
    /// Rocket start: a kart holding the brake at "GO" has this many steps to let go of it...
    public static let launchWindowSteps = 12
    /// ...and gets this much boost if it does.
    public static let launchBoostSteps = 36

    // MARK: Spoon ramps and the kitchen
    //
    // Rolling off a spoon ramp's lip at speed launches the kart: it flies on in a straight line at the speed it took
    // off with (no steering, no grip, no grass, nothing to bump), for longer the faster it went, and lands where its
    // momentum takes it. A landing on the road gives a little boost. The flight is a fixed parabola in whole steps
    // (`air` of `airSteps` left), so the host, the client's prediction and every phone's drawing agree exactly and
    // the snapshot only needs one small number.

    /// Slowest speed that takes off from a ramp's lip (slower karts just roll over it).
    public static let rampMinSpeed: Double = 90
    /// At take-off a crooked kart is turned this share of the way toward the ramp's direction...
    public static let rampGuide: Double = 0.5
    /// ...but by no more than this (radians).
    public static let rampGuideMax: Double = 0.2
    /// Flight steps per unit/s of take-off speed (22 steps, 0.73 s, at the normal 240 top speed)...
    public static let airStepsPerSpeed: Double = 0.092
    /// ...never shorter or longer than these.
    public static let minAirSteps = 8
    public static let maxAirSteps = 30
    /// Gravity in the air (units/s²): a 240 take-off peaks about 50 units up.
    public static let airGravity: Double = 700
    /// Boost for landing on the road.
    public static let landingBoostSteps = 10
    /// Butter slick: boost while on it and for this long after...
    public static let butterBoostSteps = 10
    /// ...but only this share of the grip while on it.
    public static let butterGrip: Double = 0.75
    /// Steak: chewy going, top speed capped at this share of the normal top speed (a Toaster Rocket ignores it)...
    public static let steakSpeedFactor: Double = 0.6
    /// ...slowing down at this rate (units/s²) when above it.
    public static let steakDrag: Double = 420
    /// Meatball bounce: share of the speed into it that bounces back as knockback, and speed lost head on.
    public static let meatballBounce: Double = 0.9
    public static let meatballSpeedLoss: Double = 0.45

    /// Flight steps for a take-off at `speed`.
    public static func flightSteps(speed: Double) -> Int {
        guard speed.isFinite else { return minAirSteps }
        return min(max(Int((speed * airStepsPerSpeed).rounded()), minAirSteps), maxAirSteps)
    }

    /// Height above the road of a kart with `left` of `total` flight steps to go, `partial` of a step later: a
    /// parabola from the ramp's lip (the lip height eases away over the flight) back down to the road.
    public static func airHeight(left: Int, total: Int, partial: Double = 0) -> Double {
        guard total > 0, left > 0 else { return 0 }
        let t = Double(total)
        let e = min(max(Double(total - min(left, total)) + (partial.isFinite ? partial : 0), 0), t)
        let dt = Racing.dt
        return 0.5 * airGravity * dt * dt * e * (t - e) + CourseFeature.rampLip * (1 - e / t)
    }

    // MARK: Hits and bumps

    /// Spin-out length after an item hit (1 s).
    public static let spinSteps = 30
    /// A spinning kart slows down to this speed (it does not stop dead)...
    public static let spinFloorSpeed: Double = 60
    /// ...at this rate (units/s²).
    public static let spinDeceleration: Double = 420
    /// How far the nose swings either way during a spin-out (radians; the views add a full twirl on top).
    public static let spinWobble: Double = 0.45
    /// Syrup: top speed is cut to this fraction for `stickySteps`.
    public static let stickySpeedFactor: Double = 0.5
    public static let stickySteps = 60
    /// Bump wobble length and swing.
    public static let wobbleSteps = 10
    public static let bumpWobble: Double = 0.14
    /// Knockback velocity kept per step (it fades over about a third of a second).
    public static let pushDecay: Double = 0.86
    /// Knockback never exceeds this (units/s).
    public static let maxPush: Double = 260

    /// The car tuning for a kart in state `kart`: its build's top speed, acceleration and grip, boosts raise the
    /// top speed (the same for every build), syrup cuts it, drifting turns harder.
    public static func params(for kart: KartState) -> CarParams {
        var p = RacePhysics.params
        let build = kart.build
        if build != .standard {
            p.maxSpeed *= build.speedFactor
            p.acceleration *= build.accelFactor
            p.turnRate *= build.gripFactor
        }
        if kart.lift > 0 { p.maxSpeed *= 1 + Double(min(kart.lift, maxLift)) / 1000 }
        if kart.rocket > 0 {
            p.maxSpeed = rocketSpeed
            p.acceleration = rocketAcceleration
        } else if kart.boost > 0 {
            p.maxSpeed = boostSpeed
            p.acceleration = boostAcceleration
        }
        if kart.sticky > 0 && kart.rocket == 0 { p.maxSpeed *= stickySpeedFactor }
        if kart.driftSide != 0 {
            p.turnRate *= driftTurnBonus
            p.maxSpeed *= driftSpeedFactor
        }
        return p
    }

    /// The heading swing of a wobble `total` steps long with `left` steps to go (0 at both ends).
    static func wobbleOffset(left: Int, total: Int, amplitude: Double, cycles: Double) -> Double {
        guard left > 0, total > 0 else { return 0 }
        let t = Double(total - min(left, total)) / Double(total)
        return amplitude * sin(2 * Double.pi * cycles * t) * (1 - t)
    }
}

// MARK: - Slipstream and catch-up

extension RaceKart {
    // Two small helps so a race stays open, both a few percent of top speed (boosts are untouched):
    //
    // - Slipstream: tucked in behind another kart (close, nearly straight behind, both moving) raises my top
    //   speed, so the kart behind can draw level and try a pass.
    // - Catch-up: a kart well behind the leader on the road gets a little more top speed, growing with the gap
    //   and fading as it closes in. Never for the leader, never in a time trial, never once finished.

    /// Slipstream: the extra top speed (thousandths) right behind another kart...
    public static let slipstreamLift = 40
    /// ...when it is between these distances ahead along my nose...
    public static let slipstreamRange: ClosedRange<Double> = 18...110
    /// ...within this far either side of my line...
    public static let slipstreamWidth: Double = 20
    /// ...and both karts are faster than this.
    public static let slipstreamMinSpeed: Double = 150
    /// Catch-up: none within `catchUpFrom` road units of the leader, growing evenly to `catchUpLift`
    /// thousandths at `catchUpFull` behind.
    public static let catchUpFrom: Double = 150
    public static let catchUpFull: Double = 1200
    public static let catchUpLift = 50
    /// The most the two add up to.
    public static let maxLift = 80

    /// True when a kart at `me` heading `heading` is in the slipstream of a kart at `other` (`speeds`: both).
    public static func inSlipstream(me: Vec2, heading: Double, other: Vec2, mySpeed: Double, otherSpeed: Double) -> Bool {
        guard mySpeed >= slipstreamMinSpeed, otherSpeed >= slipstreamMinSpeed else { return false }
        let forward = Vec2(cos(heading), sin(heading))
        let d = other - me
        let ahead = d.dot(forward)
        let side = abs(d.x * forward.y - d.y * forward.x)
        return slipstreamRange.contains(ahead) && side <= slipstreamWidth
    }

    /// Catch-up (thousandths) for a kart `behind` road units behind the leader.
    public static func catchUp(behind: Double) -> Int {
        guard behind.isFinite, behind > catchUpFrom else { return 0 }
        let t = min((behind - catchUpFrom) / (catchUpFull - catchUpFrom), 1)
        return Int((Double(catchUpLift) * t).rounded())
    }
}

// MARK: - Items

/// The things a kart can pick up from a biscuit tin on the road. All original kitchen-table inventions.
public enum RaceItem: Int, Codable, CaseIterable, Sendable, Hashable {
    /// A sneeze of pepper: a short burst of speed.
    case pepperPuff = 1
    /// A wobbly jelly bubble: blocks the next hit for a while and makes the kart heavier in bumps.
    case jellyShield = 2
    /// Three marbles dropped behind in a fan: the next kart to roll over one spins out.
    case marbleDrop = 3
    /// A cork popped forward along the road: it curves toward the next kart ahead and spins it out.
    case corkShot = 4
    /// A cloud of syrup that rains on the race leader (and anyone right beside them) and slows them right down.
    case syrupStorm = 5
    /// Pop up out of the toaster: a long, extra-fast boost nothing can stop. Mostly for karts at the back.
    case toasterRocket = 6

    public var name: String {
        switch self {
        case .pepperPuff: return "Pepper Puff"
        case .jellyShield: return "Jelly Shield"
        case .marbleDrop: return "Marble Drop"
        case .corkShot: return "Cork Shot"
        case .syrupStorm: return "Syrup Storm"
        case .toasterRocket: return "Toaster Rocket"
        }
    }

    /// SF Symbol for the HUD button.
    public var symbol: String {
        switch self {
        case .pepperPuff: return "wind"
        case .jellyShield: return "shield.lefthalf.filled"
        case .marbleDrop: return "circle.circle.fill"
        case .corkShot: return "scope"
        case .syrupStorm: return "cloud.drizzle.fill"
        case .toasterRocket: return "flame.fill"
        }
    }

    /// What it does, in a few words (HUD and rules).
    public var blurb: String {
        switch self {
        case .pepperPuff: return "Big burst of speed"
        case .jellyShield: return "Blocks the next hit"
        case .marbleDrop: return "Drops three marbles behind you"
        case .corkShot: return "Fires at the kart ahead"
        case .syrupStorm: return "Rains syrup on the leader and anyone close"
        case .toasterRocket: return "Huge unstoppable boost"
        }
    }

    /// Chances (out of 100) of each item from a box, by where the kart is in the race: the leader gets
    /// defensive items, the back of the pack gets the big catch-up ones.
    public static func odds(place: Int, of cars: Int) -> [(item: RaceItem, weight: Int)] {
        let f = cars > 1 ? Double(min(max(place, 1), cars) - 1) / Double(cars - 1) : 0
        if f < 0.34 {
            return [(.marbleDrop, 35), (.jellyShield, 30), (.pepperPuff, 20), (.corkShot, 15)]
        } else if f < 0.67 {
            return [(.pepperPuff, 25), (.corkShot, 25), (.marbleDrop, 15), (.jellyShield, 15), (.syrupStorm, 15),
                    (.toasterRocket, 5)]
        }
        return [(.pepperPuff, 25), (.syrupStorm, 20), (.toasterRocket, 25), (.corkShot, 20), (.jellyShield, 10)]
    }
}

// MARK: - Course layout

/// A boost pad painted on the road: drive over it for a burst of speed.
public struct BoostPad: Hashable, Sendable {
    /// Centreline distance of its middle.
    public let distance: Double
    /// Sideways offset from the centreline (positive = right of travel).
    public let lateral: Double
    public let center: Vec2
    /// Direction of travel over it.
    public let heading: Double

    /// Half its length along the road and half its width across.
    public static let halfLength: Double = 28
    public static let halfWidth: Double = 22

    /// True when a kart centred at `p` is on the pad.
    public func contains(_ p: Vec2) -> Bool {
        let local = p - center
        let f = Vec2(angle: heading)
        return abs(local.dot(f)) <= Self.halfLength && abs(local.dot(f.perpendicular)) <= Self.halfWidth
    }
}

/// Where an item box sits (it disappears when driven through and comes back a little later).
public struct ItemBoxSpot: Hashable, Sendable {
    public let distance: Double
    public let lateral: Double
    public let center: Vec2

    /// Pickup reach: a kart whose centre comes this close takes the box.
    /// Kept at its old size when karts got smaller, so boxes are as easy to grab as before.
    public static let reach: Double = 21
}

/// A circuit plus its boost pads and item boxes. The host places them once per circuit (`init(id:track:)`,
/// deterministically from the track alone) and sends them along with the road (`RaceCircuit`); every phone then
/// builds its course from what it received (`course(for:)`), so pads and boxes sit in the same spots everywhere.
public final class RaceCourse: Sendable {
    public let id: RaceTrackID
    public let track: Track
    public let pads: [BoostPad]
    public let boxes: [ItemBoxSpot]
    /// The kitchen set pieces this phone knows how to race on (unknown kinds from a newer host are left out).
    public let features: [CourseFeature]
    /// The ones karts can touch (ramps, butter, steaks, meatballs; hills are only scenery).
    public let obstacles: [CourseFeature]
    /// The bread loaf hills (scenery).
    public let hills: [CourseFeature]
    /// The circuit this course was built from (nil for courses placed straight on a track).
    public let circuit: RaceCircuit?
    /// The scene raced here (heights, open edges, gaps, platforms, timed hazards, events), on a scene track.
    public let scene: RaceSceneCourse?

    /// Item boxes in a row across the road, at these offsets.
    public static let boxLaterals: [Double] = [-42, 0, 42]
    /// Steps before a taken box comes back (2.5 s).
    public static let boxRespawnSteps = 75

    /// A course with pads and boxes placed for `track` (seeded by `id`). Distances and offsets are kept to a
    /// tenth of a unit, as they are sent. On a scene's slot only the ones karts can reach are kept
    /// (`RaceScenes.isReachable`).
    public init(id: RaceTrackID, track: Track) {
        self.id = id
        self.track = track
        var rng = TrackRandom(seed: UInt64(bitPattern: Int64(id.wireValue)) &* 0x2545_F491_4F6C_DD1D ^ 0xB005_7ED0)
        var pads = Self.placePads(track, rng: &rng)
        var boxes = Self.placeBoxes(track, avoiding: pads, rng: &rng)
        if case let .classic(index) = id {
            let n = RaceTracks.count
            if let scene = RaceScenes.scene(slot: ((index % n) + n) % n) {
                let rules = RaceSceneCourse(scene: scene, track: track)
                pads = pads.filter { RaceScenes.isReachable(distance: $0.distance, lateral: $0.lateral, scene: rules) }
                boxes = boxes.filter { RaceScenes.isReachable(distance: $0.distance, lateral: $0.lateral, scene: rules) }
            }
        }
        self.pads = pads
        self.boxes = boxes
        self.features = []
        self.obstacles = []
        self.hills = []
        self.circuit = nil
        self.scene = nil
    }

    /// A bare course on `track`: no pads, no boxes (plain driving, e.g. for physics tests).
    public init(bare track: Track) {
        self.id = .classic(0)
        self.track = track
        self.pads = []
        self.boxes = []
        self.features = []
        self.obstacles = []
        self.hills = []
        self.circuit = nil
        self.scene = nil
    }

    /// A course on `track` with exactly these set pieces (and no pads or boxes): for tests and tools.
    public init(track: Track, features: [RaceFeature]) {
        self.id = .classic(0)
        self.track = track
        self.pads = []
        self.boxes = []
        let placed = Self.place(features, on: track)
        self.features = placed
        self.obstacles = placed.filter { $0.kind != .hill }
        self.hills = placed.filter { $0.kind == .hill }
        self.circuit = nil
        self.scene = nil
    }

    /// A course on `scene`'s road with its set pieces and its scene rules, but no pads or boxes: for tests and
    /// tools (a real race builds it from the circuit, `init(circuit:)`).
    public init(scene: RaceScene) {
        self.id = .classic(scene.slot)
        self.track = scene.track
        self.pads = []
        self.boxes = []
        let placed = Self.place(RaceScenes.features(scene, track: scene.track), on: scene.track)
        self.features = placed
        self.obstacles = placed.filter { $0.kind != .hill }
        self.hills = placed.filter { $0.kind == .hill }
        self.circuit = nil
        self.scene = RaceSceneCourse(scene: scene, track: scene.track)
    }

    static func place(_ features: [RaceFeature], on track: Track) -> [CourseFeature] {
        features.compactMap { f in
            guard let kind = f.kind else { return nil }
            let pose = track.pose(atDistance: f.distance, lateralOffset: kind == .hill ? 0 : f.lateral)
            return CourseFeature(kind: kind, distance: f.distance, lateral: f.lateral, center: pose.position,
                                 heading: pose.heading)
        }
    }

    /// True when the road is flat all the way round (no hills, no scene levels).
    public var isFlat: Bool { hills.isEmpty && (scene?.levels.isEmpty ?? true) }

    /// The road's height (bread loaf hills, and a scene's levels) at centreline distance `d`; 0 on a flat circuit.
    public func roadHeight(atDistance d: Double) -> Double {
        guard !isFlat else { return 0 }
        let length = track.length
        let level = scene?.level(atDistance: d) ?? 0
        return hills.reduce(level) { $0 + $1.hillHeight(atDistance: d, lapLength: length) }
    }

    /// The height of whatever a grounded kart at `p` (centreline distance `d`) sits on: the road's hills plus a
    /// spoon ramp's slope.
    public func groundHeight(at p: Vec2, distance d: Double) -> Double {
        var h = roadHeight(atDistance: d)
        for f in obstacles where f.kind == .ramp { h += f.rampHeight(at: p) }
        return h
    }

    /// The course exactly as `circuit` describes it: its road, and its pads and boxes where it puts them.
    public init(circuit: RaceCircuit) {
        let track = Track(circuit.points, halfWidth: circuit.halfWidth)
        self.id = circuit.id
        self.track = track
        self.pads = circuit.pads.map { spot in
            let pose = track.pose(atDistance: spot.distance, lateralOffset: spot.lateral)
            return BoostPad(distance: spot.distance, lateral: spot.lateral, center: pose.position, heading: pose.heading)
        }
        self.boxes = circuit.boxes.map { spot in
            ItemBoxSpot(distance: spot.distance, lateral: spot.lateral,
                        center: track.pose(atDistance: spot.distance, lateralOffset: spot.lateral).position)
        }
        let placed = Self.place(circuit.features, on: track)
        self.features = placed
        self.obstacles = placed.filter { $0.kind != .hill }
        self.hills = placed.filter { $0.kind == .hill }
        self.circuit = circuit
        self.scene = RaceScenes.scene(for: circuit).map { RaceSceneCourse(scene: $0, track: track) }
    }

    /// The course for any circuit as built on this phone (`RaceCircuit.local`; cached).
    public static func course(_ id: RaceTrackID) -> RaceCourse {
        course(for: RaceCircuit.local(id))
    }

    /// The course for `circuit` (cached, so the host, the bots and every view share one copy).
    public static func course(for circuit: RaceCircuit) -> RaceCourse {
        cache.course(for: circuit)
    }

    private static let cache = CourseCache(capacity: 16)

    /// Index of the pad a kart centred at `p` is on, if any.
    public func pad(at p: Vec2) -> Int? {
        pads.firstIndex { $0.contains(p) }
    }

    // MARK: Placement

    /// Up to three pads on straight-ish road (straight for a while either side), spread round the lap and kept
    /// clear of the starting grid.
    static func placePads(_ track: Track, rng: inout TrackRandom) -> [BoostPad] {
        let length = track.length
        let bendiness = bendiness(track)
        let ds = length / Double(bendiness.count)
        var pads: [BoostPad] = []
        for target in [0.17, 0.46, 0.74] {
            let want = (target + rng.double(-0.04...0.04)) * length
            let lateral = [-34.0, 0, 34][rng.int(0...2)]
            // The straightest spot near the target (the nearest one among equally straight spots).
            var best: (d: Double, k: Double)?
            for i in bendiness.indices {
                let d = Double(i) * ds
                guard abs(d - want) <= 0.15 * length, d > 320, d < length - 220 else { continue }
                let k = bendiness[i] + abs(d - want) * 1e-7
                if k < best?.k ?? .infinity { best = (d, k) }
            }
            guard let found = best?.d, let k = best?.k, k < 1 / 600.0 else { continue }
            let d = RaceCircuit.quantized(found)   // as sent
            guard pads.allSatisfy({ abs($0.distance - d) > length / 6 }) else { continue }
            let pose = track.pose(atDistance: d, lateralOffset: lateral)
            pads.append(BoostPad(distance: d, lateral: lateral, center: pose.position, heading: pose.heading))
        }
        return pads
    }

    /// Two or three rows of three boxes, spread round the lap, away from the grid and from the pads.
    static func placeBoxes(_ track: Track, avoiding pads: [BoostPad], rng: inout TrackRandom) -> [ItemBoxSpot] {
        let length = track.length
        let rows: [Double] = length < 5000 ? [0.32, 0.7] : [0.3, 0.58, 0.84]
        var boxes: [ItemBoxSpot] = []
        for row in rows {
            var d = (row + rng.double(-0.03...0.03)) * length
            for pad in pads where abs(pad.distance - d) < 160 { d = pad.distance + 200 }
            d = RaceCircuit.quantized(min(max(d, 360), length - 260))   // as sent
            for lateral in boxLaterals {
                boxes.append(ItemBoxSpot(distance: d, lateral: lateral,
                                         center: track.pose(atDistance: d, lateralOffset: lateral).position))
            }
        }
        return boxes
    }

    /// For evenly spaced points every ~30 units round the lap: the tightest curvature from 60 behind to 300 ahead
    /// (0 on a straight).
    static func bendiness(_ track: Track) -> [Double] {
        let n = max(40, Int((track.length / 30).rounded()))
        let points = track.centerline.sample(count: n)
        let k = TrackGenerator.curvatures(points)
        let ds = track.length / Double(n)
        let behind = Int((60 / ds).rounded(.up)), ahead = Int((300 / ds).rounded(.up))
        return (0..<n).map { i in (-behind...ahead).reduce(0) { max($0, abs(k[((i + $1) % n + n) % n])) } }
    }
}

/// The courses built recently, keyed by circuit checksum (a hit is double-checked against the whole circuit).
/// Thread-safe; building happens outside the lock.
final class CourseCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [RaceCourse] = []
    let capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity) }

    func course(for circuit: RaceCircuit) -> RaceCourse {
        if let hit = lookup(circuit) { return hit }
        let made = RaceCourse(circuit: circuit)
        lock.lock()
        defer { lock.unlock() }
        if let i = entries.firstIndex(where: { $0.circuit == circuit }) { return entries[i] }   // built twice
        entries.append(made)
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        return made
    }

    private func lookup(_ circuit: RaceCircuit) -> RaceCourse? {
        lock.lock()
        defer { lock.unlock() }
        guard let i = entries.firstIndex(where: { $0.circuit?.key == circuit.key && $0.circuit == circuit }) else {
            return nil
        }
        let course = entries.remove(at: i)
        entries.append(course)
        return course
    }
}
