import Foundation
import GameCore
import RealtimeKit

/// Every minigame in the pool.
public enum MinigameKind: String, Codable, Sendable, Hashable, CaseIterable {
    case crumbGrab, plateShove, peaDodge, pancakeFlip, eggTimer, iceCubeCurl, sprinkleCount, shoppingList,
         whiskRace, bubbleGum, noodleTug, cookieFlick, icingTrace, popcornPop, spiceRack

    /// `dexterity`: a flick or a stroke of the finger, scored where it lands.
    public enum Style: String, Codable, Sendable { case action, timing, thinking, mashing, dexterity }

    public var title: String {
        switch self {
        case .crumbGrab: return "Crumb Grab"
        case .plateShove: return "Plate Shove"
        case .peaDodge: return "Pea Roll"
        case .pancakeFlip: return "Pancake Flip"
        case .eggTimer: return "Blind Egg Timer"
        case .iceCubeCurl: return "Ice Cube Curl"
        case .sprinkleCount: return "Sprinkle Count"
        case .shoppingList: return "Shopping List"
        case .whiskRace: return "Whisk Race"
        case .bubbleGum: return "Bubble Trouble"
        case .noodleTug: return "Noodle Tug"
        case .cookieFlick: return "Cookie Flick"
        case .icingTrace: return "Icing Trace"
        case .popcornPop: return "Popcorn Pop"
        case .spiceRack: return "Spice Rack"
        }
    }

    public var howTo: String {
        switch self {
        case .crumbGrab: return "Steer with the stick and scoop up crumbs. Golden ones are worth 3. Bump rivals to make them drop one!"
        case .plateShove: return "The plate is shrinking! Push rivals off the edge and tap Dash to ram. Last one on the plate wins."
        case .peaDodge: return "Peas are rolling across the tablecloth. Dodge them! Three hits and you're out."
        case .pancakeFlip: return "Three pans, three pancakes. Tap each pan when its pancake is perfectly golden."
        case .eggTimer: return "Stop the timer exactly on the target. The numbers vanish after a moment, so count in your head!"
        case .iceCubeCurl: return "Tap to slide the ice cube when the power bar is just right. Stop nearest the mark. Two tries."
        case .sprinkleCount: return "Count the sprinkles of the asked color before the cupcake disappears, then tap the number."
        case .shoppingList: return "Memorize the shopping list, then tap every item on it. Two wrong picks and you're done."
        case .whiskRace: return "Tap as fast as you can to whisk the batter higher than everyone else."
        case .bubbleGum: return "Hold to blow a bubble, let go before it pops. When it wobbles, it's close! Biggest bubble wins."
        case .noodleTug: return "Two teams, one noodle! Tap as fast as you can to pull it your way. Drag the knot over your line to win."
        case .cookieFlick: return "Pull back on the cookie and let go to flick it onto the plate. The middle scores most. Three cookies."
        case .icingTrace: return "Trace the dotted line with one finger to pipe the icing. Cover it all and stay neat. Two tries."
        case .popcornPop: return "Tap the fluffy popcorn as it pops up. Leave the burnt kernels alone!"
        case .spiceRack: return "Watch the spice jars light up, then tap them in the same order. Each round adds one more jar."
        }
    }

    public var symbol: String {
        switch self {
        case .crumbGrab: return "basket.fill"
        case .plateShove: return "smallcircle.filled.circle"
        case .peaDodge: return "circle.hexagongrid.fill"
        case .pancakeFlip: return "frying.pan.fill"
        case .eggTimer: return "timer"
        case .iceCubeCurl: return "cube.fill"
        case .sprinkleCount: return "birthday.cake.fill"
        case .shoppingList: return "list.bullet.clipboard.fill"
        case .whiskRace: return "tornado"
        case .bubbleGum: return "balloon.fill"
        case .noodleTug: return "arrow.left.arrow.right.circle.fill"
        case .cookieFlick: return "scope"
        case .icingTrace: return "scribble.variable"
        case .popcornPop: return "popcorn.fill"
        case .spiceRack: return "square.grid.2x2.fill"
        }
    }

