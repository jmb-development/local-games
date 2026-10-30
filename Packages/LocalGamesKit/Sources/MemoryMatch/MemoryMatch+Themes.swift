import Foundation
import GameCore

extension MemoryMatch {
    /// A set of pictures for one game. Every theme has at least 15 distinct single-glyph emoji (the biggest grid
    /// needs 15 pairs). The icon is public, so it is never one of the faces (it must not hint at a hidden card).
    public struct Theme: Sendable, Hashable {
        public var name: String
        /// Shown next to the theme name.
        public var icon: String
        public var faces: [String]
    }

    /// The most pairs any grid needs (30 cards).
    public static let maxPairs = 15

    /// Picked by the game's RNG at the start of each match.
    public static let themes: [Theme] = [
        Theme(name: "Animals", icon: "🐾",
              faces: ["🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🐔"]),
        Theme(name: "Yummy Food", icon: "🍴",
              faces: ["🍎", "🍌", "🍇", "🍓", "🍉", "🍒", "🍍", "🥝", "🍕", "🍔", "🌮", "🍩", "🍪", "🧁", "🍦", "🥕"]),
        Theme(name: "Outer Space", icon: "✨",
              faces: ["🚀", "🌙", "⭐", "🪐", "🌍", "👽", "🛸", "🌞", "🌟", "💫", "🔭", "🌌", "🌠", "🌕", "🤖", "🌑"]),
        Theme(name: "Under the Sea", icon: "🌊",
              faces: ["🐠", "🐟", "🐡", "🦈", "🐙", "🦑", "🦀", "🦞", "🐳", "🐬", "🦭", "🐢", "🐚", "🪸", "🦐", "🪼"]),
        Theme(name: "Garden", icon: "🌱",
              faces: ["🐝", "🐞", "🦋", "🐛", "🐌", "🐜", "🌻", "🌷", "🌹", "🌼", "🍄", "🌵", "🌲", "🍀", "🌸", "🦔"]),
        Theme(name: "Sports", icon: "🏅",
              faces: ["⚽", "🏀", "🏈", "⚾", "🎾", "🏐", "🏉", "🎱", "🏓", "🏸", "🥊", "🛹", "⛳", "🥏", "🏒", "🎳"]),
        Theme(name: "Things That Go", icon: "🚦",
              faces: ["🚗", "🚕", "🚙", "🚌", "🚓", "🚑", "🚒", "🚐", "🛻", "🚚", "🚜", "🚲", "🛵", "🚂", "🚁", "⛵"]),
    ]

    /// Columns × rows for a player count, laid out for a portrait phone:
    /// 1–2 players 4 × 4 (8 pairs), 3–4 players 4 × 5 (10 pairs), 5–6 players 5 × 6 (15 pairs).
    public static func gridSize(forPlayerCount count: Int) -> (columns: Int, rows: Int) {
        switch count {
        case ...2: return (4, 4)
        case 3...4: return (4, 5)
        default: return (5, 6)
        }
    }
}
