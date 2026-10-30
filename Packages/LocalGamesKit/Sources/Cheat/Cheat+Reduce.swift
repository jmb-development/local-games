import Foundation
import GameCore
import Cards

extension Cheat {
    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.play(cards), from: player):
            return try play(cards, by: player, in: &state)
        case let .action(.callCheat, from: player):
            return try callCheat(by: player, in: &state)
        case .tick:
            return tick(&state)
        case let .playerLeft(player):
            return playerLeft(player, in: &state)
        }
    }

    // MARK: Play

    static func play(_ cards: [Card], by player: PlayerID, in state: inout State) throws -> [GameEffect] {
        // Validate…
        guard state.phase != .finished else { throw GameError.gameOver }
        guard let hand = state.hands[player] else { throw GameError("You're not in this game") }
        switch state.phase {
        case .challengeWindow:
            throw GameError("Hang on — the others can still call Cheat!")
        case .showdown:
            throw GameError("Hang on — the cards are being turned over")
        case .playing, .finished:
            break
        }
        guard state.turn == player else {
            if let turn = state.turn { throw GameError("It's \(name(turn, in: state))'s turn") }
            throw GameError.notYourTurn
        }
        guard !cards.isEmpty else { throw GameError("Pick at least one card to play") }
        guard cards.count <= maxCardsPerPlay else { throw GameError("You can play at most \(maxCardsPerPlay) cards") }
        guard cards.hasUniqueCards else { throw GameError("You can't play the same card twice") }
        guard hand.contains(allOf: cards) else { throw GameError("You don't have those cards") }

        // …then mutate.
        state.hands[player] = hand.removing(cards)
        state.pile.append(contentsOf: cards)
        state.pendingPlay = cards
        state.playCount += 1
        state.lastPlay = LastPlay(player: player, count: cards.count, rank: state.rank, wasCalled: false,
                                  number: state.playCount)
        state.lastOutcome = nil
        state.phase = .challengeWindow(seconds: challengeSeconds)
        return [.scheduleTick(after: TimeInterval(challengeSeconds))]
    }

    // MARK: Call Cheat

    static func callCheat(by caller: PlayerID, in state: inout State) throws -> [GameEffect] {
        // Validate…
        guard state.phase != .finished else { throw GameError.gameOver }
        guard state.hands[caller] != nil else { throw GameError("You're not in this game") }
        if let showdown = state.phase.showdown {
            throw GameError(showdown.caller == caller
                            ? "You already called Cheat"
                            : "Too late — \(name(showdown.caller, in: state)) called Cheat first!")
        }
        guard state.phase.challengeSeconds != nil, let last = state.lastPlay else {
            throw GameError("There's nothing to call Cheat on right now")
        }
        guard last.player != caller else { throw GameError("You can't call Cheat on your own play") }

        // …then mutate.
        let revealed = state.pendingPlay
        let lied = revealed.contains { $0.rank != last.rank }
        let liar: PlayerID? = lied ? last.player : nil
        let taker = liar ?? caller
        let pileSize = state.pile.count
        // Both the player being judged and the caller are still seated (a departure resolves the window first).
        state.hands[taker]?.append(contentsOf: state.pile)
        state.pile = []
        state.pendingPlay = []
        state.lastPlay?.wasCalled = true
        state.phase = .showdown(revealed: revealed, liar: liar, caller: caller, takesPile: taker, pileSize: pileSize)

        let callerName = name(caller, in: state), playerName = name(last.player, in: state)
        let outcome = lied
            ? "\(callerName) caught \(playerName) bluffing! \(playerName) takes \(CheatText.cards(pileSize))."
            : "\(playerName) told the truth! \(callerName) takes \(CheatText.cards(pileSize))."
        state.lastOutcome = outcome

        var effects: [GameEffect] = [.haptic(.medium, players: []), .announce(outcome)]
        if !lied, state.hands[last.player]?.isEmpty == true {
            // Honest on their last cards: the play survived, so they win right away.
            finish(&state, winner: last.player,
                   headline: "\(playerName) wins — \(callerName) called Cheat, but it was the truth!")
            effects.append(.haptic(.success, players: [last.player]))
        } else {
            effects.append(.scheduleTick(after: TimeInterval(showdownSeconds)))
        }
        return effects
    }

    // MARK: Time

    static func tick(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .challengeWindow:
            // Nobody called: the play stands.
            guard let last = state.lastPlay else {
                state.phase = .playing
                return []
            }
            state.pendingPlay = []
            let playerName = name(last.player, in: state)
            if state.hands[last.player]?.isEmpty == true {
                state.lastOutcome = "Nobody called Cheat — \(playerName) is out of cards!"
                finish(&state, winner: last.player,
                       headline: "\(playerName) wins — nobody called Cheat on the last cards!")
                return [.haptic(.success, players: [last.player])]
            }
            state.lastOutcome = "Nobody called Cheat on \(playerName)."
            advance(&state, after: last.player)
            return []

        case .showdown:
            advance(&state, after: state.lastPlay?.player ?? state.turn)
            return []

        case .playing, .finished:
            // A stale timer (e.g. the window was already resolved because its player left). Nothing to do.
            return []
        }
    }

    /// Next rank, next player after `player`'s seat, back to `.playing`.
    static func advance(_ state: inout State, after player: PlayerID?) {
        state.rank = state.rank.next
        state.turn = player.flatMap { nextPlayer(after: $0, in: state) } ?? activePlayers(state).first
        state.phase = .playing
        state.pendingPlay = []
    }

    // MARK: Leaving

    static func playerLeft(_ player: PlayerID, in state: inout State) -> [GameEffect] {
        guard state.phase != .finished, state.hands[player] != nil else { return [] }
        let leaverName = name(player, in: state)
        // Their hand leaves the game with them; the pile stays.
        state.hands[player] = nil
        state.departed.append(player)

        let remaining = activePlayers(state)
        if remaining.count <= 1 {
            if let last = remaining.first {
                finish(&state, winner: last, headline: "\(name(last, in: state)) wins — everyone else left!")
                return [.haptic(.success, players: [last])]
            }
            finish(&state, winner: nil, headline: "Everyone left the game")
            return []
        }

        switch state.phase {
        case .playing where state.turn == player:
            // Their turn: the next player plays the same rank.
            state.turn = nextPlayer(after: player, in: state)
            if let next = state.turn {
                state.lastOutcome = "\(leaverName) left — \(name(next, in: state)) plays \(state.rank.pluralName) instead."
            }
        case .challengeWindow where state.lastPlay?.player == player:
            // Their play was waiting for a challenge: it stands.
            state.lastOutcome = "\(leaverName) left — their play stands."
            advance(&state, after: player)
        default:
            // Someone else's turn, or a showdown that resolves on its own timer.
            break
        }
        return []
    }
}
