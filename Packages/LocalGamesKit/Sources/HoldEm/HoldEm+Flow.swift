import Foundation
import GameCore
import Cards
import MentalPoker

// MARK: - Hand flow (host side)
//
// waiting → shuffling → dealing → preflop → flop → turn → river → showdown → handComplete → verifying → waiting
// Every transition that waits on the deck protocol happens in `advance`, which is re-run after each accepted
// protocol message, so the hand moves on by itself as phones send their steps.

extension HoldEm {
    // MARK: Starting a hand

    static func startHand(_ state: inout State) -> [GameEffect] {
        var effects: [GameEffect] = []
        let next = state.handNumber + 1
        let blinds = state.settings.blinds(forHand: next)
        let ante = state.settings.ante(forHand: next)
        var table = state.table
        guard table.startHand(blinds: blinds, ante: ante) else {
            state.isOver = true
            state.phase = .gameOver
            return []
        }
        if next > 1 && blinds != state.table.blinds {
            effects.append(.announce("Blinds are up: \(blinds.small)/\(blinds.big)" + (ante > 0 ? ", ante \(ante)" : "")))
        }
        state.table = table
        state.handNumber = next
        state.handPlayers = table.inHand.map { table.seats[$0].id }
        state.deck = DeckProtocolState(handID: "\(state.tableTag)-hand-\(next)",
                                       players: state.handPlayers.map(\.rawValue), group: state.group)
        state.holePositions = [:]
        state.boardPositions = []
        state.board = []
        state.acked = []
        state.shown = [:]
        state.handNames = [:]
        state.won = [:]
        state.finalDeck = nil
        state.auditReported = false
        state.runOut = false
        refreshWorkDeck(&state)
        state.phase = .shuffling
        state.headline = "Shuffling…"
        effects.append(scheduleStall(&state))
        return effects
    }

    /// Takes the snapshot private views carry (see `State.workDeck`).
    static func refreshWorkDeck(_ state: inout State) {
        state.workDeck = state.deck?.withoutTranscript()
    }

    static func scheduleStall(_ state: inout State, after: TimeInterval = protocolStallTimeout) -> GameEffect {
        state.timer = .stall(progress: state.protocolProgress)
        return .scheduleTick(after: after)
    }

    // MARK: Protocol messages

    static func applyDeckMessage(_ state: inout State, _ message: DeckMessage, from: PlayerID) throws -> [GameEffect] {
        // Protocol messages are automatic: one computed for a hand that has just been cancelled is dropped quietly
        // (no state change) instead of showing that phone an error toast.
        guard var deck = state.deck else { return [] }
        // Likewise for a share or release computed just before the hand moved on to publishing keys (e.g. it was
        // cancelled because a card did not decrypt): nothing needs it any more.
        switch (message, deck.phase) {
        case (.keyShare, .verifying), (.keyShare, .finished), (.releaseKeys, .verifying), (.releaseKeys, .finished):
            return []
        default:
            break
        }
        if case .releaseKeys = message {
            guard let seat = state.table.index(of: from), state.table.seats[seat].status == .folded else {
                throw GameError("Only a player who folded can hand over their keys")
            }
        }
        let oldPhase = deck.phase
        do {
            try deck.apply(message, from: from.rawValue)
        } catch let error as DeckProtocolError {
            throw GameError(error.description)
        }
        state.deck = deck
        state.protocolProgress += 1
        // New work for someone (next shuffle/lock turn, verification), or every outstanding share just arrived
        // (players can now read their cards): refresh the snapshot. A single share arriving does not.
        if deck.phase != oldPhase || (deck.waitingOn.isEmpty && state.workDeck?.waitingOn.isEmpty == false) {
            refreshWorkDeck(&state)
        }
        return advance(&state)
    }

    static func confirmHoleCards(_ state: inout State, handID: String, from: PlayerID) throws -> [GameEffect] {
        guard let deck = state.deck, deck.handID == handID else { return [] }   // stale (automatic) confirmation
        guard state.handPlayers.contains(from) else { throw GameError("You're not in this hand") }
        guard let positions = state.holePositions[from],
              let index = deck.index(of: from.rawValue),
              positions.allSatisfy({ deck.isCardReadable($0, by: index) }) else {
            throw GameError("Your cards haven't arrived yet")
        }
        guard !state.acked.contains(from) else { return [] }
        state.acked.insert(from)
        state.protocolProgress += 1
        return advance(&state)
    }