    public var style: Style {
        switch self {
        case .crumbGrab, .plateShove, .peaDodge: return .action
        case .pancakeFlip, .eggTimer, .iceCubeCurl, .popcornPop: return .timing
        case .sprinkleCount, .shoppingList, .spiceRack: return .thinking
        case .whiskRace, .bubbleGum, .noodleTug: return .mashing
        case .cookieFlick, .icingTrace: return .dexterity
        }
    }

    /// Simulated on the host every tick (stick input, snapshot views).
    public var isRealtime: Bool { style == .action }

    /// `PlayerPalette` index for the intro card.
    public var paletteIndex: Int {
        switch self {
        case .crumbGrab: return 3
        case .plateShove: return 0
        case .peaDodge: return 2
        case .pancakeFlip: return 5
        case .eggTimer: return 3
        case .iceCubeCurl: return 1
        case .sprinkleCount: return 7
        case .shoppingList: return 6
        case .whiskRace: return 4
        case .bubbleGum: return 7
        case .noodleTug: return 0
        case .cookieFlick: return 5
        case .icingTrace: return 7
        case .popcornPop: return 3
        case .spiceRack: return 2
        }
    }
}

/// A player's result in a minigame: higher `score` is better; equal scores share a place. `failed` marks a
/// result that scored nothing (no answer, a wrong one, a popped bubble, no taps): it shares last place.
struct MiniOutcome: Sendable, Hashable {
    var score: Double
    var detail: String
    var failed = false
}

/// The input subset a minigame sees. Times are already clamped by the host.
enum MiniInput: Sendable, Hashable {
    case stick(Vec2, seq: Int)
    case dash
    case mark(Int, t: Double)
    case answer(Int, t: Double)
    case taps(Int)
    /// Cookie Flick: throw `index` with this flick (length 0…1).
    case fling(Int, Vec2)
    /// Icing Trace: one finger stroke in the unit square.
    case trace([Vec2])
}

/// Details only one player sees.
public struct MiniPrivate: Codable, Sendable, Equatable {
    /// Cells, pans or throws I've already used.
    public var picks: [Int] = []
    /// A number worth showing to me (my score so far).
    public var value: Double?
    /// True once I'm done (answered, out, finished).
    public var done = false
    enum CodingKeys: String, CodingKey { case picks = "k", value = "v", done = "d" }
    public init(picks: [Int] = [], value: Double? = nil, done: Bool = false) {
        self.picks = picks; self.value = value; self.done = done
    }
}

/// One minigame's rules. Value types, Codable, deterministic: every random draw comes from the `GameRNG` the host
/// passes in. To add a minigame: add a `MinigameKind` case, a type conforming to this protocol, a `MiniState` and
/// `MiniView` case, a bot brain in `PartyBoardBot+Minigames.swift` and a SwiftUI view.
protocol Minigame: Codable, Sendable {
    static var kind: MinigameKind { get }
    init(players: [PlayerID], rng: inout GameRNG)
    /// Seconds of play the players see.
    var duration: TimeInterval { get }
    /// `elapsed` is the host's seconds since play went live.
    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws
    /// Real-time games simulate here; others may ignore it.
    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG)
    mutating func remove(_ player: PlayerID)
    /// True when play can end before the clock (everyone done, one player left standing).
    func isFinished(elapsed: TimeInterval) -> Bool
    func outcomes() -> [PlayerID: MiniOutcome]
    func view(elapsed: TimeInterval, final: Bool) -> MiniView
    func privateView(for player: PlayerID) -> MiniPrivate?
}

extension Minigame {
    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {}
    func privateView(for player: PlayerID) -> MiniPrivate? { nil }
}

