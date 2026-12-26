import Foundation
import GameCore

extension Item {
    /// In a sentence: "a jam trap".
    var phrase: String {
        switch self {
        case .doubleDice: return "double dice"
        case .cup: return "a measuring cup"
        case .trap: return "a jam trap"
        case .swap: return "a swap"
        case .mitt: return "an oven mitt"
        case .butter: return "Butterfingers"
        }
    }
}

extension PartyBoard {
    // MARK: - Landing

    /// The piece has stopped: the space does its thing.
    static func land(_ state: inout State) -> [GameEffect] {
        guard let me = state.turn else { return endTurn(&state) }
        let at = state.racer(me).space
        let space = state.map[at]
        let times = state.isRush ? 2 : 1
        if state.racer(me).side == nil { state.racers[me]?.side = space.kind.side }
        if space.kind.side == .red { state.racers[me]?.badLandings += 1 }
        switch space.kind {
        case .start:
            return endTurn(&state)   // paid on arrival
        case .crumbs:
            let won = cookieCrumbs * times
            state.racers[me]?.crumbs += won
            post(&state, .crumbs, by: me, "{A} found \(won) crumbs", tone: .good, crumbs: won)
            show(&state, for: eventShow, then: .endTurn)
            return []
        case .spill:
            let lost = min(spillCrumbs * times, state.racer(me).crumbs)
            state.racers[me]?.crumbs -= lost
            post(&state, .spill, by: me, lost > 0 ? "{A} lost \(lost) crumbs in the jam" : "{A} had no crumbs to lose", tone: .bad, crumbs: -lost)
            show(&state, for: eventShow, then: .endTurn)
            return []
        case .bag:
            let item = giveItem(me, &state)
            post(&state, .bag, by: me, item.map { "{A} found \($0.phrase)" } ?? "Full hands: {a} took \(fullHandsCrumbs) crumbs",
                 lines: item.map { [NoteLine($0.blurb)] } ?? [], tone: .good, crumbs: item == nil ? fullHandsCrumbs : nil, item: item)
            show(&state, for: eventShow + 0.4, then: .endTurn)
            return []
        case .fortune:
            fortune(&state, me)
            return []
        case .trick:
            return setTrick(&state, me)
        case .duel:
            let rivals = state.active.filter { $0 != me }
            if rivals.count == 1 { return duel(&state, me, rivals[0]) }
            return put(&state, .duel, rivals.map { Ask.Option(player: $0) })
        }
    }

    /// The rival's trap `player` would step on at `space`.
    static func trap(at space: Int, for player: PlayerID, _ state: State) -> Int? {
        state.traps.firstIndex { $0.space == space && $0.owner != player && state.active.contains($0.owner) }
    }

    /// `me` stepped on a trap, passing or landing; the walk goes on after.
    static func springTrap(_ state: inout State, _ me: PlayerID) -> [GameEffect] {
        guard let index = trap(at: state.racer(me).space, for: me, state) else { return carryOn(&state) }
        let trap = state.traps.remove(at: index)
        if mittSaves(me, &state) {
            post(&state, .blocked, by: me, other: trap.owner, "{A} blocked {b's} jam trap", lines: [NoteLine("The oven mitt took it")],
                 tone: .good, item: .mitt, space: trap.space)
        } else {
            let lost = take(trapCrumbs, from: me, to: trap.owner, &state)
            state.racers[me]?.badLandings += 1
            state.racers[trap.owner]?.stolen += lost
            post(&state, .trap, by: me, other: trap.owner, "{A} stepped in {b's} jam trap",
                 lines: [NoteLine("{B} got \(lost) crumbs", other: trap.owner)], tone: .bad, crumbs: -lost, item: .trap, space: trap.space)
        }
        show(&state, for: momentShow, then: .walk)
        return [.haptic(.heavy, players: [me, trap.owner])]
    }

