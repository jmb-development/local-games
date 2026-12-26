import Foundation
import GameCore

/// Things to hold and use. Everyone can see what everyone holds.
public enum Item: String, Codable, Sendable, Hashable, CaseIterable {
    case doubleDice = "d", cup = "c", trap = "t", swap = "s", mitt = "m", butter = "b"

    public var title: String {
        switch self {
        case .doubleDice: return "Double dice"
        case .cup: return "Measuring cup"
        case .trap: return "Jam trap"
        case .swap: return "Swap"
        case .mitt: return "Oven mitt"
        case .butter: return "Butterfingers"
        }
    }

    /// What it does, in a few words.
    public var blurb: String {
        switch self {
        case .doubleDice: return "Roll two dice"
        case .cup: return "Pick how far you go"
        case .trap: return "Lose a rival \(PartyBoard.trapCrumbs) crumbs"
        case .swap: return "Trade places"
        case .mitt: return "Blocks one theft or trap"
        case .butter: return "A rival rolls \(PartyBoard.butterSides) at most"
        }
    }

    /// Crumbs at the shop.
    public var price: Int {
        switch self {
        case .doubleDice, .mitt, .trap: return 5
        case .cup, .swap: return 8
        case .butter: return 4
        }
    }

    /// Whether it is played on a rival.
    public var needsRival: Bool { self == .swap || self == .butter }
}

extension PartyBoard {
    /// Why `player` can't use `item` now, or nil when they can.
    static func refusal(_ state: State, _ item: Item, by player: PlayerID, on rival: PlayerID?, number: Int?) -> GameError? {
        guard state.racer(player).items.contains(item) else { return GameError("You don't have that item") }
        if item.needsRival {
            guard let rival, rival != player, state.active.contains(rival) else { return GameError("Pick another player") }
            if item == .butter, state.racer(rival).buttered { return GameError("Their fingers are buttered already") }
        }
        if item == .mitt { return GameError("The mitt works by itself") }
        if item == .butter {
            return state.phase.isBoard && state.phase != .finale ? nil : GameError("Wait for the board")
        }
        guard state.phase == .roll, state.turn == player else {
            return state.turn == player ? GameError("Use items before you roll") : .notYourTurn
        }
        guard !state.usedItem else { return GameError("One item a turn") }
        if item == .cup {
            guard let number, (1...dieSides).contains(number) else { return GameError("Pick 1 to \(dieSides)") }
        }
        if item == .trap, let why = trapRefusal(state, at: state.racer(player).space) { return why }
        return nil
    }

    /// Whether a trap can be laid at `space`: not on the start, and one to a space.
    static func trapRefusal(_ state: State, at space: Int) -> GameError? {
        if state.map[space].kind == .start { return GameError("Not on the start") }
        return state.traps.contains { $0.space == space } ? GameError("There's a trap here already") : nil
    }

    static func use(_ item: Item, by player: PlayerID, on rival: PlayerID?, number: Int?, _ state: inout State) throws -> [GameEffect] {
        if let refusal = refusal(state, item, by: player, on: rival, number: number) { throw refusal }
        spendItem(item, of: player, &state)
        switch item {
        case .butter:
            state.racers[rival!]?.buttered = true
            // Whatever is showing carries on; the note is the only sign.
            if state.phase != .event, state.phase != .rush {
                post(&state, .butter, by: player, other: rival, "{A} buttered {b's} fingers", tone: .bad, item: item)
            }
            return [.haptic(.warning, players: [rival!])]
        case .doubleDice:
            state.usedItem = true
            state.diceCount = 2
            state.deadline = state.clock + rollTimeout
            return []
        case .cup:
            state.usedItem = true
            state.racers[player]?.buttered = false
            return roll(&state, exactly: number)
        case .trap:
            state.usedItem = true
            let space = state.racer(player).space
            state.traps.append(Trap(space: space, owner: player))
            post(&state, .trapSet, by: player, "{A} left a jam trap", lines: [NoteLine("Watch out for it")], item: item, space: space)
            show(&state, for: eventShow, then: .roll)
            return []
        case .swap:
            state.usedItem = true
            swapPlaces(&state, player, rival!)
            post(&state, .swap, by: player, other: rival, "{A} swapped places with {b}", item: item)
            show(&state, for: eventShow + 0.6, then: .roll)
            return [.haptic(.warning, players: [rival!])]
        case .mitt:
            return []
        }
    }

    static func spendItem(_ item: Item, of player: PlayerID, _ state: inout State) {
        guard let i = state.racers[player]?.items.firstIndex(of: item) else { return }
        state.racers[player]?.items.remove(at: i)
        state.racers[player]?.itemsUsed += 1
    }

    static func swapPlaces(_ state: inout State, _ a: PlayerID, _ b: PlayerID) {
        let (pa, pb) = (state.racer(a).space, state.racer(b).space)
        state.racers[a]?.space = pb
        state.racers[b]?.space = pa
    }

    /// Uses up `player`'s oven mitt, if they hold one.
    static func mittSaves(_ player: PlayerID, _ state: inout State) -> Bool {
        guard state.racer(player).items.contains(.mitt) else { return false }
        spendItem(.mitt, of: player, &state)
        return true
    }

    // MARK: - Finding items

    /// A free item. Whoever is in the back half of the table draws from the stronger half of the pantry.
    static func drawItem(for player: PlayerID, _ state: inout State) -> Item {
        let order = ranking(state)
        let place = order.firstIndex(of: player) ?? 0
        let behind = place * 2 >= order.count && order.count > 1 && standing(state, player) != standing(state, order[0])
        let pool: [Item] = behind ? [.cup, .cup, .swap, .doubleDice, .doubleDice, .mitt]
            : [.doubleDice, .trap, .trap, .butter, .butter, .mitt]
        return state.rng.element(of: pool) ?? .doubleDice
    }

    /// Gives `player` a free item, or crumbs when their hands are full. Returns the item, or nil for crumbs.
    static func giveItem(_ player: PlayerID, _ state: inout State) -> Item? {
        guard state.racer(player).items.count < maxItems else {
            state.racers[player]?.crumbs += fullHandsCrumbs
            return nil
        }
        let item = drawItem(for: player, &state)
        state.racers[player]?.items.append(item)
        return item
    }

    /// Players from first to last: spoons, then crumbs, then turn order.
    static func ranking(_ state: State) -> [PlayerID] {
        state.active.enumerated().sorted { a, b in
            let (sa, sb) = (standing(state, a.element), standing(state, b.element))
            return sa == sb ? a.offset < b.offset : sa > sb
        }.map(\.element)
    }

    /// What players are ranked by, as one number.
    static func standing(_ state: State, _ player: PlayerID) -> Int {
        let r = state.racer(player)
        return r.spoons * 10_000 + r.crumbs
    }
}
