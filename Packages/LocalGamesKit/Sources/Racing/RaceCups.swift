import Foundation
import GameCore
import RealtimeKit

/// A cup: four circuits raced back to back, points for every finish, a podium at the end.
public struct RaceCup: Sendable, Hashable, Identifiable {
    /// The cup's id (sent on the wire; `RaceCups.cup(_:)` finds it).
    public let id: Int
    public let name: String
    /// SF Symbol for the cup's card.
    public let symbol: String
    /// One short line for the setup card.
    public let blurb: String
    /// The four circuits, in race order.
    public let tracks: [RaceTrackID]
}

/// The cups, the points table, and the choices a player can vote for before the first race.
public enum RaceCups {
    /// Races in a cup.
    public static let racesPerCup = 4

    /// Points for 1st, 2nd, 3rd... (anyone further back, or who left, gets 0).
    public static let points: [Int] = [10, 7, 5, 3, 2, 1]

    /// Points for finishing `place` (1-based).
    public static func points(forPlace place: Int) -> Int {
        place >= 1 && place <= points.count ? points[place - 1] : 0
    }

    /// Fixed generator seeds for the Mystery Pantry Cup (always the same four circuits, so it can be learned).
    public static let pantrySeeds: [UInt32] = [2_024, 77_777, 31_415, 9_001]

    /// The Bake Sale Cup's id: a cup of its own (no classic cup gave up its slots).
    public static let bakeSaleCupID = 4

    /// The Mystery Pantry Cup's id (four generated circuits). It is no longer offered (1.0 has exactly the four
    /// scene cups), but it still resolves (`cup(_:)`), so a host on an older build that picks it races it as
    /// before, and its circuits can still be raced (`-LGDebugRaceTrack gen:<seed>`, or a random race).
    public static let pantryCupID = 3

    /// The cups offered, in the order the setup screen lists them, easiest first: Dinner, Cookout, Midnight Snack,
    /// Bake Sale. A cup's place here is not always its id: look one up with `cup(_:)`. Every classic circuit is in
    /// exactly one of them.
    public static let all: [RaceCup] = everyCup.filter { $0.id != pantryCupID }

    /// Every cup there is, offered or not, in listing order (`all`, then the hidden Mystery Pantry).
    static let everyCup: [RaceCup] = classicCups.map { cup in
        guard let scenes = RaceScene.Cup.allCases.first(where: { RaceScenes.cupIndex(for: $0) == cup.id }),
              RaceScenes.hasScenes(scenes) else { return cup }
        // A scene cup: its slots in story order, under its own name once its first scene is in.
        let look = RaceScenes.cupLook(scenes)
        return RaceCup(id: cup.id, name: look.name, symbol: look.symbol, blurb: look.blurb,
                       tracks: RaceScenes.slots(for: scenes).map { .classic($0) })
    }.sorted { listOrder($0.id) < listOrder($1.id) }

    /// Where cup `id` is listed: the Bake Sale Cup goes in after the Midnight Snack Cup, the hidden Mystery Pantry
    /// last.
    private static func listOrder(_ id: Int) -> Double {
        id == bakeSaleCupID ? 2.5 : (id == pantryCupID ? 9 : Double(id))
    }

    /// The cups before any scene cup takes one over.
    static let classicCups: [RaceCup] = [
        RaceCup(id: 0, name: "Breakfast Cup", symbol: "sun.horizon.fill",
                blurb: "Wide, sweeping bends to warm up on",
                tracks: [.classic(0), .classic(10), .classic(6), .classic(5)]),
        RaceCup(id: 1, name: "Tidy-Up Cup", symbol: "puzzlepiece.fill",
                blurb: "Square corners round the toys and shelves",
                tracks: [.classic(3), .classic(7), .classic(11), .classic(4)]),
        RaceCup(id: 2, name: "Midnight Snack Cup", symbol: "moon.stars.fill",
                blurb: "Twisty esses and chicanes for brave drivers",
                tracks: [.classic(8), .classic(9), .classic(2), .classic(1)]),
        RaceCup(id: 3, name: "Mystery Pantry Cup", symbol: "sparkles",
                blurb: "Four surprise circuits from the back of the cupboard",
                tracks: pantrySeeds.map { .generated(seed: $0) }),
        // New in 1.0: four circuits in slots of their own (`RaceScenes.slots(for: .bakeSale)`).
        RaceCup(id: bakeSaleCupID, name: "Bake Sale Cup", symbol: "birthday.cake.fill",
                blurb: "Flour, dough, icing and the sale table",
                tracks: [.classic(12), .classic(13), .classic(14), .classic(15)]),
    ]