    /// Moves up to `amount` crumbs and returns how many there were.
    @discardableResult
    static func take(_ amount: Int, from: PlayerID, to: PlayerID, _ state: inout State) -> Int {
        let taken = min(amount, state.racer(from).crumbs)
        state.racers[from]?.crumbs -= taken
        state.racers[to]?.crumbs += taken
        return taken
    }

    // MARK: - Golden spoons

    static func buySpoon(_ state: inout State, _ me: PlayerID) -> [GameEffect] {
        let at = state.racer(me).space
        pay(spoonPrice, by: me, &state)
        state.racers[me]?.spoons += 1
        if let i = state.spoons.firstIndex(where: { state.map.spoonStops[$0].space == at }) { moveSpoon(i, &state) }
        post(&state, .spoon, by: me, "{A} got a golden spoon!", lines: [NoteLine(state.map.hidesSpoons ? "The next one is under another pot" : "The next one is somewhere else")], tone: .spoon,
             crumbs: -spoonPrice, space: at)
        show(&state, for: spoonShow, then: .walk)
        return [.haptic(.success, players: [me])]
    }

    /// Stands spoon `i` at a place where none is or just was.
    static func moveSpoon(_ i: Int, _ state: inout State) {
        let free = state.map.spoonStops.indices.filter { !state.spoons.contains($0) }
        if let place = state.rng.element(of: free) { state.spoons[i] = place }
        hidePots(&state, but: i)
    }

    /// Every pot goes back down, except over a spoon already found that isn't spoon `moved`.
    static func hidePots(_ state: inout State, but moved: Int?) {
        let found = state.spoons.indices.filter { $0 != moved && state.lifted.contains(state.spoons[$0]) }.map { state.spoons[$0] }
        state.lifted = found
    }

    /// `me` lifts the pot they are passing. A golden spoon under it stands there for anyone from now on.
    static func liftPot(_ state: inout State, _ me: PlayerID) -> [GameEffect] {
        let at = state.racer(me).space
        guard let pot = state.potsDown?.first(where: { state.map.spoonStops[$0].space == at }) else { return carryOn(&state) }
        state.lifted.append(pot)
        if state.spoons.contains(pot) {
            // Next, whether they can pay for it.
            state.meets.insert(.spoon, at: 0)
            let short = spoonPrice - state.racer(me).crumbs
            post(&state, .pot, by: me, "{A} found the golden spoon!", lines: short > 0 ? [NoteLine("{A} needed \(short) more \(short == 1 ? "crumb" : "crumbs") to buy it")] : [], tone: .spoon, space: at)
            show(&state, for: momentShow, then: .walk)
            return [.haptic(.success, players: [])]
        }
        let left = state.potsDown?.count ?? 0
        post(&state, .pot, by: me, "{A} looked under a pot: \(["a worm", "a snail", "nothing"][pot % 3])", lines: [NoteLine("\(left) \(left == 1 ? "pot" : "pots") left to look under")], space: at)
        show(&state, for: eventShow, then: .walk)
        return [.haptic(.light, players: [me])]
    }

    // MARK: - The thief

    static func stealCrumbs(_ state: inout State, _ me: PlayerID, from rival: PlayerID) -> [GameEffect] {
        pay(theftFee, by: me, &state)
        if mittSaves(rival, &state) { return blockTheft(&state, me, rival) }
        let taken = take(state.rng.int(in: theftTake), from: rival, to: me, &state)
        state.racers[me]?.stolen += taken
        post(&state, .theft, by: me, other: rival, "The \(state.map.words.thief) stole \(taken) crumbs from {b}", lines: [NoteLine("{A} paid it \(theftFee)")],
             tone: .good, crumbs: taken)
        show(&state, for: momentShow, then: .walk)
        return [.haptic(.heavy, players: [rival])]
    }