/// The running minigame (host state). One case per game.
public enum MiniState: Codable, Sendable {
    case crumbGrab(CrumbGrab)
    case plateShove(PlateShove)
    case peaDodge(PeaDodge)
    case pancakeFlip(PancakeFlip)
    case eggTimer(EggTimer)
    case iceCubeCurl(IceCubeCurl)
    case sprinkleCount(SprinkleCount)
    case shoppingList(ShoppingList)
    case whiskRace(WhiskRace)
    case bubbleGum(BubbleGum)
    case noodleTug(NoodleTug)
    case cookieFlick(CookieFlick)
    case icingTrace(IcingTrace)
    case popcornPop(PopcornPop)
    case spiceRack(SpiceRack)

    init(kind: MinigameKind, players: [PlayerID], rng: inout GameRNG) {
        switch kind {
        case .crumbGrab: self = .crumbGrab(CrumbGrab(players: players, rng: &rng))
        case .plateShove: self = .plateShove(PlateShove(players: players, rng: &rng))
        case .peaDodge: self = .peaDodge(PeaDodge(players: players, rng: &rng))
        case .pancakeFlip: self = .pancakeFlip(PancakeFlip(players: players, rng: &rng))
        case .eggTimer: self = .eggTimer(EggTimer(players: players, rng: &rng))
        case .iceCubeCurl: self = .iceCubeCurl(IceCubeCurl(players: players, rng: &rng))
        case .sprinkleCount: self = .sprinkleCount(SprinkleCount(players: players, rng: &rng))
        case .shoppingList: self = .shoppingList(ShoppingList(players: players, rng: &rng))
        case .whiskRace: self = .whiskRace(WhiskRace(players: players, rng: &rng))
        case .bubbleGum: self = .bubbleGum(BubbleGum(players: players, rng: &rng))
        case .noodleTug: self = .noodleTug(NoodleTug(players: players, rng: &rng))
        case .cookieFlick: self = .cookieFlick(CookieFlick(players: players, rng: &rng))
        case .icingTrace: self = .icingTrace(IcingTrace(players: players, rng: &rng))
        case .popcornPop: self = .popcornPop(PopcornPop(players: players, rng: &rng))
        case .spiceRack: self = .spiceRack(SpiceRack(players: players, rng: &rng))
        }
    }

    init(_ game: any Minigame) {
        switch game {
        case let g as CrumbGrab: self = .crumbGrab(g)
        case let g as PlateShove: self = .plateShove(g)
        case let g as PeaDodge: self = .peaDodge(g)
        case let g as PancakeFlip: self = .pancakeFlip(g)
        case let g as EggTimer: self = .eggTimer(g)
        case let g as IceCubeCurl: self = .iceCubeCurl(g)
        case let g as SprinkleCount: self = .sprinkleCount(g)
        case let g as ShoppingList: self = .shoppingList(g)
        case let g as WhiskRace: self = .whiskRace(g)
        case let g as BubbleGum: self = .bubbleGum(g)
        case let g as NoodleTug: self = .noodleTug(g)
        case let g as CookieFlick: self = .cookieFlick(g)
        case let g as IcingTrace: self = .icingTrace(g)
        case let g as PopcornPop: self = .popcornPop(g)
        case let g as SpiceRack: self = .spiceRack(g)
        default: preconditionFailure("Unknown minigame \(type(of: game))")
        }
    }

    var game: any Minigame {
        switch self {
        case let .crumbGrab(g): return g
        case let .plateShove(g): return g
        case let .peaDodge(g): return g
        case let .pancakeFlip(g): return g
        case let .eggTimer(g): return g
        case let .iceCubeCurl(g): return g
        case let .sprinkleCount(g): return g
        case let .shoppingList(g): return g
        case let .whiskRace(g): return g
        case let .bubbleGum(g): return g
        case let .noodleTug(g): return g
        case let .cookieFlick(g): return g
        case let .icingTrace(g): return g
        case let .popcornPop(g): return g
        case let .spiceRack(g): return g
        }
    }