    /// Runs every transition the deck protocol now allows.
    static func advance(_ state: inout State) -> [GameEffect] {
        var effects: [GameEffect] = []
        for _ in 0..<16 {
            guard let deck = state.deck, !state.isOver else { return effects }
            if state.runOut && state.phase.isBetting { tableHands(&state) }
            if state.phase != .verifying && state.phase != .handComplete
                && (!deck.unreadableCards.isEmpty || !deck.disputes.isEmpty) {
                effects += cancelHand(&state, reason: "Hand cancelled — a card didn't decrypt. Checking the deal…",
                                      verify: true)
                continue
            }
            switch state.phase {
            case .shuffling where deck.isReady:
                effects += dealHoleCards(&state)
            case .dealing where holeCardsDelivered(state):
                state.phase = .preflop
                effects += bettingResumed(&state, intro: "Cards are dealt.")
            case .flop, .turn, .river:
                guard state.boardPositions.count > state.board.count,
                      state.boardPositions.allSatisfy({ deck.revealedCards[$0] != nil }) else { return effects }
                effects += boardRevealed(&state)
            case .showdown where showdownRevealed(state):
                effects += resolveShowdown(&state)
            case .verifying where verificationComplete(state):
                effects += finishVerification(&state)
            default:
                return effects
            }
        }
        return effects
    }

    static func dealHoleCards(_ state: inout State) -> [GameEffect] {
        guard var deck = state.deck else { return [] }
        var positions: [PlayerID: [Int]] = [:]
        for (i, player) in state.handPlayers.enumerated() {
            for card in [2 * i, 2 * i + 1] {
                try? deck.requestDeal(card: card, to: i)
            }
            positions[player] = [2 * i, 2 * i + 1]
        }
        state.deck = deck
        refreshWorkDeck(&state)
        state.holePositions = positions
        state.phase = .dealing
        state.headline = "Dealing…"
        return [scheduleStall(&state)]
    }

    static func holeCardsDelivered(_ state: State) -> Bool {
        guard let deck = state.deck else { return false }
        for player in state.handPlayers {
            guard let positions = state.holePositions[player] else { return false }
            if positions.contains(where: { !deck.missingShares(for: $0).isEmpty }) { return false }
            if !state.acked.contains(player) && !state.departed.contains(player) { return false }
        }
        return true
    }

    // MARK: Betting

    static func bet(_ state: inout State, _ action: BettingAction, from: PlayerID) throws -> [GameEffect] {
        guard state.phase.isBetting, state.boardPositions.count == state.board.count else {
            throw GameError(state.phase == .waiting || state.phase == .handComplete || state.phase == .verifying
                            ? "Wait for the next hand" : "Wait for the cards")
        }
        guard let seat = state.table.index(of: from) else { throw GameError.unknownPlayer }
        var table = state.table
        try table.apply(action, by: seat)
        state.table = table
        state.actionCount += 1
        state.headline = "\(name(state, from)) \(describe(table.seats[seat].lastAction))"
        return afterBettingAction(&state)
    }

