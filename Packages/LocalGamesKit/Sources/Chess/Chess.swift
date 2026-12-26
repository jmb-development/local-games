import Foundation
import GameCore

/// Chess for two players under full FIDE rules: castling, en passant, promotion with a choice of piece,
/// checkmate, stalemate, threefold repetition, the fifty-move rule, insufficient material, resignation and
/// draw offers. Repetition and the fifty-move rule end the game automatically (no claim needed).
///
/// Rules live in `Position` (0x88 board, legal move generation, FEN, SAN); this type is the host-authoritative
/// reducer around it. The public view carries the position as FEN, so each phone works out legal moves and
/// highlights locally. `ChessEngine` (search) and `ChessEngine.humanisedMove` (skill-based choice) are the
/// building blocks for a computer opponent; see README.md.
public enum Chess: GameDefinition {
    /// How a game ended.
    public enum Outcome: Codable, Sendable, Hashable {
        case checkmate(winner: PieceColor)
        case resignation(winner: PieceColor)
        /// The other player left the game.
        case forfeit(winner: PieceColor)
        case stalemate
        case threefoldRepetition
        case fiftyMoveRule
        case insufficientMaterial
        case agreement

        /// The winning side, or nil for a draw.
        public var winner: PieceColor? {
            switch self {
            case let .checkmate(w), let .resignation(w), let .forfeit(w): return w
            default: return nil
            }
        }

        /// Short title, e.g. "Checkmate" or "Draw by repetition".
        public var title: String {
            switch self {
            case .checkmate: return "Checkmate"
            case .resignation: return "Resignation"
            case .forfeit: return "Forfeit"
            case .stalemate: return "Stalemate"
            case .threefoldRepetition: return "Draw by repetition"
            case .fiftyMoveRule: return "Draw by the fifty-move rule"
            case .insufficientMaterial: return "Draw: not enough material to mate"
            case .agreement: return "Draw agreed"
            }
        }

        /// How the winner won, for headlines: "by checkmate".
        var winPhrase: String {
            switch self {
            case .checkmate: return "by checkmate"
            case .resignation: return "by resignation"
            case .forfeit: return "by forfeit"
            default: return ""
            }
        }
    }

    public struct State: Codable, Sendable {
        public var position: Position
        /// seats[0] plays White, seats[1] plays Black.
        public var seats: [PlayerID]
        /// Every move played, in order.
        public var moves: [Move] = []
        /// The same moves in Standard Algebraic Notation.
        public var sanMoves: [String] = []
        public var outcome: Outcome?
        /// The player whose draw offer is waiting for an answer.
        public var drawOfferBy: PlayerID?
        /// Ply count at each player's last draw offer: one offer per move, so offers can't be spammed.
        public var lastOfferPly: [PlayerID: Int] = [:]
        /// Display names, so headlines never show raw IDs.
        public var names: [PlayerID: String] = [:]
        /// The final position has been up long enough (or there was none to look at): the result appears then.
        public var finished = false
    }

    public enum Action: Codable, Sendable, Hashable {
        case move(Move)
        case resign
        case offerDraw
        case acceptDraw
        case declineDraw
    }

    public struct PublicView: Codable, Sendable, Equatable {
        /// The position (board, side to move, castling, en passant, clocks).
        public var fen: String
        /// seats[0] plays White, seats[1] plays Black.
        public var seats: [PlayerID]
        /// Whose move it is (nil once the game is over).
        public var currentPlayer: PlayerID?
        /// Moves so far in SAN; its count changes with every accepted move.
        public var sanMoves: [String]
        public var lastMove: Move?
        public var inCheck: Bool
        public var outcome: Outcome?
        public var drawOfferBy: PlayerID?
        /// True when the current player may offer a draw now (one offer per move).
        public var canOfferDraw: [PlayerID: Bool]

        /// Plies played; the view's pending-move token.
        public var moveNumber: Int { sanMoves.count }

        /// The side `player` plays, if seated.
        public func color(of player: PlayerID) -> PieceColor? {
            guard let i = seats.firstIndex(of: player) else { return nil }
            return i == 0 ? .white : .black
        }

        /// Who plays `color`.
        public func player(for color: PieceColor) -> PlayerID? {
            seats.indices.contains(color.rawValue) ? seats[color.rawValue] : nil
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// The side this player plays, or nil for an onlooker.
        public var color: PieceColor?
    }

