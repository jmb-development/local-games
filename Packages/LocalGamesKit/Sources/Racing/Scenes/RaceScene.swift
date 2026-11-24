import Foundation
import RealtimeKit

/// A scene track: one place in a giant kitchen (or a cookout) told as a race, with real heights, open edges you
/// can fall off, drifting platforms, warned timed hazards and things that change part-way through the race.
///
/// A scene is written by hand in its cup's file (`DinnerCup`, `CookoutCup`) and takes over one classic slot
/// (`RaceScenes.slots`), so a cup never has fewer than four tracks while its scenes are being built. Everything
/// here is code, looked up by track id on every phone (`RaceScenes.scene(for:)`); only the road and its set pieces
/// cross the wire, as for any circuit (`RaceCircuit`). The rules that run it are `RaceSceneCourse` (where things
/// are) and `RaceSceneRules` (what they do to karts, host side).
///
/// Positions along the lap are written as fractions of it (`at: 0.25` is a quarter of the way round from the
/// start line), so a layout can be reshaped without moving every piece by hand. Sideways offsets are world units,
/// positive to the right of travel; the road is `2 * halfWidth` (140) wide.
///
/// Phones only agree that a circuit is a scene when its road, pads, boxes and set pieces match their own build's
/// (`RaceScenes.scene(for:)`); the sections, heights, platforms, hazards and events don't cross the wire. So once a
/// scene has shipped, changing any of those without moving the road needs Racing's `wireVersion` bumped, or two
/// builds would race the same road by different rules.
public struct RaceScene: Sendable {
    /// Which cup the scene belongs to.
    public enum Cup: Int, Sendable, CaseIterable {
        case dinner, cookout, midnight
        /// The Bake Sale Cup (`BakeSaleCup`): four slots of its own, after the twelve classics.
        case bakeSale
    }

    // MARK: Road surfaces

    /// What a stretch of road is made of: how it looks and how it drives.
    public struct Surface: Hashable, Sendable {
        /// How the 3D view dresses it (`RaceSceneWorld3D`).
        public enum Look: Int, Sendable, CaseIterable {
            /// The classic rolled-fondant deck in the circuit's road colour.
            case deck
            /// Wooden worktop or table.
            case wood
            /// A chopping board (pale end-grain wood).
            case board
            /// Brushed steel (pans, trays, the sink's drainer).
            case steel
            /// Glazed china (plates, bowls).
            case ceramic
            /// A tablecloth or tea towel.
            case cloth
            /// A barbecue grate: bars with gaps between (drawn as bars; it drives as road).
            case grate
            /// Soap suds on water.
            case suds
            /// Spilt gravy or sauce.
            case gravy
            /// Melting ice cream.
            case iceCream
            /// Lawn.
            case grass
            /// Paper (a grocery bag, a napkin).
            case paper
            /// Kitchen foil.
            case foil
            /// Picnic plastic (a cooler lid, a tray).
            case plastic
            /// Flour heaped in soft dunes: dusty, and it skids (a puff trail behind every kart).
            case flour
            /// Rolled-out dough: soft and sticky, with stretchy edges.
            case dough
            /// Poured icing: slick and glossy.
            case icing
            /// A field of sprinkles: bumpy, the kart shimmies over them.
            case sprinkles
            /// A cooling rack: wire bars with the worktop showing through the gaps; it rattles.
            case rack
            /// A frosted fridge shelf: frost crystals on cold white plastic, icy and slick.
            case frost
            /// Packed snow in a freezer drawer: crunchy, soft going.
            case snow
            /// A pool of spilled milk: glossy, slippery, rippling.
            case milk
            /// Spilled cereal: a crunchy, bumpy field of flakes and rings.
            case cereal
        }

        public var look: Look
        /// Steering grip as a share of normal (below 1 is slippery).
        public var grip: Double
        /// Top speed as a share of normal (below 1 is draggy).
        public var speed: Double
        /// Grip lost per completed lap of the kart driving it (ice cream melting): the grip is
        /// `grip - gripPerLap * lap`, never below `minGrip`.
        public var gripPerLap: Double
        /// How much of a turn's sideways momentum carries on as a skid (0 = none, as on the classic deck): on flour
        /// or icing the tail steps out and the kart slides wide of where it is pointed (`RacePhysics.kartStep`).
        public var slide: Double
        /// How far the nose shimmies either way over bumps at full speed, in radians (0 = smooth road).
        public var shimmy: Double
        /// The distance from one bump to the next (sprinkles, the bars of a rack).
        public var bumpSpacing: Double

