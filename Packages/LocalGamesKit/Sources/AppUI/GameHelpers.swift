import Foundation
import GameCore
import Cards

/// Selection rules for a hand of cards, shared by every card game's `HandView`.
public enum HandSelection {
    /// `selection` after tapping `card`: tapping a selected card deselects it; tapping another adds it.
    /// With `limit` 1 a new tap replaces the selection; with a larger limit, taps beyond it are ignored.
    public static func toggle(_ card: Card, in selection: Set<Card>, limit: Int? = nil) -> Set<Card> {
        var s = selection
        if s.contains(card) {
            s.remove(card)
            return s
        }
        if let limit {
            if limit <= 0 { return s }
            if limit == 1 { return [card] }
            if s.count >= limit { return s }
        }
        s.insert(card)
        return s
    }
}

/// Numbers behind `CountdownRing`, testable without SwiftUI.
public struct Countdown: Hashable, Sendable {
    /// Seconds left (clamped to 0...total).
    public let remaining: TimeInterval
    /// Length of the whole phase in seconds (at least a tiny positive number).
    public let total: TimeInterval

    /// Creates a countdown; a non-finite or negative `remaining` is treated as 0. A missing (non-finite or
    /// non-positive) `total` becomes `remaining`, so the ring is full and still shows the real seconds left.
    public init(remaining: TimeInterval, total: TimeInterval) {
        let r = remaining.isFinite && remaining > 0 ? remaining : 0
        let t = total.isFinite && total > 0 ? total : max(r, 0.000_001)
        self.total = t
        self.remaining = min(r, t)
    }

    /// Fraction of time left, 1 → 0.
    public var fraction: Double { remaining / total }

    /// Whole seconds to display, rounded up so "1" shows until the very end.
    /// Capped so an absurd (but finite) duration such as 1e300 can't trap the `Int` conversion.
    public var displaySeconds: Int { Int(min(remaining.rounded(.up), Self.maxDisplaySeconds)) }

    /// Largest number of seconds `displaySeconds` reports (about 31 years).
    static let maxDisplaySeconds: TimeInterval = 999_999_999

    /// True in the last quarter (or last 5 seconds), when the ring turns red and pulses.
    public var isUrgent: Bool { remaining > 0 && (fraction <= 0.25 || remaining <= 5) }

    /// True once time is up.
    public var isFinished: Bool { remaining <= 0 }
}

/// One confetti piece. Positions are fractions of the container (x 0...1, y from just above the top).
public struct ConfettiParticle: Hashable, Sendable {
    /// Starting horizontal position, 0...1.
    public let x: Double
    /// Seconds before this piece starts falling.
    public let delay: Double
    /// Fall speed in container heights per second.
    public let speed: Double
    /// Horizontal sway amplitude (fraction of width).
    public let sway: Double
    /// Sway frequency (radians per second).
    public let swayRate: Double
    /// Spin (radians per second).
    public let spin: Double
    /// Size in points.
    public let size: Double
    /// Palette color.
    public let colorIndex: Int

    /// Where the piece is `t` seconds after the burst started: `nil` before it starts or once it has fallen out.
    public func position(at t: Double) -> (x: Double, y: Double, angle: Double)? {
        let local = t - delay
        guard local >= 0 else { return nil }
        let y = -0.05 + speed * local
        guard y <= 1.1 else { return nil }
        return (x + sway * sin(swayRate * local), y, spin * local)
    }

    /// `count` deterministic particles for `seed`.
    public static func burst(count: Int, seed: UInt64) -> [ConfettiParticle] {
        var rng = GameRNG(seed: seed)
        func unit() -> Double { Double(rng.next() >> 11) / Double(UInt64(1) << 53) }
        return (0..<max(0, count)).map { _ in
            ConfettiParticle(x: unit(), delay: unit() * 1.2, speed: 0.25 + unit() * 0.3,
                             sway: 0.01 + unit() * 0.04, swayRate: 1.5 + unit() * 3,
                             spin: (unit() - 0.5) * 12, size: 6 + unit() * 6,
                             colorIndex: Int(rng.next() % UInt64(PlayerPalette.count)))
        }
    }

    /// Seconds until every particle in `particles` has fallen out of view.
    public static func lifetime(of particles: [ConfettiParticle]) -> Double {
        particles.map { $0.delay + 1.15 / $0.speed }.max() ?? 0
    }
}

public extension GameInfo {
    /// Each game's palette index, chosen by hand so neighbors in a Home section's grid never share a color (in two columns, or
    /// in one at accessibility text sizes) and
    /// no game is yellow (yellow cards and buttons are hard to read). Palette: 0 red, 1 blue, 2 green,
    /// 3 yellow, 4 purple, 5 orange, 6 teal, 7 pink.
    static let accentIndices: [String: Int] = [
        "crazy-eights": 5, // orange
        "cheat": 4,        // purple
        "hold-em": 2,      // green
        "werewolf": 7,     // pink
        "party-board": 7,  // pink (not red: it sits under Racing in Featured)
        "sketch": 1,       // blue
        "minefield": 6,    // teal
        "who-said-it": 4,  // purple
        "racing": 0,       // red
        "bumper": 5,       // orange
        "splat-pack": 4,   // purple
        "reflex": 1,       // blue (not teal: it sits beside Minefield in Labs)
        "memory-match": 2, // green
        "chess": 1,        // blue
        "tic-tac-toe": 0,  // red (not blue: it sits right under Chess when the grid is one column)
        "baseball": 2,     // green
        "football": 6,     // teal
    ]

    /// This game's palette index for its card, detail sheet and buttons: from `accentIndices`, or for a game not
    /// in that map, a stable index derived from `id` (skipping yellow).
    var accentIndex: Int {
        if let index = Self.accentIndices[id] { return index }
        let hashed = PlayerProfile.stableIndex(id, PlayerPalette.count)
        return hashed == 3 ? 1 : hashed
    }
}

public extension StandingRow {
    /// The row as a `PlayerInfo`, for avatar views.
    var playerInfo: PlayerInfo { PlayerInfo(id: playerID, name: name, avatar: avatar, colorIndex: colorIndex, isBot: isBot,
                                     look: look) }
}
