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
        case let .action(.pass, from: player):
            return try pass(by: player, in: &state)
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
        state.passed = []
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
        state.passed = []
        state.lastPlay?.wasCalled = true
        state.phase = .showdown(revealed: revealed, liar: liar, caller: caller, takesPile: taker, pileSize: pileSize)

        let callerName = name(caller, in: state), playerName = name(last.player, in: state)
        let outcome: String
        if lied {
            outcome = "\(callerName) caught \(playerName) bluffing! \(playerName) takes \(CheatText.cards(pileSize))."
        } else if state.hands[last.player]?.isEmpty == true {
            // Honest on their last cards: they win once everyone has seen the cards (at the showdown tick).
            outcome = "\(playerName) told the truth with the last cards! \(callerName) takes \(CheatText.cards(pileSize))."
        } else {
            outcome = "\(playerName) told the truth! \(callerName) takes \(CheatText.cards(pileSize))."
        }
        state.lastOutcome = outcome
        return [.haptic(.medium, players: []), .announce(outcome), .scheduleTick(after: TimeInterval(showdownSeconds))]
    }

    // MARK: I believe you

    static func pass(by player: PlayerID, in state: inout State) throws -> [GameEffect] {
        guard state.phase != .finished else { throw GameError.gameOver }
        guard state.hands[player] != nil else { throw GameError("You're not in this game") }
        // A repeated or late "I believe you" (the window already closed) is harmless: ignore it, no error toast.
        guard state.phase.challengeSeconds != nil, let last = state.lastPlay,
              !state.passed.contains(player) else { return [] }
        guard last.player != player else { throw GameError("That's your own play — wait and see!") }

        state.passed.append(player)
        if everyonePassed(state) {
            return playStands(&state, everyoneBelieved: true)
        }
        return []
    }

    // MARK: Time

    static func tick(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .challengeWindow:
            // Nobody called in time: the play stands.
            return playStands(&state, everyoneBelieved: false)

        case let .showdown(_, liar, caller, _, _):
            if liar == nil, let last = state.lastPlay, state.hands[last.player]?.isEmpty == true {
                // The challenge proved their last cards honest, and everyone has now seen it.
                let playerName = name(last.player, in: state)
                finish(&state, winner: last.player,
                       headline: "\(playerName) wins — \(name(caller, in: state)) called Cheat, but it was the truth!")
                return [.haptic(.success, players: [last.player])]
            }
            advance(&state, after: state.lastPlay?.player ?? state.turn)
            return []

        case .playing, .finished:
            // A stale timer (e.g. the window was already resolved because its player left). Nothing to do.
            return []
        }
    }

    /// The open window closed without a call: the play stands. Wins if those were the player's last cards.
    static func playStands(_ state: inout State, everyoneBelieved: Bool) -> [GameEffect] {
        guard let last = state.lastPlay else {
            // Unreachable (a window always follows a play), but never leave the table stuck.
            state.phase = .playing
            state.pendingPlay = []
            state.passed = []
            return []
        }
        state.pendingPlay = []
        state.passed = []
        let playerName = name(last.player, in: state)
        if state.hands[last.player]?.isEmpty == true {
            state.lastOutcome = everyoneBelieved
                ? "Everyone believed \(playerName) — and that was the last card!"
                : "Nobody called Cheat — \(playerName) is out of cards!"
            finish(&state, winner: last.player,
                   headline: "\(playerName) wins — nobody called Cheat on the last cards!")
            return [.haptic(.success, players: [last.player])]
        }
        state.lastOutcome = everyoneBelieved ? "Everyone believed \(playerName)." : "Nobody called Cheat on \(playerName)."
        advance(&state, after: last.player)
        return []
    }

    /// Next rank, next player after `player`'s seat, back to `.playing`.
    static func advance(_ state: inout State, after player: PlayerID?) {
        state.rank = state.rank.next
        state.turn = player.flatMap { nextPlayer(after: $0, in: state) } ?? activePlayers(state).first
        state.phase = .playing
        state.pendingPlay = []
        state.passed = []
    }

    // MARK: Leaving

    static func playerLeft(_ player: PlayerID, in state: inout State) -> [GameEffect] {
        guard state.phase != .finished, state.hands[player] != nil else { return [] }
        let leaverName = name(player, in: state)
        // Their hand leaves the game with them; the pile stays.
        state.hands[player] = nil
        state.departed.append(player)
        state.passed.removeAll { $0 == player }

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
            state.pendingPlay = []
            state.passed = []
            state.lastOutcome = "\(leaverName) left — their play stands."
            advance(&state, after: player)
        case .challengeWindow where everyonePassed(state):
            // Everyone still here already believed the play: no reason to wait out the timer.
            return playStands(&state, everyoneBelieved: true)
        default:
            // Someone else's turn, or a showdown that resolves on its own timer.
            break
        }
        return []
    }
}
