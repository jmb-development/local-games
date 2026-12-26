import Foundation
import GameCore
import RealtimeKit

/// Every minigame in the pool.
public enum MinigameKind: String, Codable, Sendable, Hashable, CaseIterable {
    case crumbGrab, plateShove, peaDodge, noodleTug
    /// Rounds from the app's other games: a race, an icing fight and a kickabout.
    case lapDash, icingSplat, kickOff
    /// One against everyone, when the spaces say so (`PartyBoard.drawTeams`): never drawn from the pool.
    case rollingPin
    /// The match's last: played once, after the last round.
    case cakeClimb

    /// What a round can draw.
    public static let pool: [MinigameKind] = [.crumbGrab, .plateShove, .peaDodge, .noodleTug, .lapDash, .icingSplat, .kickOff]

    public var title: String {
        switch self {
        case .crumbGrab: return "Crumb Grab"
        case .plateShove: return "Bumper Pan"
        case .peaDodge: return "Pea Roll"
        case .noodleTug: return "Noodle Tug"
        case .lapDash: return "Lap Dash"
        case .icingSplat: return "Icing Splat"
        case .kickOff: return "Kick-Off"
        case .rollingPin: return "Rolling Pin"
        case .cakeClimb: return "Cake Climb"
        }
    }

    public var howTo: String {
        switch self {
        case .crumbGrab: return "Pick up crumbs. Golden ones are worth 3. Bump a rival to make them drop one."
        case .plateShove: return "Shove the others off the edge. Dash to ram. Three slips and you're out. Last one in the pan wins."
        case .peaDodge: return "Dodge the rolling peas. Three hits and you're out."
        case .noodleTug: return "Two teams, one noodle. Tap fast to pull the knot over your line."
        case .lapDash: return "Three laps round the loaf. Peppers make you fast and butter makes you spin. First one home wins."
        case .icingSplat: return "Ice the biscuit in your colour, over everyone else's. Splat throws a dollop that trips up rivals. Most icing wins."
        case .kickOff: return "Get the tomato into the far goal. Kick when you're close to it. First to three goals wins, or whoever is ahead when time is up."
        case .rollingPin: return "Run round the rolling pin or hop over it. If anyone has a heart left at the end, all of you win."
        case .cakeClimb: return "Race to the top and hop over the cherries. First one up wins a golden spoon. If you're behind, you start higher."
        }
    }

    /// How it reads to the one the others play against.
    public var soloHowTo: String { self == .rollingPin ? "You're on the rolling pin. Slide it into place and Roll. Flatten everyone to win." : howTo }

    /// How it reads when it is played two against two.
    public var teamHowTo: String {
        switch self {
        case .crumbGrab: return "Pick up crumbs with your team. All your piles count together."
        case .icingSplat: return "Ice the biscuit with your team, over the other team's. Splat throws a dollop that trips them up. Most icing wins."
        case .plateShove, .peaDodge, .noodleTug, .cakeClimb, .lapDash, .kickOff, .rollingPin: return howTo
        }
    }

    public var symbol: String {
        switch self {
        case .crumbGrab: return "basket.fill"
        case .plateShove: return "frying.pan.fill"
        case .peaDodge: return "circle.hexagongrid.fill"
        case .noodleTug: return "arrow.left.arrow.right.circle.fill"
        case .cakeClimb: return "birthday.cake.fill"
        case .lapDash: return "flag.checkered"
        case .icingSplat: return "paintbrush.fill"
        case .kickOff: return "soccerball"
        case .rollingPin: return "cylinder.fill"
        }
    }

    /// The round button beside the stick, where there is one (it sends `.dash`).
    struct Button {
        let title: String, symbol: String, cooldown: TimeInterval
    }

    /// The one the others play against has another.
    var soloButton: Button? { self == .rollingPin ? Button(title: "Roll", symbol: "arrow.up.arrow.down", cooldown: 0.3) : button }

    var button: Button? {
        switch self {
        case .plateShove: return Button(title: "Dash", symbol: "bolt.fill", cooldown: PlateShove.dashCooldown)
        case .cakeClimb: return Button(title: "Hop", symbol: "arrow.up", cooldown: CakeClimb.hopCooldown)
        case .icingSplat: return Button(title: "Splat", symbol: "drop.fill", cooldown: IcingSplat.throwCooldown)
        case .kickOff: return Button(title: "Kick", symbol: "soccerball", cooldown: KickOff.cooldown)
        case .rollingPin: return Button(title: "Hop", symbol: "arrow.up", cooldown: RollingPin.hopCooldown)
        case .crumbGrab, .peaDodge, .noodleTug, .lapDash: return nil
        }
    }