        public init(_ look: Look, grip: Double = 1, speed: Double = 1, gripPerLap: Double = 0, slide: Double = 0,
                    shimmy: Double = 0, bumpSpacing: Double = 30) {
            self.look = look
            self.grip = grip
            self.speed = speed
            self.gripPerLap = gripPerLap
            self.slide = slide
            self.shimmy = shimmy
            self.bumpSpacing = max(4, bumpSpacing)
        }

        /// The least grip any surface ever has.
        public static let minGrip = 0.35

        /// The grip on lap `lap` (0 = the first lap).
        public func grip(lap: Int) -> Double {
            max(Self.minGrip, min(1.5, grip - gripPerLap * Double(max(0, lap))))
        }

        public static let deck = Surface(.deck)
        public static let wood = Surface(.wood)
        public static let board = Surface(.board)
        public static let steel = Surface(.steel)
        public static let ceramic = Surface(.ceramic)
        public static let cloth = Surface(.cloth)
        public static let grate = Surface(.grate)
        public static let paper = Surface(.paper)
        public static let foil = Surface(.foil)
        public static let plastic = Surface(.plastic)
        /// Slippery soap suds.
        public static let suds = Surface(.suds, grip: 0.55)
        /// Thick gravy: slows you down.
        public static let gravy = Surface(.gravy, speed: 0.72)
        /// Lawn: a little draggy.
        public static let grass = Surface(.grass, speed: 0.9)
        /// Ice cream: slippery, and slipperier every lap as it melts.
        public static let iceCream = Surface(.iceCream, grip: 0.8, gripPerLap: 0.12)
        /// Flour dunes: soft going that skids; the tail steps out in a bend and the kart drifts wide.
        public static let flour = Surface(.flour, grip: 0.9, speed: 0.9, slide: 0.5)
        /// Rolled dough: sticky and slow, but it holds you in a bend.
        public static let dough = Surface(.dough, grip: 1.1, speed: 0.7)
        /// Poured icing: fast and slick, the steering barely bites and the kart slides a little.
        public static let icing = Surface(.icing, grip: 0.6, slide: 0.2)
        /// Sprinkles: bumpy, the nose shimmies, a touch slower.
        public static let sprinkles = Surface(.sprinkles, speed: 0.93, shimmy: 0.075, bumpSpacing: 38)
        /// A cooling rack: the wires rattle under the wheels.
        public static let rack = Surface(.rack, grip: 0.92, shimmy: 0.03, bumpSpacing: 14)
        /// A frosted fridge shelf: the steering bites less and the kart slides wide in a bend.
        public static let frost = Surface(.frost, grip: 0.72, slide: 0.32)
        /// Packed freezer snow: soft and draggy, a little skiddy, a gentle crunch under the wheels.
        public static let snow = Surface(.snow, grip: 0.86, speed: 0.86, slide: 0.15, shimmy: 0.025, bumpSpacing: 26)
        /// Spilled milk: very slippery, the kart skates wide of where it points.
        public static let milk = Surface(.milk, grip: 0.6, slide: 0.62)
        /// Spilled cereal: crunchy and bumpy, the nose shimmies over the flakes and it holds you up a little.
        public static let cereal = Surface(.cereal, speed: 0.88, shimmy: 0.085, bumpSpacing: 34)
    }

    /// What is beside the road on one side of a stretch.
    public enum Edge: Int, Sendable {
        /// A verge and then a wall, as on the classic circuits (you can't leave the track).
        case wall
        /// A drop: drive off it and you fall (the tongs put you back, about two seconds lost).
        case open
    }

