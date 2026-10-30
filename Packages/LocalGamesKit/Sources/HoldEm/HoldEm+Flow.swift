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
        let blinds = BlindLevel.forHand(next)
        var table = state.table
        guard table.startHand(blinds: blinds) else {
            state.isOver = true
            state.phase = .gameOver
            return []
        }
        if next > 1 && blinds != state.table.blinds {
            effects.append(.announce("Blinds are up: \(blinds.small)/\(blinds.big)"))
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
        state.phase = .shuffling
        state.headline = "Hand \(next): every phone is shuffling the deck"
        effects.append(scheduleStall(&state))
        return effects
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
        if case .releaseKeys = message {
            guard let seat = state.table.index(of: from), state.table.seats[seat].status == .folded else {
                throw GameError("Only a player who folded can hand over their keys")
            }
        }
        do {
            try deck.apply(message, from: from.rawValue)
        } catch let error as DeckProtocolError {
            throw GameError(error.description)
        }
        state.deck = deck
        state.protocolProgress += 1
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
        return advance(&state)
    }

    /// Runs every transition the deck protocol now allows.
    static func advance(_ state: inout State) -> [GameEffect] {
        var effects: [GameEffect] = []
        for _ in 0..<16 {
            guard let deck = state.deck, !state.isOver else { return effects }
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
        state.holePositions = positions
        state.phase = .dealing
        state.headline = "Dealing hole cards…"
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
        state.headline = "\(name(state, from)) \(describe(table.seats[seat].lastAction))"
        return afterBettingAction(&state)
    }

    /// After a bet/fold/leave: award an uncontested pot, close the round, or hand the turn on.
    static func afterBettingAction(_ state: inout State) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        if state.table.actor == nil || state.table.isRoundComplete { return roundOver(&state) }
        return turnEffects(state)
    }

    /// The view's `TurnBanner` already taps the phone whose turn it becomes, so no extra haptic here.
    static func turnEffects(_ state: State) -> [GameEffect] { [] }

    /// A street's cards are on the table (or the hand just got dealt): open betting, or move on if nobody can bet.
    static func bettingResumed(_ state: inout State, intro: String) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        if state.table.actor == nil || state.table.isRoundComplete {
            state.headline = intro
            return roundOver(&state)
        }
        let actor = state.table.seats[state.table.actor!].id
        state.headline = "\(intro) \(name(state, actor)) to act"
        return turnEffects(state)
    }

    /// The betting round is over: request the next street, run out the board, or go to showdown.
    static func roundOver(_ state: inout State) -> [GameEffect] {
        if state.table.contenders.count <= 1 { return finishUncontested(&state) }
        state.table.collectBets()
        if state.board.count >= 5 { return startShowdown(&state) }
        let runOut = state.table.canAct.count <= 1
        let count: Int
        let phase: Phase
        switch state.board.count {
        case 0: count = runOut ? 5 : 3; phase = runOut ? .river : .flop
        case 3: count = runOut ? 2 : 1; phase = runOut ? .river : .turn
        default: count = 1; phase = .river
        }
        guard var deck = state.deck else { return [] }
        let base = 2 * state.handPlayers.count + state.boardPositions.count
        var requested: [Int] = []
        for card in base..<(base + count) {
            do { try deck.requestReveal(card: card); requested.append(card) } catch { break }
        }
        state.deck = deck
        state.boardPositions += requested
        state.phase = phase
        state.headline = runOut ? "All in! Running out the board…" : "Dealing the \(phase.title.lowercased())…"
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
            state.headline = "\(label): \(cards)"
            return roundOver(&state)
        }
        state.table.startNextStreet()
        return bettingResumed(&state, intro: "\(label): \(cards).")
    }

    // MARK: Showdown and awarding

    static func startShowdown(_ state: inout State) -> [GameEffect] {
        guard var deck = state.deck else { return [] }
        for seat in state.table.contenders {
            let id = state.table.seats[seat].id
            for card in state.holePositions[id] ?? [] { try? deck.requestReveal(card: card) }
        }
        state.deck = deck
        state.phase = .showdown
        state.headline = "Showdown! Revealing hands…"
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
        var byPlayer: [PlayerID: Int] = [:]
        var netWin: Set<PlayerID> = []
        for (seat, amount) in won {
            let id = state.table.seats[seat].id
            byPlayer[id] = amount
            if amount > returned[seat] ?? 0 { netWin.insert(id) }
        }
        state.won = byPlayer
        let winners = state.order.filter { netWin.contains($0) }
        let headline: String
        let names = winners.map { name(state, $0) }
        if !showdown, let w = winners.first {
            headline = "\(name(state, w)) wins \(byPlayer[w] ?? 0) — everyone else folded"
        } else if winners.count == 1, let w = winners.first {
            headline = "\(name(state, w)) wins \(byPlayer[w] ?? 0) with \(state.handNames[w].map(article) ?? "the best hand")"
        } else {
            headline = "\(joinNames(names)) split the pot"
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
        return [.scheduleTick(after: handCompleteDelay), .haptic(.success, players: winners)]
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
        state.phase = .verifying
        state.headline = "Every phone is publishing its keys…"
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
        return endOfHand(&state)
    }

    /// Clears the hand, knocks out empty stacks and either ends the tournament or waits for the next deal.
    static func endOfHand(_ state: inout State) -> [GameEffect] {
        var effects: [GameEffect] = []
        state.deck = nil
        state.handPlayers = []
        state.holePositions = [:]
        state.acked = []
        let eliminated = state.table.finishHand()
        for seat in eliminated {
            let id = state.table.seats[seat].id
            state.eliminatedInHand[id] = state.handNumber
            state.eliminationOrder.append(id)
            effects.append(.announce("\(name(state, id)) is out of chips"))
        }
        if state.table.playable.count <= 1 {
            state.isOver = true
            state.phase = .gameOver
            state.timer = nil
            if let w = state.table.playable.first { state.headline = "\(name(state, state.table.seats[w].id)) wins the tournament!" }
            return effects
        }
        state.phase = .waiting
        if state.headline.isEmpty { state.headline = "Next hand coming up" }
        state.timer = .autoDeal
        effects.append(.scheduleTick(after: autoDealDelay))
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
        if verify, var deck = state.deck, deck.phase == .ready, (try? deck.beginVerification()) != nil {
            state.deck = deck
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
        if state.phase == .dealing {
            stuck += state.handPlayers.filter { !state.acked.contains($0) && !stuck.contains($0) }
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
            return i != seat && !s.isGone && s.chips + s.committed > 0
        }
        if remaining.count <= 1 {
            state.table.refundAll()
            state.table.seats[seat].isGone = true
            state.deck = nil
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
        state.isOver = true
        state.endedByHost = true
        state.phase = .gameOver
        state.timer = nil
        state.headline = "The host ended the game"
        return [.announce("The host ended the game")]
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
        default:
            break
        }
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
        func who(_ i: Int) -> String { name(state, PlayerID(deck.players[i])) }
        switch state.phase {
        case .shuffling:
            let total = Double(1 + 2 * n)
            switch deck.phase {
            case .commit:
                return ("Shuffling… collecting key commitments (\(deck.commitments.count)/\(n))",
                        Double(deck.commitments.count) / Double(n) / total)
            case let .shuffle(turn):
                return ("Shuffling… \(who(turn)) (\(turn + 1)/\(n))", Double(1 + turn) / total)
            case let .lock(turn):
                return ("Locking the deck… \(who(turn)) (\(turn + 1)/\(n))", Double(1 + n + turn) / total)
            default:
                return ("Dealing…", 1)
            }
        case .dealing:
            let done = state.handPlayers.filter { state.acked.contains($0) }.count
            return ("Dealing hole cards… (\(done)/\(n))", Double(done) / Double(max(1, n)))
        case .flop, .turn, .river:
            guard state.boardPositions.count > state.board.count else { return (nil, nil) }
            return ("Dealing the \(state.phase.title.lowercased())…", nil)
        case .showdown:
            return ("Revealing hands…", nil)
        case .verifying:
            let done = deck.publishedKeys.count
            return ("Checking the deal… keys \(done)/\(n)", Double(done) / Double(max(1, n)))
        default:
            return (nil, nil)
        }
    }
}