    /// Whether the host simulates it every tick.
    public var isRealtime: Bool { self != .noodleTug }

    /// `PlayerPalette` index used for the intro card.
    public var paletteIndex: Int {
        switch self {
        case .crumbGrab: return 3
        case .plateShove: return 5
        case .peaDodge: return 2
        case .noodleTug: return 0
        case .cakeClimb: return 7
        case .lapDash: return 1
        case .icingSplat: return 6
        case .kickOff: return 4
        case .rollingPin: return 5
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

/// The input a minigame sees.
enum MiniInput: Sendable, Hashable {
    case stick(Vec2, seq: Int)
    case dash
    case taps(Int)
}

/// Details only one player sees.
public struct MiniPrivate: Codable, Sendable, Equatable {
    /// A number worth showing to me (my score so far).
    public var value: Double?
    /// True once I'm done (out, finished).
    public var done = false
    enum CodingKeys: String, CodingKey { case value = "v", done = "d" }
    public init(value: Double? = nil, done: Bool = false) {
        self.value = value; self.done = done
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
    case noodleTug(NoodleTug)
    case cakeClimb(CakeClimb)
    case lapDash(LapDash)
    case icingSplat(IcingSplat)
    case kickOff(KickOff)
    case rollingPin(RollingPin)

    init(kind: MinigameKind, players: [PlayerID], teams: [[PlayerID]]? = nil, rng: inout GameRNG) {
        switch kind {
        case .crumbGrab: self = .crumbGrab(CrumbGrab(players: players, rng: &rng))
        case .plateShove: self = .plateShove(PlateShove(players: players, rng: &rng))
        case .peaDodge: self = .peaDodge(PeaDodge(players: players, rng: &rng))
        case .noodleTug: self = .noodleTug(teams.map(NoodleTug.init(teams:)) ?? NoodleTug(players: players, rng: &rng))
        case .cakeClimb: self = .cakeClimb(CakeClimb(players: players, rng: &rng))
        case .lapDash: self = .lapDash(LapDash(players: players, rng: &rng))
        case .icingSplat: self = .icingSplat(teams.map(IcingSplat.init(sides:)) ?? IcingSplat(players: players, rng: &rng))
        case .kickOff: self = .kickOff(teams.map(KickOff.init(teams:)) ?? KickOff(players: players, rng: &rng))
        case .rollingPin:
            // The side of one is on the pin.
            if let teams, let solo = teams.first(where: { $0.count == 1 })?.first {
                self = .rollingPin(RollingPin(solo: solo, runners: teams.flatMap { $0 }.filter { $0 != solo }))
            } else {
                self = .rollingPin(RollingPin(players: players, rng: &rng))
            }
        }
    }

    init(_ game: any Minigame) {
        switch game {
        case let g as CrumbGrab: self = .crumbGrab(g)
        case let g as PlateShove: self = .plateShove(g)
        case let g as PeaDodge: self = .peaDodge(g)
        case let g as NoodleTug: self = .noodleTug(g)
        case let g as CakeClimb: self = .cakeClimb(g)
        case let g as LapDash: self = .lapDash(g)
        case let g as IcingSplat: self = .icingSplat(g)
        case let g as KickOff: self = .kickOff(g)
        case let g as RollingPin: self = .rollingPin(g)
        default: preconditionFailure("Unknown minigame \(type(of: game))")
        }
    }

    var game: any Minigame {
        switch self {
        case let .crumbGrab(g): return g
        case let .plateShove(g): return g
        case let .peaDodge(g): return g
        case let .noodleTug(g): return g
        case let .cakeClimb(g): return g
        case let .lapDash(g): return g
        case let .icingSplat(g): return g
        case let .kickOff(g): return g
        case let .rollingPin(g): return g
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
    case noodleTug(NoodleTug.View)
    case cakeClimb(CakeClimb.View)
    case lapDash(LapDash.View)
    case icingSplat(IcingSplat.View)
    case kickOff(KickOff.View)
    case rollingPin(RollingPin.View)
}

// MARK: - Shared helpers

enum MiniMath {
    /// Rounds to hundredths so near-identical results tie fairly.
    static func hundredths(_ x: Double) -> Double { (x * 100).rounded() / 100 }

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

    /// How many sends behind a stick input can be and still count as late rather than from a phone that came back and
    /// started counting again.
    static let staleWindow = 60

    /// Accepts a stick input unless it is a late copy, older than the last one (`seq` 0 always applies).
    mutating func setStick(_ s: Vec2, seq newSeq: Int) {
        if newSeq != 0, newSeq <= seq, seq - newSeq <= min(Self.staleWindow, seq / 2) { return }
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