    /// One stretch of road from `from` to `to` (lap fractions; `to` may be below `from` to wrap past the start).
    /// Road nobody wrote a section for is the deck with walls both sides.
    public struct Section: Sendable {
        public var from: Double
        public var to: Double
        public var surface: Surface
        public var left: Edge
        public var right: Edge
        /// No road at all (a jump, or water with drifting platforms): anything not on a platform or in the air
        /// falls.
        public var isGap: Bool
        /// After this event is on (`Event`), the stretch drives like this instead (the stove is on: hot steel).
        public var after: (event: Int, surface: Surface)?
        /// How deep an open side is drawn below the road (a pan handle or a bowl's rim, standing clear of the
        /// worktop). Nil draws open sides right down to the worktop. Looks only: falling off works the same.
        public var thickness: Double?

        public init(from: Double, to: Double, surface: Surface = .deck, left: Edge = .wall, right: Edge = .wall,
                    after: (event: Int, surface: Surface)? = nil) {
            self.from = from; self.to = to; self.surface = surface; self.left = left; self.right = right
            self.isGap = false; self.after = after
        }

        /// A gap in the road (`isGap`): jump it from a ramp, or hop across on platforms.
        public static func gap(from: Double, to: Double, surface: Surface = .suds) -> Section {
            var s = Section(from: from, to: to, surface: surface, left: .open, right: .open)
            s.isGap = true
            return s
        }

        /// Open on both sides. With `thickness`, its sides are drawn only that deep (something held up off the
        /// worktop, like a pan handle), not as a solid wall down to the worktop.
        public static func ledge(from: Double, to: Double, surface: Surface = .deck,
                                 thickness: Double? = nil) -> Section {
            var s = Section(from: from, to: to, surface: surface, left: .open, right: .open)
            s.thickness = thickness
            return s
        }
    }

    // MARK: Heights

    /// The road's height above the worktop at one point of the lap. Between two levels the road eases from one
    /// height to the next; after the last it eases back to the first across the start line.
    public struct Level: Sendable {
        public var at: Double
        public var height: Double
        public init(at: Double, height: Double) { self.at = at; self.height = height }
    }

    // MARK: Platforms

    /// Something to drive on across a gap (a plate, a knife, a fork floating in the suds), drifting sideways
    /// (`swing`) and along (`drift`) on a slow cycle.
    public struct Platform: Sendable {
        public var at: Double
        public var lateral: Double
        public var halfLength: Double
        public var halfWidth: Double
        /// How far it drifts to each side.
        public var swing: Double
        /// How far it drifts along the road each way.
        public var drift: Double
        /// One drift cycle, in host steps (30 a second).
        public var period: Int
        /// Where in its cycle it starts (0...1).
        public var phase: Double
        /// What the 3D view draws (`RaceSceneArt`; 0 = a plain plate).
        public var look: Int

        public init(at: Double, lateral: Double = 0, halfLength: Double = 45, halfWidth: Double = 40,
                    swing: Double = 0, drift: Double = 0, period: Int = 240, phase: Double = 0, look: Int = 0) {
            self.at = at; self.lateral = lateral; self.halfLength = halfLength; self.halfWidth = halfWidth
            self.swing = swing; self.drift = drift; self.period = max(1, period); self.phase = phase
            self.look = look
        }
    }

    // MARK: Hazards

    /// A timed hazard: a knife chopping, a hand setting a plate down, a fork reaching in, a spatula flipping a
    /// burger. It always warns first (`warn` steps of shadow, glow or shake before it acts) and then does
    /// something real to a kart under it for `active` steps.
    public struct Hazard: Sendable {
        /// What it does to a kart it catches (a Jelly Shield takes any of them; a Toaster Rocket shrugs them off).
        public enum Effect: Sendable, Equatable {
            /// A spin-out, as an item hit.
            case spin
            /// A shove sideways at this speed (units/s; positive to the right of travel, negative to the left,
            /// 0 straight away from the hazard's middle). Next to an open edge it can knock you off.
            case knock(Double)
            /// Flung up in a hop this many steps long, flying straight on (land off the road and you fall).
            case toss(Int)
            /// Stuck: top speed cut as by syrup.
            case slow
        }