    static func stealSpoon(_ state: inout State, _ me: PlayerID, from rival: PlayerID) -> [GameEffect] {
        guard state.racer(rival).spoons > 0 else { return carryOn(&state) }
        pay(spoonTheftFee, by: me, &state)
        if mittSaves(rival, &state) { return blockTheft(&state, me, rival) }
        state.racers[rival]?.spoons -= 1
        state.racers[me]?.spoons += 1
        post(&state, .spoonTheft, by: me, other: rival, "The \(state.map.words.thief) stole {b's} golden spoon!", lines: [NoteLine("{A} got it")], tone: .spoon)
        show(&state, for: spoonShow, then: .walk)
        return [.haptic(.heavy, players: [rival]), .haptic(.success, players: [me])]
    }

    static func blockTheft(_ state: inout State, _ me: PlayerID, _ rival: PlayerID) -> [GameEffect] {
        post(&state, .blocked, by: rival, other: me, "{A} caught the \(state.map.words.thief)", lines: [NoteLine("The oven mitt stopped it")], tone: .good, item: .mitt)
        show(&state, for: momentShow, then: .walk)
        return [.haptic(.heavy, players: [me, rival])]
    }

    // MARK: - Duels

    /// Salt and pepper: both roll (again on a tie); the higher roll takes up to `duelStake` of the other's crumbs.
    static func duel(_ state: inout State, _ me: PlayerID, _ rival: PlayerID) -> [GameEffect] {
        var mine = 0, theirs = 0
        while mine == theirs {
            mine = state.rng.int(in: 1...dieSides)
            theirs = state.rng.int(in: 1...dieSides)
        }
        let (winner, loser) = mine > theirs ? (me, rival) : (rival, me)
        let taken = take(duelStake, from: loser, to: winner, &state)
        state.racers[winner]?.duelsWon += 1
        post(&state, .duel, by: me, other: rival, "{A} rolled \(mine), {b} rolled \(theirs)",
             lines: [winner == me ? NoteLine("{A} won \(taken) crumbs") : NoteLine("{B} won \(taken) crumbs", other: rival)],
             tone: winner == me ? .good : .bad, crumbs: winner == me ? taken : -taken, dice: [mine, theirs])
        show(&state, for: momentShow + 0.4, then: .endTurn)
        return [.haptic(.medium, players: [me, rival])]
    }

    // MARK: - Fortune cookies

    public enum Fortune: CaseIterable, Sendable { case jackpot, crumble, item, leaderPays, butter }

    static func fortune(_ state: inout State, _ me: PlayerID) {
        let roll = state.rng.int(in: 1...20)
        let pick: Fortune = roll <= 5 ? .jackpot : roll <= 8 ? .crumble : roll <= 13 ? .item : roll <= 17 ? .leaderPays : .butter
        apply(pick, to: me, &state)
        show(&state, for: eventShow + 1, then: .endTurn)
    }

    static func apply(_ fortune: Fortune, to me: PlayerID, _ state: inout State) {
        func say(_ title: String, _ line: NoteLine, tone: Tone, crumbs: Int? = nil, item: Item? = nil, other: PlayerID? = nil) {
            post(&state, .fortune, by: me, other: other, title, lines: [line], tone: tone, crumbs: crumbs, item: item)
        }
        switch fortune {
        case .jackpot:
            state.racers[me]?.crumbs += 8
            say("Crumbs everywhere", NoteLine("{A} picked up 8"), tone: .good, crumbs: 8)
        case .crumble:
            let lost = min(5, state.racer(me).crumbs)
            state.racers[me]?.crumbs -= lost
            say("It crumbled", NoteLine("{A} dropped \(lost) crumbs"), tone: .bad, crumbs: -lost)
        case .item:
            if let item = giveItem(me, &state) {
                say("A surprise inside", NoteLine("{A} got \(item.phrase)"), tone: .good, item: item)
            } else {
                say("A surprise inside", NoteLine("Full hands: {a} took \(fullHandsCrumbs) crumbs"), tone: .good, crumbs: fullHandsCrumbs)
            }
        case .leaderPays:
            let order = ranking(state)
            guard let first = order.first, let last = order.last, first != last else { return }
            let moved = take(8, from: first, to: last, &state)
            say("Share the snacks", NoteLine("First place gave \(moved) crumbs to {b}", other: last), tone: .neutral, other: last)
        case .butter:
            for id in state.active where id != me { state.racers[id]?.buttered = true }
            say("Butter on the handle", NoteLine("Everyone else rolls \(butterSides) at most"), tone: .good)
        }
    }