    /// How long the final position (checkmate, the winner's confetti) shows before the results screen.
    public static let finalPositionDelay: TimeInterval = 2.0

    public static let info = GameInfo(
        id: "chess",
        title: "Chess",
        tagline: "The royal game. Checkmate the king.",
        rules: """
        White moves first, then you take turns moving one piece each. Capture a piece by moving onto its square.

        Kings step one square any way. Queens slide any distance in a straight line or diagonal, rooks in straight lines, bishops on diagonals. Knights jump in an L and can hop over pieces. Pawns move straight forward one square (two on their first move) and capture one square diagonally forward.

        Special moves: castle by moving your king two squares toward a rook that hasn't moved; the rook jumps to the other side. You can't castle out of, through or into check. A pawn that has just moved two squares can be captured en passant by a pawn beside it, on the very next move only. A pawn that reaches the far side becomes a queen, rook, bishop or knight of your choice.

        If your king is attacked you're in check and must get out of it. No legal way out is checkmate, and you lose. No legal move while not in check is stalemate, a draw.

        The game is also drawn when the same position comes up three times, after fifty moves each with no capture or pawn move, or when neither side has enough pieces left to checkmate. You can offer a draw once per move, or resign.

        Tap a piece to see where it can go (dots), then tap a square, or just drag it there.
        """,
        quickStart: [
            QuickStep(symbol: "crown.fill", text: "Trap the other king so it can't get away"),
            QuickStep(symbol: "hand.tap.fill", text: "Tap a piece, then tap a dot to move it there"),
            QuickStep(symbol: "trophy.fill", text: "Checkmate the king to win"),
        ],
        symbol: "checkerboard.rectangle",
        categories: [.board],
        minPlayers: 2, maxPlayers: 2, minimumAge: 6, estimatedMinutes: 20)

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        var seats = rng.shuffled(players.map(\.id))
        // Always two seats so the view can index them; a missing opponent never gets a turn in practice.
        while seats.count < 2 { seats.append(PlayerID("empty-seat-\(seats.count)")) }
        return State(position: Position(), seats: Array(seats.prefix(2)),
                     names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
    }

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard state.outcome == nil else { throw GameError.gameOver }
            guard let seat = state.seats.firstIndex(of: player) else { throw GameError.unknownPlayer }
            let color: PieceColor = seat == 0 ? .white : .black
            switch action {
            case let .move(move):
                return try play(move, by: player, color: color, in: &state)
            case .resign:
                state.outcome = .resignation(winner: color.opponent)
                state.drawOfferBy = nil
                return [.announce("\(name(player, state)) resigned"), .scheduleTick(after: finalPositionDelay)]
            case .offerDraw:
                guard state.drawOfferBy == nil else {
                    throw GameError(state.drawOfferBy == player ? "You've already offered a draw" : "Answer their draw offer first")
                }
                guard state.lastOfferPly[player] != state.moves.count else {
                    throw GameError("You can offer a draw again after the next move")
                }
                state.drawOfferBy = player
                state.lastOfferPly[player] = state.moves.count
                return [.announce("\(name(player, state)) offers a draw"),
                        .haptic(.medium, players: state.seats.filter { $0 != player })]
            case .acceptDraw:
                guard let offer = state.drawOfferBy, offer != player else { throw GameError("There's no draw offer to accept") }
                state.outcome = .agreement
                state.drawOfferBy = nil
                return [.scheduleTick(after: finalPositionDelay)]
            case .declineDraw:
                guard let offer = state.drawOfferBy, offer != player else { throw GameError("There's no draw offer to decline") }
                state.drawOfferBy = nil
                return [.announce("\(name(player, state)) declined the draw")]
            }

        case .tick:
            // The end of the look at the final position. Any other tick is a stray one.
            if state.outcome != nil { state.finished = true }
            return []