    /// After a bet/fold/leave: award an uncontested pot, close the round, or hand the turn on.
    static func afterBettingAction(_ state: inout State) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        if state.table.actor == nil || state.table.isRoundComplete { return roundOver(&state) }
        return turnEffects(&state)
    }

    /// Starts the actor's clock, unless the table plays without one. (The view's turn line already taps the phone
    /// whose turn it becomes, so no extra haptic here.)
    static func turnEffects(_ state: inout State) -> [GameEffect] {
        guard state.table.actor != nil, state.phase.isBetting, state.boardPositions.count == state.board.count else { return [] }
        guard state.settings.hasClock else {
            state.timer = nil
            return []
        }
        state.timer = .actionClock(count: state.actionCount)
        return [.scheduleTick(after: actionClock(state))]
    }

    /// The actor ran out of time: check if that is free, otherwise fold.
    static func actionClockExpired(_ state: inout State, count: Int) -> [GameEffect] {
        guard count == state.actionCount, state.phase.isBetting, state.boardPositions.count == state.board.count,
              let seat = state.table.actor, let legal = state.table.legalActions(for: seat) else { return [] }
        var table = state.table
        guard (try? table.apply(legal.canCheck ? .check : .fold, by: seat)) != nil else { return [] }
        if !legal.canCheck { table.seats[seat].lastAction = "Fold (time)" }
        state.table = table
        state.actionCount += 1
        let id = table.seats[seat].id
        state.headline = "\(name(state, id)) ran out of time and \(legal.canCheck ? "checks" : "folds")"
        return [.haptic(.warning, players: [id])] + afterBettingAction(&state)
    }

    /// A street's cards are on the table (or the hand just got dealt): open betting, or move on if nobody can bet.
    static func bettingResumed(_ state: inout State, intro: String) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        if state.table.actor == nil || state.table.isRoundComplete {
            state.headline = intro
            return roundOver(&state)
        }
        let actor = state.table.seats[state.table.actor!].id
        state.headline = "\(intro) \(name(state, actor)) to act"
        return turnEffects(&state)
    }

    /// The betting round is over: request the next street, run out the board, or go to showdown.
    ///
    /// When nobody (or only one player) can bet any more, the hands still in are turned face up and the board is
    /// run out one street at a time with a short pause between streets (`runOutDelay`), like a real all-in.
    static func roundOver(_ state: inout State) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        state.table.collectBets()
        if state.board.count >= 5 { return startShowdown(&state) }
        guard var deck = state.deck else { return [] }
        if state.table.canAct.count <= 1 && !state.runOut {
            state.runOut = true
            // Every contender's own share is released automatically once their card is requested publicly.
            for seat in state.table.contenders {
                for card in state.holePositions[state.table.seats[seat].id] ?? [] { try? deck.requestReveal(card: card) }
            }
        }
        let count = state.board.isEmpty ? 3 : 1
        let phase: Phase = state.board.isEmpty ? .flop : state.board.count == 3 ? .turn : .river
        let base = 2 * state.handPlayers.count + state.boardPositions.count
        var requested: [Int] = []
        for card in base..<(base + count) {
            do { try deck.requestReveal(card: card); requested.append(card) } catch { break }
        }
        state.deck = deck
        refreshWorkDeck(&state)
        state.boardPositions += requested
        state.phase = phase
        state.headline = state.runOut ? "All in. Dealing the \(phase.title.lowercased())…" : "Dealing the \(phase.title.lowercased())…"
        return [scheduleStall(&state)] + advance(&state)
    }

    static func boardRevealed(_ state: inout State) -> [GameEffect] {
        guard let deck = state.deck else { return [] }
        state.board = state.boardPositions.compactMap { deck.revealedCards[$0].flatMap { Card(index: $0) } }
        let label: String
        switch state.board.count {
        case 3: label = "Flop"
        case 4: label = "Turn"
        default: label = "River"
        }
        let cards = state.board.map(\.description).joined(separator: " ")
        if state.table.canAct.count <= 1 {
            state.headline = state.runOut ? "All in — \(label): \(cards)" : "\(label): \(cards)"
            if state.runOut { tableHands(&state) }
            if !state.runOut || state.board.count >= 5 { return roundOver(&state) }
            state.timer = .runOut
            return [.scheduleTick(after: runOutDelay)]
        }
        state.table.startNextStreet()
        return bettingResumed(&state, intro: "\(label): \(cards).")
    }

    /// During a run-out: show the hands still in (once they decrypt) with their best hand on the board so far.
    static func tableHands(_ state: inout State) {
        guard let deck = state.deck else { return }
        for seat in state.table.contenders {
            let id = state.table.seats[seat].id
            let positions = state.holePositions[id] ?? []
            let hole = positions.compactMap { deck.revealedCards[$0].flatMap { Card(index: $0) } }
            guard hole.count == 2, positions.count == 2 else { continue }
            state.shown[id] = hole
            state.handNames[id] = PokerHandEvaluator.evaluate(hole + state.board).name
        }
    }

    /// The pause between run-out streets is over: deal the next one.
    static func runOutNextStreet(_ state: inout State) -> [GameEffect] {
        guard state.runOut, state.phase.isBetting, state.boardPositions.count == state.board.count,
              state.board.count < 5 else { return [] }
        return roundOver(&state)
    }

    // MARK: Showdown and awarding

    static func startShowdown(_ state: inout State) -> [GameEffect] {
        guard var deck = state.deck else { return [] }
        for seat in state.table.contenders {
            let id = state.table.seats[seat].id
            for card in state.holePositions[id] ?? [] { try? deck.requestReveal(card: card) }
        }
        state.deck = deck
        refreshWorkDeck(&state)
        state.phase = .showdown
        state.headline = "Showdown. Revealing hands…"
        return [scheduleStall(&state)] + advance(&state)
    }

    static func showdownRevealed(_ state: State) -> Bool {
        guard let deck = state.deck else { return false }
        return state.table.contenders.allSatisfy { seat in
            (state.holePositions[state.table.seats[seat].id] ?? []).allSatisfy { deck.revealedCards[$0] != nil }
        }
    }

    static func resolveShowdown(_ state: inout State) -> [GameEffect] {
        guard let deck = state.deck else { return [] }
        var allCards: [Int: [Card]] = [:]
        for seat in state.table.contenders {
            let id = state.table.seats[seat].id
            let hole = (state.holePositions[id] ?? []).compactMap { deck.revealedCards[$0].flatMap { Card(index: $0) } }
            state.shown[id] = hole
            allCards[seat] = hole + state.board
            state.handNames[id] = PokerHandEvaluator.evaluate(hole + state.board).name
        }
        // A pot only one player can win is their own uncalled chips coming back, not a win.
        var returned: [Int: Int] = [:]
        for pot in state.table.pots() where pot.eligible.count == 1 { returned[pot.eligible[0], default: 0] += pot.amount }
        let won = state.table.award { eligible in
            PokerHandEvaluator.winners(Dictionary(uniqueKeysWithValues: eligible.compactMap { s in allCards[s].map { (s, $0) } }))
        }
        return handWon(&state, won: won, returned: returned, showdown: true)
    }

    static func finishUncontested(_ state: inout State) -> [GameEffect] {
        guard let winner = state.table.contenders.first else { return [] }
        let won = state.table.award { _ in [winner] }
        return handWon(&state, won: won, returned: [:], showdown: false)
    }

    static func handWon(_ state: inout State, won: [Int: Int], returned: [Int: Int], showdown: Bool) -> [GameEffect] {
        // Uncalled chips coming back are not winnings: they are left out of `won` (and of the confetti).
        var byPlayer: [PlayerID: Int] = [:]
        for (seat, amount) in won where amount > returned[seat] ?? 0 {
            byPlayer[state.table.seats[seat].id] = amount - (returned[seat] ?? 0)
        }
        state.won = byPlayer
        let winners = state.order.filter { byPlayer[$0] != nil }
        let headline: String
        func hand(_ id: PlayerID) -> String { state.handNames[id].map(article) ?? "the best hand" }
        if !showdown, let w = winners.first {
            headline = "\(name(state, w)) wins \(byPlayer[w] ?? 0) — everyone else folded"
        } else if winners.count == 1, let w = winners.first {
            headline = "\(name(state, w)) wins \(byPlayer[w] ?? 0) with \(hand(w))"
        } else if winners.isEmpty {
            headline = "Everyone gets their chips back"
        } else if Set(winners.map { state.handNames[$0] ?? "" }).count == 1 {
            headline = "\(joinNames(winners.map { name(state, $0) })) split the pot with \(hand(winners[0]))"
        } else {
            // Different hands won different pots (an all-in player can only win the main pot).
            let ranked = winners.sorted { (byPlayer[$0] ?? 0) > (byPlayer[$1] ?? 0) }
            headline = ranked.map { "\(name(state, $0)) wins \(byPlayer[$0] ?? 0) with \(hand($0))" }.joined(separator: " · ")
        }
        state.headline = headline
        let lines = state.order.compactMap { id -> ResultLine? in
            guard state.handPlayers.contains(id) else { return nil }
            return ResultLine(playerID: id, won: byPlayer[id] ?? 0, cards: state.shown[id], handName: state.handNames[id])
        }
        appendHistory(&state, HandRecord(handNumber: state.handNumber, handID: state.deck?.handID ?? "hand-\(state.handNumber)",
                                         summary: headline, board: state.board, lines: lines, cancelled: false,
                                         verification: .pending))
        state.phase = .handComplete
        state.table.actor = nil
        state.timer = .handComplete
        return [.scheduleTick(after: resultDelay(state)), .haptic(.success, players: winners)]
    }

    /// How long a finished hand's result stays up: shorter when nobody had to show their cards.
    static func resultDelay(_ state: State) -> TimeInterval {
        state.shown.isEmpty ? uncontestedCompleteDelay : handCompleteDelay
    }

    /// "Two Pair, Kings and Tens" → "Two Pair, Kings and Tens"; "Flush, Ace high" → "a Flush, Ace high".
    static func article(_ handName: String) -> String {
        let singular = ["Pair", "Flush", "Straight", "Full House", "Straight Flush", "Royal Flush"]
        if singular.contains(where: { handName.hasPrefix($0) && !handName.hasPrefix("Two Pair") }) {
            return "a " + handName
        }
        return handName
    }

    static func appendHistory(_ state: inout State, _ record: HandRecord) {
        state.history.removeAll { $0.handID == record.handID }
        state.history.append(record)
        if state.history.count > historyLimit { state.history.removeFirst(state.history.count - historyLimit) }
    }

    // MARK: Verification and the end of a hand

    static func startVerification(_ state: inout State) -> [GameEffect] {
        guard var deck = state.deck, deck.phase == .ready else { return endOfHand(&state) }
        do { try deck.beginVerification() } catch { return endOfHand(&state) }
        state.deck = deck
        refreshWorkDeck(&state)
        state.phase = .verifying
        state.headline = "Checking the deal was fair…"
        return [scheduleStall(&state, after: verificationStallTimeout)] + advance(&state)
    }

    static func verificationComplete(_ state: State) -> Bool {
        guard let deck = state.deck else { return true }
        if deck.phase == .finished { return true }
        guard deck.phase == .verifying else { return false }
        return deck.players.indices.allSatisfy { i in
            let id = PlayerID(deck.players[i])
            let gone = state.table.index(of: id).map { state.table.seats[$0].isGone } ?? true
            return deck.publishedKeys[i] != nil || state.departed.contains(id) || gone
        }
    }

    static func finishVerification(_ state: inout State) -> [GameEffect] {
        guard let deck = state.deck else { return endOfHand(&state) }
        let missing = deck.players.indices.filter { deck.publishedKeys[$0] == nil }.map { PlayerID(deck.players[$0]) }
        if let i = state.history.lastIndex(where: { $0.handID == deck.handID }) {
            state.history[i].verification = missing.isEmpty ? .pending : .incomplete(missing: missing)
        }
        state.finalDeck = deck
        state.auditReported = false
        return endOfHand(&state)
    }

    /// Clears the hand, knocks out empty stacks and either ends the tournament or waits for the next deal.
    static func endOfHand(_ state: inout State) -> [GameEffect] {
        state.deck = nil
        state.workDeck = nil
        state.runOut = false
        state.handPlayers = []
        state.holePositions = [:]
        state.acked = []
        var effects = recordEliminations(&state, allowRebuys: !state.lastHandCalled)
        let satOut = sittingOut(state)
        if state.table.playable.count + satOut.count <= 1 {
            state.isOver = true
            state.phase = .gameOver
            state.timer = nil
            if let w = state.table.playable.first { state.headline = "\(name(state, state.table.seats[w].id)) wins the tournament" }
            return effects
        }
        if state.lastHandCalled {
            // The host called the last hand: stop here and rank everyone by chips.
            state.isOver = true
            state.endedByHost = true
            state.phase = .gameOver
            state.timer = nil
            state.headline = "That was the last hand"
            return effects
        }
        state.phase = .waiting
        if state.table.playable.count <= 1 {
            // Someone with chips was only sat out (their phone stopped answering): wait for them to sit back in
            // rather than handing the tournament to the last player dealt in. The host can still end the game.
            state.timer = nil
            state.headline = "Waiting for \(joinNames(satOut.map { name(state, $0) })) to sit back in"
            return effects
        }
        if state.headline.isEmpty { state.headline = "Next hand coming up" }
        state.timer = .autoDeal
        effects.append(.scheduleTick(after: autoDealDelay))
        return effects
    }

    /// Players with chips who were sat out but are still connected (they can sit back in).
    static func sittingOut(_ state: State) -> [PlayerID] {
        state.table.seats.filter { $0.isGone && $0.chips > 0 && !state.departed.contains($0.id) }.map(\.id)
    }

    /// Knocks out empty stacks after a hand and remembers when. With rebuys on, a player who lost every chip and
    /// has a rebuy left buys back in for the starting stack instead (automatically: nobody has to tap anything,
    /// and computer players rebuy the same way).
    static func recordEliminations(_ state: inout State, allowRebuys: Bool = false) -> [GameEffect] {
        var effects: [GameEffect] = []
        if allowRebuys && state.settings.rebuys > 0 {
            for i in state.table.seats.indices {
                let seat = state.table.seats[i]
                guard seat.chips == 0, seat.committed == 0, seat.status != .out, !seat.isGone,
                      !state.departed.contains(seat.id) else { continue }
                let used = state.rebuysUsed[seat.id, default: 0]
                guard used < state.settings.rebuys else { continue }
                state.rebuysUsed[seat.id] = used + 1
                state.table.seats[i].chips = state.settings.startingChips
                let left = state.settings.rebuys - used - 1
                effects.append(.announce("\(name(state, seat.id)) rebuys for \(TableSettings.formatted(state.settings.startingChips)) chips"
                                         + (left == 0 ? " (last rebuy)" : "")))
            }
        }
        for seat in state.table.finishHand() {
            let id = state.table.seats[seat].id
            state.eliminatedInHand[id] = state.handNumber
            state.eliminationOrder.append(id)
            effects.append(.announce("\(name(state, id)) is out of chips"))
        }
        return effects
    }

    /// Returns every bet and abandons the hand (optionally still auditing the deck to find a cheater).
    static func cancelHand(_ state: inout State, reason: String, verify: Bool) -> [GameEffect] {
        state.table.refundAll()
        for i in state.table.seats.indices where !state.table.seats[i].isGone { state.table.seats[i].lastAction = nil }
        state.shown = [:]
        state.handNames = [:]
        state.won = [:]
        state.headline = reason
        let handID = state.deck?.handID ?? "hand-\(state.handNumber)"
        appendHistory(&state, HandRecord(handNumber: state.handNumber, handID: handID, summary: reason, board: state.board,
                                         lines: [], cancelled: true, verification: verify ? .pending : .skipped))
        var effects: [GameEffect] = [.announce(reason)]
        state.runOut = false
        if verify, var deck = state.deck, deck.phase == .ready, (try? deck.beginVerification()) != nil {
            state.deck = deck
            refreshWorkDeck(&state)
            state.phase = .verifying
            effects.append(scheduleStall(&state, after: verificationStallTimeout))
            return effects
        }
        return effects + endOfHand(&state)
    }

    // MARK: Timers

    static func handleTick(_ state: inout State) -> [GameEffect] {
        guard !state.isOver, let timer = state.timer else { return [] }
        state.timer = nil
        switch timer {
        case .autoDeal:
            return state.phase == .waiting ? startHand(&state) : []
        case .handComplete:
            return state.phase == .handComplete ? startVerification(&state) : []
        case let .stall(progress):
            guard isWaitingOnProtocol(state) else { return [] }
            if progress != state.protocolProgress {
                return [scheduleStall(&state, after: state.phase == .verifying ? verificationStallTimeout : protocolStallTimeout)]
            }
            return protocolStalled(&state)
        case let .actionClock(count):
            return actionClockExpired(&state, count: count)
        case .runOut:
            return runOutNextStreet(&state)
        }
    }

    static func isWaitingOnProtocol(_ state: State) -> Bool {
        guard state.deck != nil else { return false }
        switch state.phase {
        case .shuffling, .dealing, .showdown, .verifying: return true
        case .flop, .turn, .river: return state.boardPositions.count > state.board.count
        default: return false
        }
    }

    /// Nobody moved the protocol on for a whole timeout: a phone has stopped responding. Sit those phones out.
    static func protocolStalled(_ state: inout State) -> [GameEffect] {
        guard let deck = state.deck else { return [] }
        if state.phase == .verifying { return finishVerification(&state) }
        var stuck = deck.waitingOn.map { PlayerID(deck.players[$0]) }
        if state.phase == .dealing, let work = state.workDeck {
            // Only a phone that was sent readable cards and never confirmed them is to blame — not the players
            // still waiting for someone else's key shares.
            stuck += state.handPlayers.filter { id in
                guard !state.acked.contains(id), !stuck.contains(id), let index = work.index(of: id.rawValue),
                      let positions = state.holePositions[id] else { return false }
                return positions.allSatisfy { work.isCardReadable($0, by: index) }
            }
        }
        if state.phase == .showdown {
            // Refusing to turn your cards over forfeits the pot, like mucking: everyone else's cards no longer need
            // your keys, so the showdown goes on without you (and you sit out until you tap "Sit back in").
            let contenders = Set(state.table.contenders.map { state.table.seats[$0].id })
            if !stuck.isEmpty, stuck.allSatisfy({ contenders.contains($0) && canContinueWithout(state, $0) }),
               contenders.count > stuck.count {
                for id in stuck {
                    guard let seat = state.table.index(of: id) else { continue }
                    state.table.seats[seat].status = .folded
                    state.table.seats[seat].lastAction = "Didn't show"
                    state.table.seats[seat].isGone = true
                    // A hand tabled during an all-in run-out is no longer in: stop showing it.
                    state.shown[id] = nil
                    state.handNames[id] = nil
                }
                state.headline = "\(joinNames(stuck.map { name(state, $0) })) didn't show their cards and \(stuck.count == 1 ? "forfeits" : "forfeit")"
                var effects: [GameEffect] = [.announce(state.headline)]
                effects += state.table.contenders.count <= 1 ? finishUncontested(&state) : advance(&state)
                return effects
            }
        }
        for id in stuck { if let seat = state.table.index(of: id) { state.table.seats[seat].isGone = true } }
        let names = stuck.map { name(state, $0) }
        let reason = names.isEmpty ? "Hand cancelled — the deal stalled"
            : "Hand cancelled — \(joinNames(names)) stopped responding"
        return cancelHand(&state, reason: reason, verify: false)
    }

    // MARK: Leaving and ending

    static func playerLeft(_ state: inout State, _ player: PlayerID) -> [GameEffect] {
        guard state.order.contains(player), !state.departed.contains(player), !state.isOver else { return [] }
        state.departed.insert(player)
        let who = name(state, player)
        guard let seat = state.table.index(of: player) else { return [] }
        let inHand = state.handPlayers.contains(player) && state.deck != nil

        // Only one player left with chips: they win (bets this hand go back first).
        let remaining = state.table.seats.indices.filter { i in
            let s = state.table.seats[i]
            return i != seat && !state.departed.contains(s.id) && s.chips + s.committed > 0
        }
        if remaining.count <= 1 {
            state.table.refundAll()
            state.table.seats[seat].isGone = true
            state.deck = nil
            state.workDeck = nil
            state.isOver = true
            state.phase = .gameOver
            state.timer = nil
            state.headline = "\(who) left"
            return [.announce("\(who) left the table")]
        }

        guard inHand else {
            state.table.seats[seat].isGone = true
            if state.phase == .verifying { return [.announce("\(who) left the table")] + advance(&state) }
            return [.announce("\(who) left the table")]
        }

        switch state.phase {
        case .handComplete, .verifying:
            state.table.seats[seat].isGone = true
            return [.announce("\(who) left the table")] + advance(&state)
        case .preflop, .flop, .turn, .river, .showdown:
            if canContinueWithout(state, player) {
                state.table.removePlayer(seat)
                // They fold. A hand tabled during an all-in run-out is no longer in: stop showing it.
                state.shown[player] = nil
                state.handNames[player] = nil
                state.actionCount += 1
                state.headline = "\(who) left and folds"
                var effects: [GameEffect] = [.announce("\(who) left the table")]
                if state.phase == .showdown {
                    effects += state.table.contenders.count <= 1 ? finishUncontested(&state) : advance(&state)
                } else if state.boardPositions.count == state.board.count {
                    effects += afterBettingAction(&state)
                } else if state.table.contenders.count <= 1 {
                    effects += finishUncontested(&state)
                }
                return effects
            }
            state.table.seats[seat].isGone = true
            return cancelHand(&state, reason: "Hand cancelled — \(who) left", verify: false)
        default:
            state.table.seats[seat].isGone = true
            return cancelHand(&state, reason: "Hand cancelled — \(who) left", verify: false)
        }
    }

    /// Whether the hand can be finished without `player`'s keys from now on.
    static func canContinueWithout(_ state: State, _ player: PlayerID) -> Bool {
        guard let deck = state.deck, let index = deck.index(of: player.rawValue), deck.phase == .ready else { return false }
        if deck.releasedKeys[index] != nil { return true }
        let others = state.table.contenders.filter { state.table.seats[$0].id != player }
        if others.count <= 1 { return true }
        // Every community card must already be out, and no requested card may still need their share.
        if state.boardPositions.count < 5 { return false }
        for (card, request) in deck.requests where request.recipient != index {
            if deck.missingShares(for: card).contains(index) { return false }
        }
        return true
    }

    static func endGame(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .shuffling, .dealing, .preflop, .flop, .turn, .river, .showdown:
            state.table.refundAll()
        default:
            break
        }
        state.deck = nil
        state.workDeck = nil
        // Anyone the last hand already knocked out (its summary may still be on screen) is recorded as out.
        _ = recordEliminations(&state)
        state.isOver = true
        state.endedByHost = true
        state.phase = .gameOver
        state.timer = nil
        state.headline = "The host ended the game"
        return [.announce("The host ended the game")]
    }

    /// A sat-out player (their phone stopped responding) comes back; they are dealt in from the next hand.
    static func sitIn(_ state: inout State, _ player: PlayerID) throws -> [GameEffect] {
        guard let seat = state.table.index(of: player), state.table.seats[seat].isGone else {
            throw GameError("You're already at the table")
        }
        guard state.table.seats[seat].chips > 0 else { throw GameError("You're out of chips") }
        state.table.seats[seat].isGone = false
        var effects: [GameEffect] = [.announce("\(name(state, player)) is back at the table")]
        // Verification may have been waiting on everyone else; now it waits for this phone's keys too.
        if state.phase == .verifying { effects += advance(&state) }
        // The table was waiting for players to come back: deal again once two can play.
        if state.phase == .waiting, state.handNumber > 0, state.timer == nil, state.table.playable.count >= 2 {
            state.headline = "Next hand coming up"
            state.timer = .autoDeal
            effects.append(.scheduleTick(after: autoDealDelay))
        }
        return effects
    }

    static func recordVerification(_ state: inout State, handID: String, ok: Bool, culprits: [PlayerID],
                                   from: PlayerID) throws {
        guard let i = state.history.lastIndex(where: { $0.handID == handID }) else { throw GameError("Unknown hand") }
        guard culprits.allSatisfy(state.order.contains) else { throw GameError.unknownPlayer }
        switch state.history[i].verification {
        case .pending:
            state.history[i].verification = ok ? .verified : .failed(culprits: culprits)
        case .verified where !ok:
            state.history[i].verification = .failed(culprits: culprits)
        case .incomplete where !ok && !culprits.isEmpty:
            // Keys were missing, but the audit still proved someone cheated.
            state.history[i].verification = .failed(culprits: culprits)
        default:
            break
        }
        if handID == state.finalDeck?.handID { state.auditReported = true }
    }

    /// "Raise to 80" → "raises to 80" for headlines.
    static func describe(_ lastAction: String?) -> String {
        guard let action = lastAction else { return "acts" }
        let pairs = [("Fold", "folds"), ("Check", "checks"), ("Call ", "calls "), ("Bet ", "bets "),
                     ("Raise to ", "raises to "), ("All-in ", "is all-in for ")]
        for (prefix, verb) in pairs where action.hasPrefix(prefix) {
            return verb + action.dropFirst(prefix.count)
        }
        return action.lowercased()
    }

    /// "Ava", "Ava and Ben", "Ava, Ben and Cleo".
    static func joinNames(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    // MARK: Progress text

    static func progress(_ state: State) -> (String?, Double?) {
        guard let deck = state.deck else { return (nil, nil) }
        let n = deck.players.count
        switch state.phase {
        // Plain words with no names or counters: how the phones share the shuffle is explained in the
        // "How the deck stays fair" sheet, and the fraction still drives the progress bar.
        case .shuffling:
            let total = Double(1 + 2 * n)
            switch deck.phase {
            case .commit:
                return ("Shuffling the cards", Double(deck.commitments.count) / Double(n) / total)
            case let .shuffle(turn):
                return ("Shuffling the cards", Double(1 + turn) / total)
            case let .lock(turn):
                return ("Shuffling the cards", Double(1 + n + turn) / total)
            default:
                return ("Dealing the cards", 1)
            }
        case .dealing:
            let done = state.handPlayers.filter { state.acked.contains($0) }.count
            return ("Dealing the cards", Double(done) / Double(max(1, n)))
        case .flop, .turn, .river:
            guard state.boardPositions.count > state.board.count else {
                return state.runOut ? ("All in — running out the board", nil) : (nil, nil)
            }
            return ("Dealing the \(state.phase.title.lowercased())…", nil)
        case .showdown:
            return ("Revealing hands…", nil)
        case .verifying:
            let done = deck.publishedKeys.count
            return ("Checking the deal…", Double(done) / Double(max(1, n)))
        default:
            return (nil, nil)
        }
    }
}