    // MARK: - The map's trick

    static func setTrick(_ state: inout State, _ me: PlayerID) -> [GameEffect] {
        let already = state.trickIn != nil
        if !already { state.trickIn = 1 }
        let words = state.map.words
        post(&state, .trickSet, by: me, already ? words.trickAlready : words.trickSet, lines: [NoteLine(already ? words.trickNow : words.trickWarning)], tone: .bad)
        show(&state, for: eventShow + 0.6, then: .endTurn)
        return already ? [] : [.haptic(.warning, players: [])]
    }

    /// The trick goes off between turns.
    static func trickGoesOff(_ state: inout State) -> [GameEffect] {
        state.trickIn = nil
        let map = state.map, swept = clearRisky(&state, to: map.trick.to)
        state.traps.removeAll { map[$0.space].isRisky }
        post(&state, .trick, by: swept.first, map.words.trick, lines: [NoteLine(swept.isEmpty ? map.words.missed : map.words.caught)],
             tone: swept.isEmpty ? .neutral : .bad, swept: swept)
        show(&state, for: momentShow, then: .nextTurn)
        return [.haptic(swept.isEmpty ? .light : .heavy, players: [])]
    }

    /// Everyone on the map's risky part goes to `to`; who they were.
    static func clearRisky(_ state: inout State, to: Int) -> [PlayerID] {
        let map = state.map, caught = state.active.filter { map[state.racer($0).space].isRisky }
        for id in caught { state.racers[id]?.space = to }
        return caught
    }

    /// The map's gate opens or shuts between rounds. Nil when it stays as it was.
    static func turnGate(_ state: inout State) -> [GameEffect]? {
        guard let gate = state.map.gate, state.round > 1 else { return nil }
        let shut = state.map.isShut(round: state.round)
        guard shut != state.map.isShut(round: state.round - 1) else { return nil }
        let out = shut ? clearRisky(&state, to: gate.out) : []
        post(&state, .gate, by: out.first, shut ? gate.shuts : gate.opens,
             lines: [NoteLine(shut ? gate.closed : gate.open)] + (out.isEmpty ? [] : [NoteLine(gate.letOut)]), swept: out)
        show(&state, for: momentShow, then: .nextTurn)
        return [.haptic(.light, players: [])]
    }

    // MARK: - The rush

    /// The last rounds: a second spoon, and a hand for whoever is last.
    static func startRush(_ state: inout State) {
        let free = state.map.spoonStops.indices.filter { !state.spoons.contains($0) }
        if let place = state.rng.element(of: free) {
            state.spoons.append(place)
            hidePots(&state, but: state.spoons.count - 1)
        }
        let last = ranking(state).last
        var gotCup = false
        if let last {
            state.racers[last]?.crumbs += rushGift
            gotCup = state.racer(last).items.count < maxItems
            if gotCup { state.racers[last]?.items.append(.cup) }
        }
        state.turn = nil
        let left = state.totalRounds - state.round + 1
        let spoons = !state.map.hidesSpoons ? "Two golden spoons are out" : state.lifted.isEmpty ? "Two golden spoons are hiding" : "A second golden spoon is hiding"
        post(&state, .rush, by: last, "Last \(left) rounds!",
             lines: [NoteLine(spoons), NoteLine("Cookies and spills count double"),
                     NoteLine("{A} got \(rushGift) crumbs\(gotCup ? " and a measuring cup" : "")")], tone: .spoon, crumbs: rushGift, item: gotCup ? .cup : nil)
        setPhase(&state, .rush, for: rushShow)
    }
}

public extension BoardMap.Kind {
    /// The colour of the space, which sets the minigame's teams.
    var side: PartyBoard.Side {
        switch self {
        case .start, .crumbs, .bag, .fortune: return .blue
        case .spill, .duel, .trick: return .red
        }
    }
}