    var kind: MinigameKind { type(of: game).kind }

    /// Runs `body` on the game and stores the result (the state is untouched if `body` throws).
    mutating func update(_ body: (inout any Minigame) throws -> Void) rethrows {
        var g = game
        try body(&g)
        self = MiniState(g)
    }
}

/// The public view of the running minigame. One case per game.
public enum MiniView: Codable, Sendable, Equatable {
    case crumbGrab(CrumbGrab.View)
    case plateShove(PlateShove.View)
    case peaDodge(PeaDodge.View)
    case pancakeFlip(PancakeFlip.View)
    case eggTimer(EggTimer.View)
    case iceCubeCurl(IceCubeCurl.View)
    case sprinkleCount(SprinkleCount.View)
    case shoppingList(ShoppingList.View)
    case whiskRace(WhiskRace.View)
    case bubbleGum(BubbleGum.View)
    case noodleTug(NoodleTug.View)
    case cookieFlick(CookieFlick.View)
    case icingTrace(IcingTrace.View)
    case popcornPop(PopcornPop.View)
    case spiceRack(SpiceRack.View)
}

// MARK: - Shared helpers

enum MiniMath {
    /// Rounds to hundredths so near-identical results tie fairly.
    static func hundredths(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    static func seconds(_ x: Double) -> String { String(format: "%.2f s", x) }

    /// World units → the integer coordinates views carry (tenths of a unit).
    static func q(_ x: Double) -> Int { Int((x * 10).rounded()) }

    /// A normal draw (Box–Muller) from `rng`.
    static func gaussian<R: RandomNumberGenerator>(_ rng: inout R, mean: Double = 0, sd: Double = 1) -> Double {
        let u1 = max(1e-12, Double.random(in: 0..<1, using: &rng))
        let u2 = Double.random(in: 0..<1, using: &rng)
        return mean + sd * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

/// A round body pushed around by a stick (real-time minigames).
public struct Mover: Codable, Sendable, Hashable {
    public var p: Vec2
    public var v: Vec2 = .zero
    public var stick: Vec2 = .zero
    public var seq: Int = 0

    init(p: Vec2) { self.p = p }

    /// Accepts a stick input unless it is older than the last one (`seq` 0 always applies).
    mutating func setStick(_ s: Vec2, seq newSeq: Int) {
        if newSeq != 0 && newSeq <= seq { return }
        if newSeq != 0 { seq = newSeq }
        stick = s.clamped(length: 1)
    }

    /// Accelerates toward `stick * maxSpeed` (limited by `accel`) and moves.
    mutating func steer(dt: Double, maxSpeed: Double, accel: Double) {
        let target = stick * maxSpeed
        v += (target - v).clamped(length: accel * dt)
        p += v * dt
    }
}

/// Starting spots evenly around a circle.
func ring(_ count: Int, radius: Double) -> [Vec2] {
    (0..<max(count, 1)).map { i in
        Vec2(angle: -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(count, 1)), length: radius)
    }
}

/// Bounces two movers apart (equal mass unless given), exchanging the velocity along the contact normal.
/// Returns the normal relative speed at impact (0 when they didn't touch).
@discardableResult
func collide(_ a: inout Mover, _ b: inout Mover, radius: Double, massA: Double = 1, massB: Double = 1,
             restitution: Double = 0.9) -> Double {
    guard let contact = Collision.resolveCircles(&a.p, radiusA: radius, massA: massA, &b.p, radiusB: radius,
                                                 massB: massB) else { return 0 }
    let n = contact.normal          // from a toward b
    let rel = (a.v - b.v).dot(n)
    guard rel > 0 else { return 0 }
    let j = (1 + restitution) * rel / (1 / massA + 1 / massB)
    a.v -= n * (j / massA)
    b.v += n * (j / massB)
    return rel
}
