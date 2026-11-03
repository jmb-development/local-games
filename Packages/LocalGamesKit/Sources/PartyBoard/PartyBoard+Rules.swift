import Foundation
import GameCore
import RealtimeKit

extension PartyBoard {
    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        var ids: [PlayerID] = []
        var names: [PlayerID: String] = [:]
        for p in players where !ids.contains(p.id) {
            ids.append(p.id)
            names[p.id] = p.name
        }
        var racers: [PlayerID: Racer] = [:]
        for id in ids {
            var r = Racer()
            r.recipe = drawRecipe(rng: &rng)
            racers[id] = r
        }
        let awards = Array(rng.shuffled(AwardKind.allCases).prefix(awardCount))
        var state = State(rng: rng, seats: ids, names: names, active: ids, racers: racers)
        state.awardPicks = awards
        state.miniBag = state.rng.shuffled(MinigameKind.allCases)
        if ids.count < info.minPlayers {
            finish(&state, reason: .notEnoughPlayers)
            return state
        }
        beginTurn(&state, ids[0])
        return state
    }

    /// A recipe card: three different ingredients. A follow-up card (`after`) keeps at most one ingredient of the
    /// previous card, so it really is a new recipe.
    static func drawRecipe(rng: inout GameRNG, after previous: [Ingredient] = []) -> [Ingredient] {
        guard !previous.isEmpty else { return Array(rng.shuffled(Ingredient.allCases).prefix(recipeSize)) }
        let fresh = rng.shuffled(Ingredient.allCases.filter { !previous.contains($0) })
        let keepOne = rng.shuffled(previous).prefix(1)
        return Array(rng.shuffled(Array(fresh.prefix(recipeSize - 1)) + keepOne))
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
            guard state.phase == .roll, state.turn == player else {
                throw state.turn == player ? GameError("Wait a moment") : GameError.notYourTurn
            }
            return roll(&state)

        case let .path(index):
            guard state.phase == .fork, state.turn == player else {
                throw state.turn == player ? GameError("There's no fork here") : GameError.notYourTurn
            }
            let options = forkOptions(state)
            guard options.indices.contains(index) else { throw GameError("Pick one of the paths") }
            return choosePath(&state, options[index])

        case let .duel(rival):
            guard state.phase == .duel, state.turn == player else {
                throw state.turn == player ? GameError("No standoff right now") : GameError.notYourTurn
            }
            guard rival != player, state.active.contains(rival) else { throw GameError("Pick another player") }
            return resolveDuel(&state, rival: rival)

        case let .bid(amount):
            guard state.phase == .bakeOff else { throw GameError("No bake-off right now") }
            guard state.bids[player] == nil else { throw GameError("You already bid") }
            guard amount >= 0 else { throw GameError("Bids can't be negative") }
            guard amount <= state.racer(player).crumbs else { throw GameError("You don't have that many crumbs") }
            state.bids[player] = amount
            if state.active.allSatisfy({ state.bids[$0] != nil }) { return resolveBakeOff(&state) }
            return []

        case let .stick(x, y, seq):
            guard x.isFinite, y.isFinite, abs(x) <= 1.5, abs(y) <= 1.5 else { throw GameError("Bad stick input") }
            // Inputs keep streaming for a moment after a real-time game ends: drop them quietly.
            guard state.phase == .miniPlay, let mini = state.mini, mini.kind.isRealtime else { return [] }
            return try miniInput(&state, .stick(Vec2(x, y), seq: seq), from: player)

        case .dash:
            guard state.phase == .miniPlay, let mini = state.mini, mini.kind.isRealtime else { return [] }
            return try miniInput(&state, .dash, from: player)

        case let .mark(index, t):
            guard t.isFinite else { throw GameError("Bad time") }
            guard state.phase == .miniPlay else { return try lateTap(state) }
            return try miniInput(&state, .mark(index, t: clampReported(t, state)), from: player)

        case let .answer(index, t):
            guard t.isFinite else { throw GameError("Bad time") }
            guard state.phase == .miniPlay else { return try lateTap(state) }
            return try miniInput(&state, .answer(index, t: clampReported(t, state)), from: player)

        case let .taps(n):
            guard state.phase == .miniPlay else { return try lateTap(state) }
            return try miniInput(&state, .taps(n), from: player)

        case let .fling(index, x, y):
            guard x.isFinite, y.isFinite, abs(x) <= 1.5, abs(y) <= 1.5 else { throw GameError("Bad flick") }
            guard state.phase == .miniPlay else { return try lateTap(state) }
            return try miniInput(&state, .fling(index, Vec2(x, y)), from: player)

        case let .trace(flat):
            guard flat.count % 2 == 0, flat.count <= 2 * IcingTrace.maxPoints else { throw GameError("Bad stroke") }
            guard state.phase == .miniPlay else { return try lateTap(state) }
            let points = stride(from: 0, to: flat.count, by: 2).map {
                Vec2(Double(flat[$0]) / 100, Double(flat[$0 + 1]) / 100)
            }
            return try miniInput(&state, .trace(points), from: player)
        }
    }

    /// A minigame tap that lands just after the buzzer is normal, not a mistake: ignore it quietly. During the
    /// intro card it is an error.
    static func lateTap(_ state: State) throws -> [GameEffect] {
        if state.phase == .miniIntro { throw GameError("Wait for GO!") }
        return []
    }

    /// A time a phone measured, clamped to `0...` what the host itself has seen since play went live (plus a
    /// little slack because actions land between ticks). Nobody can claim a time that hasn't happened yet.
    static func clampReported(_ t: Double, _ state: State) -> Double {
        let hostElapsed = max(0, state.clock - state.miniStart)
        return min(max(0, t), hostElapsed + reportSlack)
    }

    // MARK: - Time

    static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.phase != .finished else { return [] }
        let dt = elapsed.isFinite ? min(max(0, elapsed), 1) : 0
        state.clock += dt
        if state.phase == .miniPlay {
            return tickMinigame(&state, dt: dt)
        }
        guard state.clock >= state.deadline else { return [] }
        return phaseTimedOut(&state)
    }

    /// The current phase's timer ran out: move on (idle players get an automatic move).
    static func phaseTimedOut(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .roll:
            return roll(&state)
        case .moving:
            return arrive(&state)
        case .fork:
            let options = forkOptions(state)
            guard let first = options.first else { return arrive(&state) }
            return choosePath(&state, first)
        case .duel:
            guard let me = state.turn, let rival = autoRival(state, for: me) else { return endTurn(&state) }
            return resolveDuel(&state, rival: rival)
        case .event:
            return endTurn(&state)
        case .miniIntro:
            startMinigamePlay(&state)
            return []
        case .miniPlay:
            return []
        case .miniResults:
            return afterMinigame(&state)
        case .bakeOff:
            return resolveBakeOff(&state)
        case .bakeResults:
            return nextRound(&state)
        case .awards:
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

    // MARK: - Turns

    static func beginTurn(_ state: inout State, _ player: PlayerID) {
        state.turn = player
        state.turnLines = []
        state.path = []
        state.pendingSteps = 0
        state.die = nil
        setPhase(&state, .roll, for: rollTimeout)
    }

    static func roll(_ state: inout State) -> [GameEffect] {
        guard let me = state.turn else { return [] }
        let die = state.rng.int(in: 1...6)
        state.die = die
        state.rollSeq += 1
        var r = state.racer(me)
        r.moved += die
        state.racers[me] = r
        walk(&state, steps: die, firstStep: nil)
        // The die tumbles for `rollShow`, then the piece hops.
        state.deadline += rollShow
        return [.haptic(.light, players: [me])]
    }

    /// Hops `steps` spaces from the current player's space. Stops early at a fork that offers a real choice
    /// (the rest is stored in `pendingSteps`). `firstStep` is a chosen fork branch.
    static func walk(_ state: inout State, steps: Int, firstStep: Int?) {
        guard let me = state.turn else { return }
        var r = state.racer(me)
        var pos = r.space
        var remaining = steps
        var path = [pos]
        var forced = firstStep
        while remaining > 0 {
            let next: Int
            if let chosen = forced {
                next = chosen
                forced = nil
            } else {
                let options = Board.space(pos).next.filter { Board.toll(from: pos, to: $0) <= r.crumbs }
                if options.count > 1 {
                    state.racers[me] = r
                    state.pendingSteps = remaining
                    finishSegment(&state, path: path, fork: true)
                    return
                }
                next = options.first ?? Board.space(pos).next[0]
            }
            let toll = Board.toll(from: pos, to: next)
            if toll > 0 {
                let paid = min(toll, r.crumbs)
                r.crumbs -= paid
                r.spent += paid
                state.jar += paid
                state.turnLines.append(NoteLine("{A} paid \(paid) crumbs to take the Sugar Bowl shortcut"))
            }
            pos = next
            remaining -= 1
            path.append(pos)
            let space = Board.space(pos)
            if space.kind == .start {
                r.crumbs += startBonus
                state.turnLines.append(NoteLine("+\(startBonus) crumbs for passing the napkin"))
            }
            if remaining > 0, space.kind == .ingredient, let ing = space.ingredient, r.needs(ing),
               r.crumbs >= passBuyPrice {
                r.crumbs -= passBuyPrice
                r.spent += passBuyPrice
                r.collected.append(ing)
                // Which ingredient is the player's secret: the table only hears that one was bought.
                state.turnLines.append(NoteLine("{A} picked up an ingredient on the way for \(passBuyPrice) crumbs",
                                                secret: "Picked up \(ing.title) on the way for \(passBuyPrice) crumbs"))
                completeRecipeIfDone(&r, state: &state)
            }
        }
        r.space = pos
        state.racers[me] = r
        state.pendingSteps = 0
        finishSegment(&state, path: path, fork: false)
    }

    /// Shows a hop animation along `path`; the piece is drawn at the end of it.
    static func finishSegment(_ state: inout State, path: [Int], fork: Bool) {
        if let me = state.turn, let last = path.last {
            state.racers[me]?.space = last
        }
        state.path = path
        state.pathSeq += 1
        let hops = Double(max(0, path.count - 1))
        setPhase(&state, .moving, for: hops * stepTime + 0.15)
    }

    /// The hop animation is over: ask at a fork, or resolve the landing space.
    static func arrive(_ state: inout State) -> [GameEffect] {
        if state.pendingSteps > 0 {
            setPhase(&state, .fork, for: forkTimeout)
            return []
        }
        return land(&state)
    }

    /// The fork choices for the current player right now (only branches they can pay for).
    public static func forkOptions(_ state: State) -> [Int] {
        guard let me = state.turn else { return [] }
        let r = state.racer(me)
        return Board.space(r.space).next.filter { Board.toll(from: r.space, to: $0) <= r.crumbs }
    }

    static func choosePath(_ state: inout State, _ next: Int) -> [GameEffect] {
        let steps = state.pendingSteps
        state.pendingSteps = 0
        walk(&state, steps: steps, firstStep: next)
        return []
    }

    // MARK: - Spaces

    static func land(_ state: inout State, launched: Bool = false) -> [GameEffect] {
        guard let me = state.turn else { return endTurn(&state) }
        var r = state.racer(me)
        let space = Board.space(r.space)
        var effects: [GameEffect] = []
        var title = space.kind.title
        var symbol = space.kind.symbol
        var tone = Tone.neutral
        switch space.kind {
        case .start:
            tone = .good   // the bonus was paid on arrival
        case .crumbs:
            r.crumbs += crumbPile
            state.turnLines.append(NoteLine("+\(crumbPile) crumbs"))
            tone = .good
        case .sugarCube:
            r.crumbs += sugarCubeBonus
            state.turnLines.append(NoteLine("A whole sugar cube! +\(sugarCubeBonus) crumbs"))
            tone = .good
        case .sugarBowl:
            r.crumbs += sugarBowlBonus
            state.turnLines.append(NoteLine("+\(sugarBowlBonus) crumbs from the sugar bowl"))
            tone = .good
        case .spill:
            let lost = min(spillLoss, r.crumbs)
            r.crumbs -= lost
            state.jar += lost
            state.turnLines.append(NoteLine(lost > 0 ? "Oops! \(lost) crumbs fell into the Tip Jar" : "Oops! Luckily {a} had no crumbs to lose"))
            tone = .bad
        case .tipJar:
            let jar = state.jar
            r.crumbs += jar
            state.jar = 0
            state.turnLines.append(NoteLine(jar > 0 ? "{A} emptied the Tip Jar: +\(jar) crumbs" : "The Tip Jar is empty"))
            tone = jar > 0 ? .good : .neutral
        case .ingredient:
            if let ing = space.ingredient {
                title = ing.title
                symbol = ing.symbol
                if r.needs(ing) {
                    r.collected.append(ing)
                    state.turnLines.append(NoteLine("{A} collected an ingredient", secret: "Collected \(ing.title) for your recipe"))
                    tone = .good
                    completeRecipeIfDone(&r, state: &state)
                } else {
                    r.crumbs += sellBonus
                    state.turnLines.append(NoteLine("{A} sold it to the neighbours for \(sellBonus) crumbs",
                                                    secret: "Not on your recipe: sold it for \(sellBonus) crumbs"))
                    tone = .neutral
                }
            }
        case .fortune:
            r.fortunes += 1
            state.racers[me] = r
            let e = fortune(&state, me)
            r = state.racer(me)
            title = e.title
            tone = e.tone
        case .lazySusan:
            state.racers[me] = r
            if let other = state.rng.element(of: state.active.filter({ $0 != me })) {
                swapPlaces(&state, me, other)
                state.turnLines.append(NoteLine("The Lazy Susan spins: {a} swapped places with {b}", other: other))
            }
            r = state.racer(me)
        case .duel:
            state.racers[me] = r
            let rivals = state.active.filter { $0 != me }
            if rivals.count == 1 {
                return resolveDuel(&state, rival: rivals[0])
            } else if rivals.count > 1 {
                setPhase(&state, .duel, for: duelTimeout)
                return []
            }
        case .toaster:
            if !launched, let target = space.launchTo {
                state.turnLines.append(NoteLine("Pop! The toaster launches {a} across the table"))
                state.racers[me] = r
                state.path = [r.space, target]
                state.pathSeq += 1
                state.racers[me]?.space = target
                return land(&state, launched: true)
            }
        }
        state.racers[me] = r
        if state.turnLines.contains(where: { $0.text.hasPrefix("Recipe complete") }) { tone = .spoon }
        postNote(&state, player: me, title: title, symbol: symbol, tone: tone)
        if tone == .spoon { effects.append(.haptic(.success, players: [me])) }
        setPhase(&state, .event, for: eventShow + (state.turnLines.count > 2 ? 0.8 : 0))
        return effects
    }

    /// `title` and the turn lines are templates (`NoteLine`): `{a}` is `player`, `{b}` in the title is `other`.
    static func postNote(_ state: inout State, player: PlayerID?, other: PlayerID? = nil, title: String, symbol: String,
                         tone: Tone) {
        state.noteSeq += 1
        state.note = Note(seq: state.noteSeq, player: player, other: other, title: title, lines: state.turnLines,
                          symbol: symbol, tone: tone)
    }

    /// Finishing a recipe: a spoon, bonus crumbs and a fresh card.
    static func completeRecipeIfDone(_ r: inout Racer, state: inout State) {
        guard !r.recipe.isEmpty, r.missing.isEmpty else { return }
        r.spoons += 1
        r.crumbs += recipeBonusCrumbs
        r.recipesDone += 1
        state.turnLines.append(NoteLine("Recipe complete! +1 Golden Spoon and \(recipeBonusCrumbs) crumbs"))
        r.recipe = drawRecipe(rng: &state.rng, after: r.recipe)
        r.collected = []
    }

    static func swapPlaces(_ state: inout State, _ a: PlayerID, _ b: PlayerID) {
        let pa = state.racer(a).space, pb = state.racer(b).space
        state.racers[a]?.space = pb
        state.racers[b]?.space = pa
        state.path = [pa, pb]
        state.pathSeq += 1
    }

    /// The Fortune Cookie events.
    public enum Fortune: Int, CaseIterable, Sendable {
        case stash, butterfingers, swap, potluck, secretIngredient
    }

    static func fortune(_ state: inout State, _ me: PlayerID) -> (title: String, tone: Tone) {
        let others = state.active.filter { $0 != me }
        var options = Fortune.allCases
        if others.isEmpty { options.removeAll { $0 == .swap || $0 == .potluck } }
        let pick = state.rng.element(of: options) ?? .stash
        return applyFortune(pick, &state, me)
    }

    static func applyFortune(_ pick: Fortune, _ state: inout State, _ me: PlayerID) -> (title: String, tone: Tone) {
        let others = state.active.filter { $0 != me }
        var r = state.racer(me)
        switch pick {
        case .stash:
            r.crumbs += 6
            state.racers[me] = r
            state.turnLines.append(NoteLine("{A} found a cookie stash: +6 crumbs"))
            return ("Cookie Stash", .good)
        case .butterfingers:
            let lost = min(4, r.crumbs)
            r.crumbs -= lost
            state.jar += lost
            state.racers[me] = r
            state.turnLines.append(NoteLine("Butterfingers! \(lost) crumbs slip into the Tip Jar"))
            return ("Butterfingers", .bad)
        case .swap:
            guard let other = state.rng.element(of: others) else { return ("Nothing happens", .neutral) }
            swapPlaces(&state, me, other)
            state.turnLines.append(NoteLine("A gust of wind! {A} swapped places with {b}", other: other))
            return ("Table Shuffle", .neutral)
        case .potluck:
            var total = 0
            for o in others {
                let give = min(2, state.racer(o).crumbs)
                state.racers[o]?.crumbs -= give
                total += give
            }
            state.racers[me]?.crumbs += total
            state.turnLines.append(NoteLine("Potluck! Everyone chips in: +\(total) crumbs for {a}"))
            return ("Potluck", .good)
        case .secretIngredient:
            guard let ing = state.rng.element(of: r.missing) else {
                r.crumbs += 4
                state.racers[me] = r
                state.turnLines.append(NoteLine("A spare ingredient: sold for 4 crumbs"))
                return ("Secret Ingredient", .good)
            }
            r.collected.append(ing)
            state.turnLines.append(NoteLine("{A} found a secret ingredient!", secret: "A secret ingredient: \(ing.title) for your recipe!"))
            completeRecipeIfDone(&r, state: &state)
            state.racers[me] = r
            return ("Secret Ingredient", .good)
        }
    }

    /// Salt & Pepper Standoff: both roll; the higher roll takes `duelStake` crumbs (as many as the loser has).
    static func resolveDuel(_ state: inout State, rival: PlayerID) -> [GameEffect] {
        guard let me = state.turn else { return endTurn(&state) }
        let mine = state.rng.int(in: 1...6), theirs = state.rng.int(in: 1...6)
        state.turnLines.append(NoteLine("{A} rolled \(mine), {b} rolled \(theirs)", other: rival))
        var tone = Tone.neutral
        if mine != theirs {
            let winner = mine > theirs ? me : rival, loser = mine > theirs ? rival : me
            let take = min(duelStake, state.racer(loser).crumbs)
            state.racers[loser]?.crumbs -= take
            state.racers[winner]?.crumbs += take
            state.racers[winner]?.duelsWon += 1
            state.turnLines.append(winner == me ? NoteLine("{A} won \(take) crumbs!") : NoteLine("{B} took \(take) crumbs", other: rival))
            tone = winner == me ? .good : .bad
        } else {
            state.turnLines.append(NoteLine("A draw: everyone keeps their crumbs"))
        }
        postNote(&state, player: me, other: rival, title: "Standoff vs {b}", symbol: SpaceKind.duel.symbol, tone: tone)
        setPhase(&state, .event, for: eventShow + 0.6)
        return [.haptic(.medium, players: [me, rival])]
    }

    /// Who an idle player's standoff picks: the richest rival.
    static func autoRival(_ state: State, for me: PlayerID) -> PlayerID? {
        state.active.filter { $0 != me }.max { a, b in
            let ca = state.racer(a).crumbs, cb = state.racer(b).crumbs
            return ca == cb ? a > b : ca < cb
        }
    }

    static func endTurn(_ state: inout State) -> [GameEffect] {
        if let me = state.turn, !state.movedThisRound.contains(me) { state.movedThisRound.append(me) }
        state.turn = nil
        state.path = []
        if let next = state.active.first(where: { !state.movedThisRound.contains($0) }) {
            beginTurn(&state, next)
            return []
        }
        return startMinigame(&state)
    }

    static func nextRound(_ state: inout State) -> [GameEffect] {
        state.bids = [:]
        state.bakeResult = nil
        if state.round >= totalRounds {
            awardPrizes(&state)
            return []
        }
        state.round += 1
        state.movedThisRound = []
        state.mini = nil
        state.miniResults = []
        guard let first = state.active.first else { return [] }
        beginTurn(&state, first)
        return []
    }

    static func name(_ state: State, _ id: PlayerID) -> String { state.names[id] ?? "A player" }

    // MARK: - Leaving

    static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard state.phase != .finished, let index = state.active.firstIndex(of: player) else { return [] }
        state.active.remove(at: index)
        state.bids[player] = nil
        state.miniResults.removeAll { $0.player == player }
        if state.mini != nil { state.mini?.update { $0.remove(player) } }
        if state.active.count < info.minPlayers {
            finish(&state, reason: .playersLeft)
            return []
        }
        switch state.phase {
        case .roll, .moving, .fork, .duel, .event:
            if state.turn == player {
                state.pendingSteps = 0
                return endTurn(&state)
            }
            return []
        case .miniPlay:
            if let mini = state.mini, mini.game.isFinished(elapsed: state.clock - state.miniStart) {
                return endMinigame(&state)
            }
            return []
        case .bakeOff:
            if state.active.allSatisfy({ state.bids[$0] != nil }) { return resolveBakeOff(&state) }
            return []
        case .miniIntro, .miniResults, .bakeResults, .awards, .finished:
            return []
        }
    }
}