        case let .playerLeft(player):
            guard let seat = state.seats.firstIndex(of: player) else { return [] }
            // The results come at once: after a forfeit nothing ended on the board, so there is nothing to look at
            // first. A game already decided keeps its outcome, and its result must be out before the host sees one
            // player left and calls them the winner (`HostSession.playerLeftMatch`).
            state.finished = true
            guard state.outcome == nil else { return [] }
            state.outcome = .forfeit(winner: seat == 0 ? .black : .white)
            state.drawOfferBy = nil
            return [.announce("\(name(player, state)) left the game")]
        }
    }

    private static func play(_ move: Move, by player: PlayerID, color: PieceColor,
                             in state: inout State) throws -> [GameEffect] {
        guard state.position.sideToMove == color else { throw GameError.notYourTurn }
        guard let piece = state.position.piece(at: move.from), piece.color == color else {
            throw GameError("Pick one of your own pieces")
        }
        let candidates = state.position.legalMoves().filter { $0.from == move.from && $0.to == move.to }
        if candidates.isEmpty {
            throw GameError(state.position.isInCheck ? "You must get out of check" : "That \(piece.kind.name) can't move there")
        }
        if move.promotion == nil && candidates.contains(where: { $0.promotion != nil }) {
            throw GameError("Choose a piece to promote to")
        }
        guard candidates.contains(move), let san = state.position.san(for: move) else {
            throw GameError("That move isn't allowed")
        }

        let isCapture = state.position.piece(at: move.to) != nil
            || (piece.kind == .pawn && move.from.file != move.to.file)
        state.position.play(move)
        state.moves.append(move)
        state.sanMoves.append(san)
        // Moving declines the other player's offer; your own offer stands for them to answer.
        if let offer = state.drawOfferBy, offer != player { state.drawOfferBy = nil }

        let p = state.position
        if p.isCheckmate {
            state.outcome = .checkmate(winner: color)
        } else if !p.hasLegalMove {
            state.outcome = .stalemate
        } else if p.hasInsufficientMaterial {
            state.outcome = .insufficientMaterial
        } else if p.repetitionCount >= 3 {
            state.outcome = .threefoldRepetition
        } else if p.halfmoveClock >= 100 {
            state.outcome = .fiftyMoveRule
        }
        if state.outcome != nil { state.drawOfferBy = nil }

        if case .checkmate = state.outcome { return [.haptic(.success, players: [player]),
                                                     .haptic(.error, players: state.seats.filter { $0 != player }),
                                                     .scheduleTick(after: finalPositionDelay)] }
        if state.outcome != nil { return [.haptic(.warning, players: []), .scheduleTick(after: finalPositionDelay)] }
        if p.isInCheck { return [.haptic(.heavy, players: [])] }
        return [.haptic(isCapture ? .medium : .light, players: [])]
    }

    static func name(_ player: PlayerID, _ state: State) -> String { state.names[player] ?? player.rawValue }

    public static func publicView(_ state: State) -> PublicView {
        let offers = Dictionary(state.seats.map { seat in
            (seat, state.outcome == nil && state.drawOfferBy == nil && state.lastOfferPly[seat] != state.moves.count)
        }, uniquingKeysWith: { a, _ in a })
        return PublicView(fen: state.position.fen, seats: state.seats,
                          currentPlayer: state.outcome == nil ? state.seats[state.position.sideToMove.rawValue] : nil,
                          sanMoves: state.sanMoves, lastMove: state.moves.last, inCheck: state.position.isInCheck,
                          outcome: state.outcome, drawOfferBy: state.drawOfferBy, canOfferDraw: offers)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let seat = state.seats.firstIndex(of: player) else { return PrivateView(color: nil) }
        return PrivateView(color: seat == 0 ? .white : .black)
    }

    /// Non-nil once the final position has been seen (at once when a player leaves, during that look too).
    public static func result(_ state: State) -> GameResult? {
        guard state.finished, let outcome = state.outcome else { return nil }
        let detail = { (seat: Int) in seat == 0 ? "White" : "Black" }
        if let winnerColor = outcome.winner {
            let winner = state.seats[winnerColor.rawValue]
            return GameResult(standings: state.seats.enumerated().map { i, id in
                PlayerStanding(playerID: id, rank: id == winner ? 1 : 2, detail: detail(i))
            }, headline: "\(name(winner, state)) wins \(outcome.winPhrase)")
        }
        return GameResult(standings: state.seats.enumerated().map { i, id in
            PlayerStanding(playerID: id, rank: 1, detail: detail(i))
        }, headline: outcome.title)
    }
}
