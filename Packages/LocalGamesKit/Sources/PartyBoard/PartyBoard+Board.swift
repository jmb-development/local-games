import Foundation
import GameCore

/// A recipe ingredient. Each one has two spaces on the board (Cheese is on the placemat lane only once more).
public enum Ingredient: Int, Codable, Sendable, Hashable, CaseIterable {
    case carrot, herbs, honey, fish, cheese, egg

    public var title: String {
        switch self {
        case .carrot: return "Carrot"
        case .herbs: return "Herbs"
        case .honey: return "Honey"
        case .fish: return "Fish"
        case .cheese: return "Cheese"
        case .egg: return "Egg"
        }
    }

    public var symbol: String {
        switch self {
        case .carrot: return "carrot.fill"
        case .herbs: return "leaf.fill"
        case .honey: return "drop.fill"
        case .fish: return "fish.fill"
        case .cheese: return "triangle.fill"
        case .egg: return "oval.portrait.fill"
        }
    }

    /// `PlayerPalette` index used to tint the ingredient.
    public var paletteIndex: Int {
        switch self {
        case .carrot: return 5
        case .herbs: return 2
        case .honey: return 3
        case .fish: return 1
        case .cheese: return 3
        case .egg: return 7
        }
    }
}

public enum SpaceKind: String, Codable, Sendable, Hashable, CaseIterable {
    case start, crumbs, spill, sugarCube, sugarBowl, ingredient, fortune, lazySusan, duel, toaster, tipJar

    public var title: String {
        switch self {
        case .start: return "Napkin Start"
        case .crumbs: return "Crumb Pile"
        case .spill: return "Spill"
        case .sugarCube: return "Sugar Cube"
        case .sugarBowl: return "Sugar Bowl"
        case .ingredient: return "Ingredient"
        case .fortune: return "Fortune Cookie"
        case .lazySusan: return "Lazy Susan"
        case .duel: return "Salt & Pepper Standoff"
        case .toaster: return "Toaster"
        case .tipJar: return "Tip Jar"
        }
    }

    public var symbol: String {
        switch self {
        case .start: return "flag.fill"
        case .crumbs: return "circle.grid.2x2.fill"
        case .spill: return "drop.triangle.fill"
        case .sugarCube: return "cube.fill"
        case .sugarBowl: return "sparkles"
        case .ingredient: return "basket.fill"
        case .fortune: return "questionmark.circle.fill"
        case .lazySusan: return "arrow.triangle.2.circlepath"
        case .duel: return "figure.fencing"
        case .toaster: return "flame.fill"
        case .tipJar: return "cup.and.saucer.fill"
        }
    }
}

/// One board space. Coordinates are in a portrait unit box: x 0…1, y 0…`Board.aspect`.
public struct Space: Sendable, Hashable, Identifiable {
    public var id: Int
    public var kind: SpaceKind
    public var ingredient: Ingredient?
    /// Where you can go from here (two entries = a fork).
    public var next: [Int]
    public var x: Double
    public var y: Double
    /// Toaster: where it launches you.
    public var launchTo: Int?
}

/// The table. A loop of 26 spaces around the edge (0 is the Napkin start), the Cutlery Bridge across the middle
/// (26–28, from the fork at 6 back onto the loop at 13) and the Sugar Bowl shortcut (29, from the fork at 18 to
/// the start). Static: never sent over the network.
public enum Board {
    /// Height of the board box when its width is 1.
    public static let aspect = 1.4
    public static let loopCount = 26
    public static let startSpace = 0
    public static let bridgeFork = 6
    public static let bridgeEntry = 26
    public static let bridgeExit = 13
    public static let sugarFork = 18
    public static let sugarBowlSpace = 29
    public static let toasterSpace = 15
    /// Crumbs for taking the Sugar Bowl shortcut.
    public static let sugarToll = 3

    /// Kinds of the loop spaces 0…25.
    private static let loop: [(SpaceKind, Ingredient?)] = [
        (.start, nil), (.crumbs, nil), (.ingredient, .carrot), (.fortune, nil), (.ingredient, .herbs),
        (.ingredient, .cheese), (.crumbs, nil), (.ingredient, .honey), (.spill, nil), (.ingredient, .fish),
        (.duel, nil), (.crumbs, nil), (.ingredient, .cheese), (.fortune, nil), (.ingredient, .egg),
        (.toaster, nil), (.spill, nil), (.ingredient, .carrot), (.crumbs, nil), (.ingredient, .honey),
        (.lazySusan, nil), (.ingredient, .fish), (.fortune, nil), (.ingredient, .herbs), (.tipJar, nil),
        (.ingredient, .egg),
    ]

    public static let spaces: [Space] = build()

    public static func space(_ id: Int) -> Space { spaces[min(max(id, 0), spaces.count - 1)] }

    /// Where the toaster sends you.
    public static let toasterTarget = 22

