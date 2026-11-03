import Foundation

/// How a kart part shifts the four kart stats, in small whole steps ("pips", each -1, 0 or +1 per part).
///
/// Every part's pips add up to zero, so a part only ever trades one thing for another: nothing in the cupboard is
/// strictly better than anything else, and every finished kart's pips add up to zero too.
public struct KartStats: Hashable, Sendable {
    /// Top speed.
    public var speed: Int
    /// How quickly the kart gets up to speed.
    public var accel: Int
    /// How sharply it turns (grip).
    public var grip: Int
    /// How hard it shoves (and how little it gets shoved) in a bump.
    public var weight: Int

    public init(speed: Int = 0, accel: Int = 0, grip: Int = 0, weight: Int = 0) {
        self.speed = speed; self.accel = accel; self.grip = grip; self.weight = weight
    }

    public static let zero = KartStats()

    public static func + (a: KartStats, b: KartStats) -> KartStats {
        KartStats(speed: a.speed + b.speed, accel: a.accel + b.accel, grip: a.grip + b.grip,
                  weight: a.weight + b.weight)
    }

    /// The four stats in display order (speed, acceleration, grip, weight).
    public var all: [Int] { [speed, accel, grip, weight] }
    /// Sum of all pips (0 for every part, and so for every kart).
    public var total: Int { speed + accel + grip + weight }

    /// True when `self` is at least as good as `other` everywhere and better somewhere.
    public func dominates(_ other: KartStats) -> Bool {
        zip(all, other.all).allSatisfy { $0 >= $1 } && all != other.all
    }

    /// Display names for the four stats.
    public static let names = ["Speed", "Pickup", "Grip", "Weight"]
    /// SF Symbols for the four stats.
    public static let symbols = ["speedometer", "hare.fill", "arrow.triangle.turn.up.right.circle.fill", "scalemass.fill"]
}

/// One kitchen part a kart can be built from.
public struct KartPart: Hashable, Sendable, Identifiable {
    public enum Slot: Int, CaseIterable, Sendable {
        case body, wheels, topping

        public var title: String {
            switch self {
            case .body: return "Body"
            case .wheels: return "Wheels"
            case .topping: return "Topping"
            }
        }
    }

    public let slot: Slot
    /// Index within its slot (what is sent).
    public let index: Int
    public let name: String
    /// A few words on what it does.
    public let blurb: String
    /// SF Symbol for its chip.
    public let symbol: String
    public let stats: KartStats

    public var id: String { "\(slot.rawValue).\(index)" }
}

/// The parts cupboard. Original kitchen-table parts; every one trades something for something else.
public enum KartParts {
    public static let bodies: [KartPart] = [
        KartPart(slot: .body, index: 0, name: "Lunchbox", blurb: "Good at everything",
                 symbol: "takeoutbag.and.cup.and.straw.fill", stats: .zero),
        KartPart(slot: .body, index: 1, name: "Toaster", blurb: "Fast and heavy, but slow to turn",
                 symbol: "oven.fill", stats: KartStats(speed: 1, accel: -1, grip: -1, weight: 1)),
        KartPart(slot: .body, index: 2, name: "Teacup", blurb: "Light and nimble",
                 symbol: "cup.and.saucer.fill", stats: KartStats(speed: -1, accel: 1, grip: 1, weight: -1)),
        KartPart(slot: .body, index: 3, name: "Gravy Boat", blurb: "Quick on straights, slides in bends",
                 symbol: "drop.fill", stats: KartStats(speed: 1, grip: -1)),
        KartPart(slot: .body, index: 4, name: "Butter Dish", blurb: "A heavy bumper, slow to get going",
                 symbol: "square.fill", stats: KartStats(accel: -1, weight: 1)),
    ]

    public static let wheels: [KartPart] = [
        KartPart(slot: .wheels, index: 0, name: "Bottle Caps", blurb: "Steady all round",
                 symbol: "gearshape.fill", stats: .zero),
        KartPart(slot: .wheels, index: 1, name: "Cookies", blurb: "Quick off the line, but light",
                 symbol: "circle.hexagongrid.fill", stats: KartStats(accel: 1, weight: -1)),
        KartPart(slot: .wheels, index: 2, name: "Meatballs", blurb: "Extra grip, a little slower",
                 symbol: "circle.fill", stats: KartStats(speed: -1, grip: 1)),
        KartPart(slot: .wheels, index: 3, name: "Donuts", blurb: "Roll fast once they get going",
                 symbol: "life.preserver.fill", stats: KartStats(speed: 1, accel: -1)),
    ]

    public static let toppings: [KartPart] = [
        KartPart(slot: .topping, index: 0, name: "Cherry", blurb: "Just looks lovely",
                 symbol: "heart.fill", stats: .zero),
        KartPart(slot: .topping, index: 1, name: "Spoon Spoiler", blurb: "More grip, slower pickup",
                 symbol: "fork.knife", stats: KartStats(accel: -1, grip: 1)),
        KartPart(slot: .topping, index: 2, name: "Whisk Fan", blurb: "Extra speed, easier to shove",
                 symbol: "fan.fill", stats: KartStats(speed: 1, weight: -1)),
        KartPart(slot: .topping, index: 3, name: "Pot Lid", blurb: "A heavy bumper, harder to steer",
                 symbol: "shield.fill", stats: KartStats(grip: -1, weight: 1)),
    ]