    /// The cup for `id` (the hidden Mystery Pantry included), or nil when there is none.
    public static func cup(_ id: Int) -> RaceCup? {
        everyCup.first { $0.id == id }
    }

    /// Every circuit offered for a single race (each offered cup's circuits, in cup order).
    public static var pickableTracks: [RaceTrackID] { all.flatMap(\.tracks) }

    /// True when `id` can be picked for a single race: any cup's circuit, the hidden Mystery Pantry's too, so a
    /// vote from a phone on an older build that still lists them is honoured.
    public static func isPickable(_ id: RaceTrackID) -> Bool {
        everyCup.contains { $0.tracks.contains(id) }
    }

    // MARK: Previews

    /// A small preview of a circuit for the setup cards: its name, symbol, difficulty, road colour and centreline
    /// squeezed into the unit square.
    public struct Preview: Sendable, Equatable {
        public let id: RaceTrackID
        public let name: String
        public let symbol: String
        public let difficultyLabel: String
        public let road: RaceRGB
        public let ground: RaceRGB
        /// About `samples` points of the closed centreline, scaled into 0...1 (aspect kept, centred), start line
        /// first.
        public let outline: [Vec2]
    }

    /// Previews of every pickable circuit, built once (the generated ones take a few milliseconds each), so the
    /// setup screen never rebuilds a circuit while it redraws.
    public static let previews: [RaceTrackID: Preview] = Dictionary(
        pickableTracks.map { ($0, makePreview($0)) }, uniquingKeysWith: { a, _ in a })

    /// The preview of `id` (built on the spot for a circuit that isn't in any cup).
    public static func preview(_ id: RaceTrackID) -> Preview {
        previews[id] ?? makePreview(id)
    }

    static func makePreview(_ id: RaceTrackID, samples: Int = 72) -> Preview {
        let circuit = RaceCircuit.local(id)
        let points = circuit.points
        var outline: [Vec2] = []
        if points.count >= 3 {
            let stride = max(1, points.count / max(samples, 3))
            let picked = Swift.stride(from: 0, to: points.count, by: stride).map { points[$0] }
            let xs = picked.map(\.x), ys = picked.map(\.y)
            let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
            let span = max(maxX - minX, maxY - minY, 1)
            let offset = Vec2((span - (maxX - minX)) / 2, (span - (maxY - minY)) / 2)
            outline = picked.map { p in
                let q = (Vec2(p.x - minX, p.y - minY) + offset) * (1 / span)
                return Vec2((q.x * 1000).rounded() / 1000, (q.y * 1000).rounded() / 1000)
            }
        }
        return Preview(id: id, name: circuit.name, symbol: circuit.symbol, difficultyLabel: circuit.difficultyLabel,
                       road: circuit.theme.road, ground: circuit.theme.ground, outline: outline)
    }
}

/// How the match is played: one race, or a four-race cup.
public enum RaceMode: Codable, Sendable, Hashable {
    case single
    case cup(Int)

    public var cupID: Int? {
        if case let .cup(id) = self { return id }
        return nil
    }
}

/// What a player votes for before the first race. Sent as a short string ("r", "c2", "t5", "t-2025") so the votes
/// in the public view stay tiny.
public enum RaceChoice: Sendable, Hashable, Codable, CustomStringConvertible {
    /// A single race on a random circuit (a classic or a brand-new generated one).
    case random
    /// A single race on this circuit.
    case track(RaceTrackID)
    /// The four-race cup with this id.
    case cup(Int)

    public var isCup: Bool {
        if case .cup = self { return true }
        return false
    }

    /// The wire form.
    public var code: String {
        switch self {
        case .random: return "r"
        case let .track(id): return "t\(id.wireValue)"
        case let .cup(id): return "c\(id)"
        }
    }

    /// Parses the wire form (nil when it is not one).
    public init?(code: String) {
        guard let first = code.first else { return nil }
        let rest = code.dropFirst()
        switch first {
        case "r" where rest.isEmpty: self = .random
        case "t": guard let v = Int(rest) else { return nil }; self = .track(RaceTrackID(wireValue: v))
        case "c": guard let v = Int(rest) else { return nil }; self = .cup(v)
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let code = try c.decode(String.self)
        // An unknown choice (a newer phone's) reads as "random", so it never breaks a view.
        self = RaceChoice(code: code) ?? .random
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(code)
    }

    public var description: String { code }

    /// True when the choice names something that exists.
    public var isValid: Bool {
        switch self {
        case .random: return true
        case let .track(id): return RaceCups.isPickable(id)
        case let .cup(id): return RaceCups.cup(id) != nil
        }
    }

    /// Sort key so ties are broken in a fixed order before the random draw (deterministic replays).
    var sortKey: String { code }
}