    private static func build() -> [Space] {
        var out: [Space] = []
        for (i, entry) in loop.enumerated() {
            let p = loopPoint(Double(i) / Double(loopCount))
            var next = [(i + 1) % loopCount]
            if i == bridgeFork { next.append(bridgeEntry) }
            if i == sugarFork { next.append(sugarBowlSpace) }
            out.append(Space(id: i, kind: entry.0, ingredient: entry.1, next: next, x: p.x, y: p.y,
                             launchTo: entry.0 == .toaster ? toasterTarget : nil))
        }
        // Cutlery Bridge: three spaces on the straight line from the fork to the exit.
        let a = out[bridgeFork], b = out[bridgeExit]
        let bridgeKinds: [SpaceKind] = [.duel, .sugarCube, .spill]
        for (k, kind) in bridgeKinds.enumerated() {
            let t = Double(k + 1) / Double(bridgeKinds.count + 1)
            let id = bridgeEntry + k
            out.append(Space(id: id, kind: kind, ingredient: nil,
                             next: [k == bridgeKinds.count - 1 ? bridgeExit : id + 1],
                             x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, launchTo: nil))
        }
        // Sugar Bowl: one space inside the corner between the fork and the start.
        let f = out[sugarFork], s = out[startSpace]
        out.append(Space(id: sugarBowlSpace, kind: .sugarBowl, ingredient: nil, next: [startSpace],
                         x: (f.x + s.x) / 2 - 0.02, y: (f.y + s.y) / 2 - 0.06, launchTo: nil))
        return out
    }

    /// A point on the rounded-rectangle loop: fraction 0 is the bottom middle, then clockwise on screen
    /// (left along the bottom, up the left side, across the top, down the right side).
    static func loopPoint(_ fraction: Double) -> (x: Double, y: Double) {
        let left = 0.1, right = 0.9, top = 0.1, bottom = aspect - 0.1
        let w = right - left, h = bottom - top
        // Perimeter walk (corners are cut on the diagonal by `inset` so pieces don't sit in the corner).
        let inset = 0.12
        let points: [(Double, Double)] = [
            (left + w / 2, bottom), (left + inset, bottom), (left, bottom - inset), (left, top + inset),
            (left + inset, top), (right - inset, top), (right, top + inset), (right, bottom - inset),
            (right - inset, bottom), (left + w / 2, bottom),
        ]
        var lengths: [Double] = []
        var total = 0.0
        for i in 0..<(points.count - 1) {
            let d = hypot(points[i + 1].0 - points[i].0, points[i + 1].1 - points[i].1)
            lengths.append(d)
            total += d
        }
        var target = (fraction - fraction.rounded(.down)) * total
        for i in 0..<lengths.count {
            if target <= lengths[i] || i == lengths.count - 1 {
                let t = lengths[i] > 0 ? min(1, target / lengths[i]) : 0
                return (points[i].0 + (points[i + 1].0 - points[i].0) * t,
                        points[i].1 + (points[i + 1].1 - points[i].1) * t)
            }
            target -= lengths[i]
        }
        _ = h
        return points[0]
    }

    /// Spaces of a kind (tests, views).
    public static func spaces(of kind: SpaceKind) -> [Int] { spaces.filter { $0.kind == kind }.map(\.id) }
    public static func spaces(with ingredient: Ingredient) -> [Int] {
        spaces.filter { $0.ingredient == ingredient }.map(\.id)
    }

    /// Toll for stepping from `from` to `to` (only the Sugar Bowl shortcut costs anything).
    public static func toll(from: Int, to: Int) -> Int {
        from == sugarFork && to == sugarBowlSpace ? sugarToll : 0
    }

    /// Short name of a fork option, for buttons.
    public static func optionTitle(from: Int, to: Int) -> String {
        switch (from, to) {
        case (bridgeFork, bridgeEntry): return "Cutlery Bridge"
        case (bridgeFork, _): return "Placemat Lane"
        case (sugarFork, sugarBowlSpace): return "Sugar Bowl (\(sugarToll) crumbs)"
        case (sugarFork, _): return "Long Way Round"
        default: return "Space \(to)"
        }
    }

    /// One line on what the option is like.
    public static func optionHint(from: Int, to: Int) -> String {
        switch (from, to) {
        case (bridgeFork, bridgeEntry): return "Short and risky: a standoff, a sugar cube, a spill"
        case (bridgeFork, _): return "Longer, past Honey, Fish and Cheese"
        case (sugarFork, sugarBowlSpace): return "Straight to the napkin start"
        case (sugarFork, _): return "Past Honey, Fish, Herbs, Egg and the Tip Jar"
        default: return ""
        }
    }

    /// Steps from `from` to `to` along the loop (ignoring shortcuts), for bots.
    static func loopDistance(from: Int, to: Int) -> Int {
        guard from < loopCount, to < loopCount else { return 99 }
        return (to - from + loopCount) % loopCount
    }
}