    /// The parts for `slot`.
    public static func parts(_ slot: KartPart.Slot) -> [KartPart] {
        switch slot {
        case .body: return bodies
        case .wheels: return wheels
        case .topping: return toppings
        }
    }
}

/// A kart built from one body, one set of wheels and one topping. Sent as a single small number
/// (`code`: body x 100 + wheels x 10 + topping, so the Toaster on Donuts with a Cherry is 130), and carried in
/// `KartState`, so the host's physics, the client's prediction and the bots all drive the same kart.
public struct KartBuild: Hashable, Sendable, Codable, CustomStringConvertible {
    public var body: Int
    public var wheels: Int
    public var topping: Int

    public init(body: Int = 0, wheels: Int = 0, topping: Int = 0) {
        self.body = body; self.wheels = wheels; self.topping = topping
    }

    /// Lunchbox on Bottle Caps with a Cherry: every stat in the middle.
    public static let standard = KartBuild()

    // MARK: Wire form

    public var code: Int { body * 100 + wheels * 10 + topping }

    /// The build for `code`, or nil when it names a part that isn't in the cupboard.
    public init?(code: Int) {
        guard code >= 0, code < 1000 else { return nil }
        let build = KartBuild(body: code / 100, wheels: (code / 10) % 10, topping: code % 10)
        guard build.isValid else { return nil }
        self = build
    }

    public var isValid: Bool {
        KartParts.bodies.indices.contains(body) && KartParts.wheels.indices.contains(wheels)
            && KartParts.toppings.indices.contains(topping)
    }

    public init(from decoder: Decoder) throws {
        let code = try decoder.singleValueContainer().decode(Int.self)
        self = KartBuild(code: code) ?? .standard   // a part from a newer phone reads as the standard kart
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(code)
    }

    public var description: String { "\(code)" }

    // MARK: Parts and stats

    public var bodyPart: KartPart { KartParts.bodies[KartParts.bodies.indices.contains(body) ? body : 0] }
    public var wheelPart: KartPart { KartParts.wheels[KartParts.wheels.indices.contains(wheels) ? wheels : 0] }
    public var toppingPart: KartPart {
        KartParts.toppings[KartParts.toppings.indices.contains(topping) ? topping : 0]
    }

    /// The part in `slot`.
    public func part(_ slot: KartPart.Slot) -> KartPart {
        switch slot {
        case .body: return bodyPart
        case .wheels: return wheelPart
        case .topping: return toppingPart
        }
    }

    /// The same kart with the part in `slot` swapped for `index`.
    public func with(_ slot: KartPart.Slot, _ index: Int) -> KartBuild {
        var b = self
        switch slot {
        case .body: b.body = index
        case .wheels: b.wheels = index
        case .topping: b.topping = index
        }
        return b.isValid ? b : self
    }

    /// The kart's stats: its three parts' pips added up.
    public var stats: KartStats { bodyPart.stats + wheelPart.stats + toppingPart.stats }

    // MARK: Physics
    //
    // Small, honest numbers: the extremes (three pips one way) are 6% top speed, 24% acceleration, 12% grip or
    // 60% bump weight, always paid for with the same number of pips somewhere else.

    /// Top speed change per pip.
    public static let speedPerPip = 0.02
    /// Acceleration change per pip.
    public static let accelPerPip = 0.08
    /// Turn rate change per pip.
    public static let gripPerPip = 0.04
    /// Bump weight change per pip.
    public static let weightPerPip = 0.2

    /// Multiplier on the kart's normal top speed (boosts and the rocket are the same for everyone).
    public var speedFactor: Double { 1 + Self.speedPerPip * Double(stats.speed) }
    /// Multiplier on its acceleration.
    public var accelFactor: Double { 1 + Self.accelPerPip * Double(stats.accel) }
    /// Multiplier on its turn rate.
    public var gripFactor: Double { 1 + Self.gripPerPip * Double(stats.grip) }
    /// Multiplier on its weight in bumps.
    public var massFactor: Double { max(0.4, 1 + Self.weightPerPip * Double(stats.weight)) }

    /// Every possible kart.
    public static var all: [KartBuild] {
        KartParts.bodies.indices.flatMap { b in
            KartParts.wheels.indices.flatMap { w in
                KartParts.toppings.indices.map { t in KartBuild(body: b, wheels: w, topping: t) }
            }
        }
    }

    // MARK: Computer players

    /// Builds computer players pick from: sensible, balanced karts that don't carry extra weight they can't use
    /// (every stat within one pip of the middle, weight even).
    public static let botChoices: [KartBuild] = all.filter { b in
        let s = b.stats
        return s.weight == 0 && s.all.allSatisfy { abs($0) <= 1 } && b != .standard
    } + [.standard]

    /// A computer player's kart, picked deterministically from the match seed and its seat (no random numbers
    /// are drawn from the game's generator, so the rest of the match is unchanged by it).
    public static func botPick(seed: UInt64, seat: Int) -> KartBuild {
        var z = seed &+ UInt64(truncatingIfNeeded: seat &+ 1) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        let choices = botChoices
        return choices[Int(z % UInt64(choices.count))]
    }
}