        public var at: Double
        public var lateral: Double
        /// Half its size along the road and across it (an ellipse when `round`).
        public var halfLength: Double
        public var halfWidth: Double
        public var round: Bool
        /// One cycle, in host steps (30 a second).
        public var period: Int
        /// Steps into the cycle it starts at.
        public var offset: Int
        /// Steps of warning before it acts (at least `RaceSceneCourse.minWarnSteps`).
        public var warn: Int
        /// Steps it acts for.
        public var active: Int
        public var effect: Effect
        /// Only after this event is on (`Event`); nil = from the start.
        public var event: Int?
        /// What the 3D view draws (`RaceSceneArt`).
        public var look: Int

        public init(at: Double, lateral: Double = 0, halfLength: Double = 30, halfWidth: Double = 30,
                    round: Bool = true, period: Int = 150, offset: Int = 0, warn: Int = 30, active: Int = 20,
                    effect: Effect = .spin, event: Int? = nil, look: Int = 0) {
            self.at = at; self.lateral = lateral; self.halfLength = halfLength; self.halfWidth = halfWidth
            self.round = round; self.period = max(1, period); self.offset = offset; self.warn = warn
            self.active = active; self.effect = effect; self.event = event; self.look = look
        }
    }

    // MARK: Events

    /// Something that happens part-way through a race (the stove clicks on). The host picks which lap it comes
    /// on from `laps` when the race starts (the leader starting that lap sets it off), warns for `warn` steps,
    /// then it is on until the end. Hazards and sections can wait for it.
    public struct Event: Sendable {
        /// Laps it can come on at (1 = the first lap).
        public var laps: ClosedRange<Int>
        /// Steps of warning between the leader starting the lap and the event being on.
        public var warn: Int
        public init(laps: ClosedRange<Int>, warn: Int = 90) {
            self.laps = laps
            self.warn = warn
        }
    }

    // MARK: Set pieces

    /// A classic set piece (spoon ramp, butter slick, steak, meatball, bread loaf hill, burner) at a lap fraction.
    public struct Piece: Sendable {
        public var kind: RaceFeature.Kind
        public var at: Double
        /// Sideways offset (a hill: its height).
        public var lateral: Double
        public init(_ kind: RaceFeature.Kind, at: Double, lateral: Double = 0) {
            self.kind = kind; self.at = at; self.lateral = lateral
        }
    }

    // MARK: The scene

    public let cup: Cup
    /// Its place in the cup's story, 0...3.
    public let order: Int
    public let name: String
    /// SF Symbol for the track card.
    public let symbol: String
    public let theme: RaceTheme
    /// The road's centreline (start line first, driven in point order) and width.
    public let track: Track
    public var pieces: [Piece]
    public var levels: [Level]
    public var sections: [Section]
    public var platforms: [Platform]
    public var hazards: [Hazard]
    public var events: [Event]
    /// A key the 3D view uses to find this scene's art (`RaceSceneArt`), e.g. "dinner.cooking".
    public let art: String

    public init(cup: Cup, order: Int, name: String, symbol: String, theme: RaceTheme, track: Track, art: String,
                pieces: [Piece] = [], levels: [Level] = [], sections: [Section] = [], platforms: [Platform] = [],
                hazards: [Hazard] = [], events: [Event] = []) {
        self.cup = cup; self.order = order; self.name = name; self.symbol = symbol; self.theme = theme
        self.track = track; self.art = art; self.pieces = pieces; self.levels = levels; self.sections = sections
        self.platforms = platforms; self.hazards = hazards; self.events = events
    }

    /// The classic slot this scene takes over.
    public var slot: Int { RaceScenes.slots(for: cup)[min(max(order, 0), RaceScenes.slots(for: cup).count - 1)] }

    /// A circuit drawn as a polygon with every corner rounded off by an arc of its own radius (as the classics
    /// are), `start` of the way along the first edge.
    public static func filleted(_ corners: [Vec2], radii: [Double], start: Double = 0.5) -> Track {
        RaceTracks.filletedTrack(RaceTracks.Layout(corners: corners, radii: radii, start: start))
    }

    /// A smooth circuit through `control` points (Catmull–Rom, bends eased to the tightest allowed).
    public static func smooth(_ control: [Vec2]) -> Track {
        RaceTracks.easedTrack(control)
    }
}
