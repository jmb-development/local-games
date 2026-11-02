import Foundation
import GameCore

/// Shopping List: a list of five kitchen items shows for `showFor` seconds. Then a 3 × 3 shelf of nine items
/// appears (the five plus four decoys); tap every item that was on the list. Two wrong picks and you're done.
/// Score: items found minus wrong picks, then speed of finishing the whole list.
public struct ShoppingList: Minigame {
    static let kind = MinigameKind.shoppingList
    public static let showFor = 4.0
    public static let pickWindow = 10.0
    public static let listSize = 5
    public static let gridSize = 9
    public static let maxWrong = 2

    /// The item pool: (name, SF Symbol).
    public static let items: [(name: String, symbol: String)] = [
        ("Teacup", "cup.and.saucer.fill"), ("Cutlery", "fork.knife"), ("Carrot", "carrot.fill"),
        ("Fish", "fish.fill"), ("Cake", "birthday.cake.fill"), ("Mug", "mug.fill"),
        ("Takeout", "takeoutbag.and.cup.and.straw.fill"), ("Frying pan", "frying.pan.fill"),
        ("Fridge", "refrigerator.fill"), ("Lettuce", "leaf.fill"), ("Popcorn", "popcorn.fill"),
        ("Oven", "oven.fill"),
    ]

    /// Item indices on the list.
    public var list: [Int]
    /// Item index in each of the nine shelf cells.
    public var grid: [Int]
    public var order: [PlayerID]
    public var picks: [PlayerID: [Int]] = [:]
    public var found: [PlayerID: Int] = [:]
    public var wrong: [PlayerID: Int] = [:]
    /// When a player finished (all found or out of tries), in seconds since the shelf appeared.
    public var doneAt: [PlayerID: Double] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        let all = rng.shuffled(Array(Self.items.indices))
        list = Array(all.prefix(Self.listSize))
        grid = rng.shuffled(Array(all.prefix(Self.gridSize)))
    }

    var duration: TimeInterval { Self.showFor + Self.pickWindow }

    func isDone(_ p: PlayerID) -> Bool { doneAt[p] != nil }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .answer(cell, t) = input else { throw GameError("Tap the items on the list") }
        guard (0..<Self.gridSize).contains(cell) else { throw GameError("Tap one of the items") }
        guard !isDone(player) else { throw GameError("You're done with this list") }
        guard !(picks[player] ?? []).contains(cell) else { throw GameError("You already picked that") }
        guard elapsed >= Self.showFor - 0.5 else { throw GameError("Memorize the list first!") }
        let shelfTime = MiniMath.hundredths(max(0, t - Self.showFor))
        picks[player, default: []].append(cell)
        if list.contains(grid[cell]) {
            found[player, default: 0] += 1
        } else {
            wrong[player, default: 0] += 1
        }
        if (found[player] ?? 0) >= Self.listSize || (wrong[player] ?? 0) >= Self.maxWrong {
            doneAt[player] = shelfTime
        }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        picks[player] = nil
        found[player] = nil
        wrong[player] = nil
        doneAt[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { !order.isEmpty && order.allSatisfy { isDone($0) } }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let f = found[id] ?? 0, w = wrong[id] ?? 0
            var score = Double(f * 100 - w * 60)
            var detail = w == 0 ? "\(f) of \(Self.listSize) found" : "\(f) found, \(w) wrong"
            if f >= Self.listSize, let t = doneAt[id] {
                score += max(0, 30 - t)
                detail = w == 0 ? "All \(f) in \(MiniMath.seconds(t))" : "All \(f) (\(w) wrong) in \(MiniMath.seconds(t))"
            }
            out[id] = MiniOutcome(score: MiniMath.hundredths(score), detail: detail, failed: score <= 0)
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var list: [Int]
        public var grid: [Int]
        public var players: [PlayerID]
        /// Items found by each of `players`.
        public var found: [Int]
        /// Players who are finished (whole list found, or out of tries).
        public var done: [PlayerID]?
        enum CodingKeys: String, CodingKey { case list = "l", grid = "g", players = "p", found = "f", done = "d" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .shoppingList(View(list: list, grid: grid, players: order, found: order.map { found[$0] ?? 0 },
                           done: order.filter { isDone($0) }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: picks[player] ?? [], value: Double(found[player] ?? 0), done: isDone(player))
    }
}
