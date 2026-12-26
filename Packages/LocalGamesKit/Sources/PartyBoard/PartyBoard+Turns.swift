import Foundation
import GameCore
import AppUI
import RealtimeKit

extension PartyBoard {
    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        initialState(players: players, seed: seed, settings: [mapSetting.id: BoardMap.counter.id])
    }

    public static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        #if DEBUG
        if let staging = DebugScreens.variant.flatMap(Staging.init) { return staged(staging, players: players, seed: seed) }
        #endif
        return freshState(players: players, seed: seed, settings: settings)
    }

    static func freshState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var rng = GameRNG(seed: seed)
        var ids: [PlayerID] = []
        var names: [PlayerID: String] = [:]
        for p in players where !ids.contains(p.id) {
            ids.append(p.id)
            names[p.id] = p.name
        }
        // In Learn the person goes first, on the counter; otherwise the order is drawn, and the map if they want.
        var map = BoardMap.counter.id
        if !GameSetting.isLesson(settings) {
            ids = rng.shuffled(ids)
            map = mapSetting.value(in: settings)
            if !BoardMap.all.contains(where: { $0.id == map }) { map = rng.element(of: BoardMap.all)?.id ?? BoardMap.counter.id }
        }
        var state = State(rng: rng, seats: ids, names: names, active: ids,
                          racers: Dictionary(uniqueKeysWithValues: ids.map { ($0, Racer()) }),
                          mapID: map,
                          totalRounds: lengthSetting.value(in: settings) == "short" ? shortRounds : fullRounds)
        state.spoons = [state.map.hidesSpoons ? state.rng.int(in: 0...(state.map.spoonStops.count - 1)) : 0]
        if ids.count < info.minPlayers {
            finish(&state, reason: .notEnoughPlayers)
            return state
        }
        setPhase(&state, .opening, for: openingSeconds)
        return state
    }

    // MARK: - Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from):
            return try apply(action, from: from, to: &state)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    static func apply(_ action: Action, from player: PlayerID, to state: inout State) throws -> [GameEffect] {
        guard state.seats.contains(player) else { throw GameError.unknownPlayer }
        guard state.phase != .finished else { throw GameError.gameOver }
        guard state.active.contains(player) else { throw GameError("You've left this game") }

        switch action {
        case .roll:
            guard state.turn == player else { throw GameError.notYourTurn }
            guard state.phase == .roll else { throw GameError("Wait a moment") }
            state.racers[player]?.missed = 0
            return roll(&state)

        case let .use(item, rival, number):
            let effects = try use(item, by: player, on: rival, number: number, &state)
            state.racers[player]?.missed = 0
            return effects

        case let .pick(index, seq):
            guard state.turn == player else { throw GameError.notYourTurn }
            // A tap that crossed with the timer, or the second of a double tap, answers a question that is gone.
            guard state.phase == .ask, let ask = state.ask, ask.seq == seq else { return [] }
            if let index {
                guard ask.options.indices.contains(index) else { throw GameError("Pick one of these") }
                guard (ask.options[index].price ?? 0) <= state.racer(player).crumbs else { throw GameError("You don't have enough crumbs") }
            } else if !ask.canSkip {
                throw GameError("Pick one of these")
            }
            state.racers[player]?.missed = 0
            return answer(&state, ask, index.map { ask.options[$0] })

        case let .stick(x, y, seq):
            guard x.isFinite, y.isFinite, abs(x) <= 1.5, abs(y) <= 1.5 else { throw GameError("Bad stick input") }
            // Inputs keep streaming for a moment after a real-time game ends: drop them quietly.
            guard state.phase == .miniPlay, state.mini?.kind.isRealtime == true else { return [] }
            return try miniInput(&state, .stick(Vec2(x, y), seq: seq), from: player)

        case .dash:
            guard state.phase == .miniPlay, state.mini?.kind.isRealtime == true else { return [] }
            return try miniInput(&state, .dash, from: player)

        case let .draw(after):
            state.racers[player]?.missed = 0
            return draw(&state, player, after: after)

        case let .taps(n):
            guard state.phase == .miniPlay else {
                // Just after the buzzer is normal; before GO is not.
                if state.phase == .miniIntro { throw GameError("Wait for GO!") }
                return []
            }
            return try miniInput(&state, .taps(n), from: player)
        }
    }

    // MARK: - Time

    static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.phase != .finished else { return [] }
        let dt = elapsed.isFinite ? min(max(0, elapsed), 1) : 0
        state.clock += dt
        if state.phase == .miniPlay { return tickMinigame(&state, dt: dt) }
        guard state.clock >= state.deadline else { return [] }
        return phaseEnded(&state)
    }

    /// The current phase has run its time: go on (a player who made no choice gets a sensible one).
    static func phaseEnded(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .opening, .rush:
            return beginRound(&state)
        case .roll:
            missedTimer(&state)
            return roll(&state)
        case .rolling:
            return carryOn(&state)
        case .moving:
            return arrive(&state)
        case .ask:
            guard let me = state.turn, let ask = state.ask else { return endTurn(&state) }
            missedTimer(&state)
            return answer(&state, ask, idleAnswer(state, ask, for: me))
        case .duel:
            return settleDuel(&state)
        case .event:
            return afterEvent(&state)
        case .miniIntro:
            startMinigamePlay(&state)
            return []
        case .miniPlay:
            return []
        case .miniResults:
            return nextRound(&state)
        case .finale:
            finish(&state, reason: .completed)
            return []
        case .finished:
            return []
        }
    }

    static func setPhase(_ state: inout State, _ phase: Phase, for seconds: TimeInterval) {
        state.phase = phase
        state.deadline = state.clock + seconds
    }

    static func missedTimer(_ state: inout State) {
        if let me = state.turn { state.racers[me]?.missed += 1 }
    }

    /// How long `player` has for a choice: not long once they have let two in a row go by.
    static func patience(_ state: State, _ player: PlayerID, _ usual: TimeInterval) -> TimeInterval {
        state.racer(player).missed >= 2 ? awayTimeout : usual
    }

    // MARK: - Events

    /// Shows the note for a moment, then goes on.
    static func show(_ state: inout State, for seconds: TimeInterval, then next: Next) {
        state.next = next
        setPhase(&state, .event, for: seconds)
    }

    static func post(_ state: inout State, _ moment: Moment, by player: PlayerID?, other: PlayerID? = nil, _ title: String,
                     lines: [NoteLine] = [], tone: Tone = .neutral, crumbs: Int? = nil, item: Item? = nil,
                     space: Int? = nil, swept: [PlayerID]? = nil) {
        state.noteSeq += 1
        state.note = Note(seq: state.noteSeq, moment: moment, player: player, other: other, title: title, lines: lines,
                          tone: tone, crumbs: crumbs, item: item, space: space, swept: swept)
    }

    static func afterEvent(_ state: inout State) -> [GameEffect] {
        if state.next == .bonus { return nextBonus(&state) }
        guard let me = state.turn else { return nextTurn(&state) }
        switch state.next {
        case .roll:
            setPhase(&state, .roll, for: patience(state, me, rollTimeout))
            return []
        case .walk: return carryOn(&state)
        case .endTurn: return endTurn(&state)
        case .nextTurn, .bonus: return nextTurn(&state)
        }
    }

    // MARK: - Turns

    static func beginRound(_ state: inout State) -> [GameEffect] {
        state.movedThisRound = []
        for id in state.active { state.racers[id]?.side = nil }
        state.turn = nil
        return turnGate(&state) ?? nextTurn(&state)
    }

    /// The next player who hasn't moved this round, or the minigame.
    static func nextTurn(_ state: inout State) -> [GameEffect] {
        state.turn = nil
        state.path = []
        state.ask = nil
        guard let next = state.active.first(where: { !state.movedThisRound.contains($0) }) else {
            return startMinigame(&state)
        }
        state.turn = next
        state.usedItem = false
        state.diceCount = 1
        state.dice = []
        state.stepsLeft = 0
        state.arrived = false
        state.meets = []
        setPhase(&state, .roll, for: patience(state, next, rollTimeout))
        return []
    }

    /// Throws the dice (`exactly`: the measuring cup's number instead), then sets off.
    static func roll(_ state: inout State, exactly number: Int? = nil) -> [GameEffect] {
        guard let me = state.turn else { return [] }
        if let number {
            state.dice = [number]
        } else {
            let sides = state.racer(me).buttered ? butterSides : dieSides
            state.dice = (0..<state.diceCount).map { _ in state.rng.int(in: 1...sides) }
            state.racers[me]?.buttered = false
        }
        state.rollSeq += 1
        state.stepsLeft = state.dice.reduce(0, +)
        state.racers[me]?.moved += state.stepsLeft
        setPhase(&state, .rolling, for: rollShow)
        return [.haptic(.light, players: [me])]
    }

    // MARK: - Walking

    /// Goes on from where the piece stands: meets what is left there, then walks, asks at a fork, or lands.
    static func carryOn(_ state: inout State) -> [GameEffect] {
        guard let me = state.turn else { return endTurn(&state) }
        while let meet = state.meets.first {
            state.meets.removeFirst()
            if meet == .trap {
                return springTrap(&state, me)
            } else if meet == .pot {
                return liftPot(&state, me)
            } else if meet == .start {
                state.racers[me]?.crumbs += startBonus
                post(&state, .start, by: me, "Passed the start", tone: .good, crumbs: startBonus)
            } else if let options = options(at: meet, &state), !options.isEmpty {
                return put(&state, meet == .spoon ? .spoon : meet == .shop ? .shop : .thief, options)
            }
        }
        guard state.stepsLeft > 0 else { return land(&state) }
        let ways = state.map.ways(from: state.racer(me).space, shut: state.isGateShut)
        if ways.count > 1 { return put(&state, .fork, ways.map { Ask.Option(to: $0.to) }) }
        walk(&state, firstStep: nil)
        return []
    }

    /// Hops until the steps run out, a fork, or a space where something stands.
    static func walk(_ state: inout State, firstStep: Int?) {
        guard let me = state.turn else { return }
        let map = state.map, shut = state.isGateShut
        var at = state.racer(me).space
        var path = [at]
        var chosen = firstStep
        while state.stepsLeft > 0 {
            let ways = map.ways(from: at, shut: shut)
            guard let next = chosen ?? (ways.count > 1 ? nil : ways.first?.to) else { break }
            chosen = nil
            at = next
            path.append(at)
            state.stepsLeft -= 1
            if !meets(at: at, state).isEmpty { break }
        }
        state.racers[me]?.space = at
        state.path = path
        state.pathSeq += 1
        state.arrived = true
        setPhase(&state, .moving, for: map.seconds(along: path) + settleTime)
    }

    /// The hops are over.
    static func arrive(_ state: inout State) -> [GameEffect] {
        if state.arrived, let me = state.turn {
            state.arrived = false
            state.meets = meets(at: state.racer(me).space, state)
        }
        return carryOn(&state)
    }

    /// What stands at `space`, in the order it is met.
    static func meets(at space: Int, _ state: State) -> [Meet] {
        let map = state.map
        var out: [Meet] = []
        if let me = state.turn, trap(at: space, for: me, state) != nil { out.append(.trap) }
        if map[space].kind == .start { out.append(.start) }
        if state.potsDown?.contains(where: { map.spoonStops[$0].space == space }) == true { out.append(.pot) }
        if state.spoonsInSight.contains(where: { map.spoonStops[$0].space == space }) { out.append(.spoon) }
        if map.shops.contains(where: { $0.space == space }) { out.append(.shop) }
        if map.thieves.contains(where: { $0.space == space }) { out.append(.thief) }
        return out
    }

    // MARK: - Choices

    /// What the player whose turn it is could pick from here; nil or empty when there is nothing for them.
    static func options(at meet: Meet, _ state: inout State) -> [Ask.Option]? {
        guard let me = state.turn else { return nil }
        let mine = state.racer(me), rivals = state.active.filter { $0 != me }
        switch meet {
        case .trap, .start, .pot:
            return nil
        case .spoon:
            return mine.crumbs >= spoonPrice ? [Ask.Option(price: spoonPrice)] : nil
        case .shop:
            guard mine.items.count < maxItems else { return nil }
            let stock = state.rng.shuffled(Item.allCases.filter { $0.price <= mine.crumbs }).prefix(3)
            return stock.map { Ask.Option(item: $0, price: $0.price) }
        case .thief:
            let spoons = mine.crumbs >= spoonTheftFee ? rivals.filter { state.racer($0).spoons > 0 } : []
            let crumbs = mine.crumbs >= theftFee ? rivals.filter { state.racer($0).crumbs > theftFee } : []
            return spoons.map { Ask.Option(player: $0, spoon: true, price: spoonTheftFee) }
                + crumbs.map { Ask.Option(player: $0, price: theftFee) }
        }
    }

    static func put(_ state: inout State, _ kind: Ask.Kind, _ options: [Ask.Option]) -> [GameEffect] {
        state.askSeq += 1
        state.ask = Ask(seq: state.askSeq, kind: kind, options: options)
        setPhase(&state, .ask, for: state.turn.map { patience(state, $0, askTimeout) } ?? askTimeout)
        return []
    }

    /// The answer of someone who doesn't: the way to the spoon, the spoon, the richest rival, nothing from a shop.
    static func idleAnswer(_ state: State, _ ask: Ask, for me: PlayerID) -> Ask.Option? {
        switch ask.kind {
        case .fork:
            let map = state.map, from = state.racer(me).space
            func far(_ option: Ask.Option) -> Int {
                guard let to = option.to, let exit = map.exit(from: from, to: to) else { return .max }
                let goals = state.spoonsInSight.isEmpty ? state.potsDown ?? [] : state.spoonsInSight
                return goals.compactMap { map.hops(from: from, by: exit, to: map.spoonStops[$0].space, shut: state.isGateShut) }.min() ?? .max
            }
            return ask.options.min { far($0) < far($1) }
        case .spoon: return ask.options.first
        case .shop, .thief: return nil
        case .duel: return ask.options.max { crumbs($0, state) < crumbs($1, state) }
        }
    }

    private static func crumbs(_ option: Ask.Option, _ state: State) -> Int { option.player.map { state.racer($0).crumbs } ?? 0 }

    static func answer(_ state: inout State, _ ask: Ask, _ choice: Ask.Option?) -> [GameEffect] {
        state.ask = nil
        guard let me = state.turn else { return endTurn(&state) }
        guard let choice else { return carryOn(&state) }
        switch ask.kind {
        case .fork:
            walk(&state, firstStep: choice.to)
            return []
        case .spoon:
            return buySpoon(&state, me)
        case .shop:
            guard let item = choice.item else { return carryOn(&state) }
            pay(item.price, by: me, &state)
            state.racers[me]?.items.append(item)
            post(&state, .bought, by: me, "{A} bought \(item.phrase)", tone: .good, crumbs: -item.price, item: item)
            return carryOn(&state)
        case .thief:
            guard let rival = choice.player else { return carryOn(&state) }
            return choice.spoon == true ? stealSpoon(&state, me, from: rival) : stealCrumbs(&state, me, from: rival)
        case .duel:
            guard let rival = choice.player else { return endTurn(&state) }
            return duel(&state, me, rival)
        }
    }

    static func pay(_ price: Int, by player: PlayerID, _ state: inout State) {
        let paid = min(price, state.racer(player).crumbs)
        state.racers[player]?.crumbs -= paid
        state.racers[player]?.spent += paid
    }

    // MARK: - The end of a turn

    static func endTurn(_ state: inout State) -> [GameEffect] {
        if let me = state.turn, !state.movedThisRound.contains(me) { state.movedThisRound.append(me) }
        state.ask = nil
        state.stepsLeft = 0
        state.meets = []
        if let left = state.trickIn {
            guard left > 0 else { return trickGoesOff(&state) }
            state.trickIn = left - 1
        }
        return nextTurn(&state)
    }

    static func nextRound(_ state: inout State) -> [GameEffect] {
        let climbed = state.mini?.kind == .cakeClimb
        state.mini = nil
        state.miniResults = []
        state.teams = nil
        if state.round >= state.totalRounds {
            guard climbed else { return startClimb(&state) }
            state.turn = nil
            state.bonuses = drawBonuses(&state)
            return nextBonus(&state)
        }
        let before = state.isRush
        state.round += 1
        if state.isRush, !before {
            startRush(&state)
            return []
        }
        return beginRound(&state)
    }

    static func name(_ state: State, _ id: PlayerID) -> String { state.names[id] ?? "A player" }

    // MARK: - Leaving

    static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard state.phase != .finished, let index = state.active.firstIndex(of: player) else { return [] }
        state.active.remove(at: index)
        state.miniResults.removeAll { $0.player == player }
        state.traps.removeAll { $0.owner == player }
        state.mini?.update { $0.remove(player) }
        state.teams = state.teams.map { $0.map { $0.filter { $0 != player } } }
        if state.active.count < info.minPlayers {
            finish(&state, reason: .playersLeft)
            return []
        }
        switch state.phase {
        case .duel where state.duel.map { $0.challenger == player || $0.rival == player } == true:
            state.duel = nil
            return endTurn(&state)
        case .roll, .rolling, .moving, .ask, .event:
            if state.turn == player {
                return state.phase == .event && state.next == .nextTurn ? nextTurn(&state) : endTurn(&state)
            }
            // A choice that named them is put again without them.
            if state.phase == .ask, let ask = state.ask, ask.options.contains(where: { $0.player == player }) {
                let left = ask.options.filter { $0.player != player }
                if !left.isEmpty { return put(&state, ask.kind, left) }
                state.ask = nil
                return ask.kind == .duel ? endTurn(&state) : carryOn(&state)
            }
            return []
        case .miniPlay:
            if state.mini?.game.isFinished(elapsed: state.clock - state.miniStart) == true { return endMinigame(&state) }
            return []
        case .duel, .opening, .miniIntro, .miniResults, .rush, .finale, .finished:
            return []
        }
    }
}
