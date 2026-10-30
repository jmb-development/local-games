import Foundation

/// Stable identity of a player for the duration of a session.
/// On device this is derived from the peer's display name + a random suffix chosen at install time.
public struct PlayerID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public var description: String { rawValue }
    public static func < (a: PlayerID, b: PlayerID) -> Bool { a.rawValue < b.rawValue }
}

/// Everything the UI needs to show a player: name, emoji avatar and a palette index.
public struct PlayerInfo: Hashable, Codable, Sendable, Identifiable {
    public var id: PlayerID
    public var name: String
    /// A single emoji chosen by the player, e.g. "🦊".
    public var avatar: String
    /// Index into `PlayerPalette` (0..<PlayerPalette.count). Assigned by the lobby so every player has a distinct colour.
    public var colorIndex: Int

    public init(id: PlayerID, name: String, avatar: String = "🙂", colorIndex: Int = 0) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.colorIndex = colorIndex
    }
}

/// Shared colour palette so every game shows the same colour for the same player.
/// Values are (red, green, blue) in 0...1. AppUI turns these into SwiftUI `Color`s.
public enum PlayerPalette {
    public static let colors: [(r: Double, g: Double, b: Double)] = [
        (0.91, 0.30, 0.24), // red
        (0.20, 0.60, 0.86), // blue
        (0.18, 0.80, 0.44), // green
        (0.95, 0.77, 0.06), // yellow
        (0.61, 0.35, 0.71), // purple
        (0.90, 0.49, 0.13), // orange
        (0.10, 0.74, 0.61), // teal
        (0.93, 0.44, 0.69), // pink
    ]
    public static var count: Int { colors.count }
}

public extension Array where Element == PlayerInfo {
    /// Convenience used by test code and game setup.
    static func sample(_ count: Int) -> [PlayerInfo] {
        let names = ["Ava", "Ben", "Cleo", "Dev", "Eli", "Fay", "Gus", "Hal", "Ivy", "Jo"]
        let avatars = ["🦊", "🐼", "🐸", "🦁", "🐙", "🦄", "🐯", "🐧", "🐨", "🦖"]
        return (0..<count).map { i in
            PlayerInfo(id: PlayerID("p\(i + 1)"), name: names[i % names.count],
                       avatar: avatars[i % avatars.count], colorIndex: i % PlayerPalette.count)
        }
    }
}
