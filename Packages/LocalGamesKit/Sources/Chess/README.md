# Chess

Two-player chess under full FIDE rules, plus a pure-Swift engine and a computer opponent built on it.

| | |
| --- | --- |
| Game id | `chess` |
| Players | 2 (seat 0 plays White; seats are shuffled from the match seed) |
| Category | Party |
| Symbol | `checkerboard.rectangle` |

## Files

| File | What it holds |
| --- | --- |
| `ChessTypes.swift` | `PieceColor`, `PieceKind`, `Piece`, `Square` (0 = a1 … 63 = h8), `Move` (wire format: UCI text, "e7e8q") |
| `Position.swift` | The rules: 0x88 board, make/unmake, legal move generation, check, castling, en passant, promotion, FEN in/out, Zobrist hashing, repetition count, insufficient material, perft |
| `SAN.swift` | Standard Algebraic Notation out (`san(for:)`, with disambiguation and `+`/`#`) and in (`move(fromSAN:)`) |
| `Evaluation.swift` | PeSTO material + piece-square tables, tapered by game phase, bishop pair, tempo, lone-king mop-up |
| `ChessEngine.swift` | The search (`ChessEngine.bestMove`) |
| `HumanisedPlay.swift` | Skill-based move choice for bots (`ChessSkill`, `ChessEngine.humanisedMove`) |
| `ChessBot.swift` | The computer opponent (`ChessBot`, `Chess: BotPlayable`) |
| `Chess.swift` | The `GameDefinition`: state, actions, views, reducer, result, rules text |
| `ChessPresentation.swift` | Display logic (status line, captured pieces, material, move pairs, VoiceOver labels), tested on Linux |
| `ChessView.swift`, `ChessBoardView.swift`, `ChessPanels.swift` | SwiftUI (iOS only) |

## Rules as implemented

- Legal moves only: a move that leaves your own king attacked is never generated.
- Castling needs the king and rook unmoved (rights in the FEN), empty squares between, and the king not in check,
  not passing through an attacked square and not landing on one. Moving or losing a rook removes that side's right.
- En passant only on the move right after the double step. The en passant square is recorded only when an enemy pawn
  actually stands ready to capture, so repetition detection matches FIDE's "same position" definition.
- Promotion requires a piece choice (`Move.promotion`); a promotion move without one is rejected with a prompt.
- Game end: checkmate, stalemate, insufficient material (bare kings, a single minor piece, or only bishops all on one
  square colour), threefold repetition and the fifty-move rule (both automatic, no claim), resignation, draw by
  agreement, and forfeit when a player leaves.
- When the game ends on the board, the final position stays up for `Chess.finalPositionDelay` (2 s) before the result:
  the outcome is in the view at once and no action is accepted. A player leaving then brings the result at once, with
  the outcome as it was. A forfeit has its result at once too.
- Draw offers: one per player per move. Your offer stands through your own move; the opponent's next move declines it.
- No chess clock: the game contract has no per-match settings yet. If one is added, a clock fits in `State`
  (remaining time per side + `.scheduleTick`).

## Actions and views

`Action`: `.move(Move)`, `.resign`, `.offerDraw`, `.acceptDraw`, `.declineDraw`.

`PublicView` carries the position as FEN (each phone generates legal moves locally for highlighting), the seats,
whose move it is, the SAN move list (`moveNumber` is its count and is the pending-move token), the last move,
check, outcome and draw-offer state. `PrivateView` is just the player's colour.

Effects: a light / medium (capture) / heavy (check) haptic for everyone after each move, success / error for the
winner / loser on checkmate, announcements for resignations, offers and departures.

## Engine

```swift
let result = ChessEngine.bestMove(position: p, limits: .time(0.5))
result.bestMove            // Move?
result.score               // centipawns for the side to move; mates are ±(ChessEngine.mateScore − plies)
result.mateIn              // 2 = "mate in 2", -1 = "gets mated next move"
result.rootMoves           // [ScoredMove], best first
result.principalVariation  // expected line
```

- Iterative-deepening negamax alpha-beta with principal-variation search, quiescence search (captures and
  promotions, delta pruning), a 2^18-entry Zobrist transposition table (mate scores stored ply-relative),
  MVV-LVA capture ordering, two killer moves per ply, history heuristic, null-move pruning (off in pawn endings),
  late-move reductions, check extensions and mate-distance pruning. Repetitions, the fifty-move rule and dead
  material score as draws inside the search.
- `SearchLimits`: `maxDepth`, `maxTime`, `maxNodes`, `shouldStop` (polled every 2048 nodes), and
  `scoreAllRootMoves` / `rootMargin` (gives every root move a usable score so a caller can pick a near-best move).
  Cancelling the calling `Task` stops the search; the best move found so far is returned. Depth 1 always completes,
  so there is always a move.
- Stateless and `Sendable`: each call allocates its own tables (about 4 MB). It is synchronous and CPU-bound, so
  call it off the main actor:

  ```swift
  let result = await Task.detached(priority: .userInitiated) {
      ChessEngine.bestMove(position: p, limits: .time(0.5))
  }.value
  ```

- Speed (Mac, release build, `CHESS_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ChessBenchmarkTests`):
  about 4 to 5 million nodes per second; at full skill, depth 9 to 15 in at most 0.35 s per move. Recent iPhones
  are within a small factor of that, so full skill stays well under 1.5 s on device.

## Computer players

`ChessBot.swift` makes Chess `BotPlayable` (one computer opponent; play vs computer works offline). The bot:

- Sees only the views a player has. It rebuilds the position by replaying the public SAN move list from the start
  (incrementally, using `lastMove` for the newest move), so it knows the repetition history the FEN lacks, and
  falls back to the FEN if the replay ever disagrees.
- Runs `ChessEngine.humanisedMove(position:settings:using:)` off the main actor (`computesOffMainActor`), seeded
  from the bot's own `GameRNG`.
- Maps `BotSkill.level` through `ChessBot.settings(for:)`: `ChessSkill(level)` (depth, softmax temperature,
  random-move chance; table below) plus a node budget of 15,000 x 200^level (15 thousand at level 0, about
  210 thousand at 0.5, 3 million at 1) and a wall-clock cap of 0.2 + 1.0 x level seconds for slow devices.
  The node budget keeps the strength the same on every device and makes seeded games reproducible.
  Level 0 is a beginner who hangs pieces (one-ply search, 300 cp softmax, a random move one time in five);
  level 0.5 a casual club player (four plies, 75 cp softmax); level 1 the full engine, best move only (about a
  second on an iPhone). In the first eight plies every level picks among moves within a few centipawns of the
  best, so games don't repeat.
- Think time (the engine's time counts toward it): 0.35 to 0.7 s for a forced move or a plain recapture of a
  piece just taken, 0.4 to 1.1 s in the first moves, otherwise 0.6 s up to 1.4 to 2.6 s (stronger levels ponder
  longer), leaning slower when several moves score about the same. Never more than 3 s.
- Draws: accepts an offer when its score is 150 cp or more below zero, the material is dead, or the game is past
  60 plies and level (within 25 cp); otherwise it declines (explicitly, then moves, when the offer came on its
  move). From level 0.3 it offers a draw itself after 80 plies when six of its moves in a row scored within 15 cp,
  at most once every 20 plies.
- Resigns only at level 0.8 and up, after four of its moves in a row scoring 10 pawns or worse, and never while
  it is being mated (the opponent gets to deliver the mate).
- After a rejection (should not happen) it plays a random legal move from the FEN rather than repeating itself.

`ChessSkill(skill)` maps 0...1 to the search settings (`maxNodes` is nil unless set, as the bot does):

| Skill | Depth | Time | Softmax temperature | Random-move chance |
| --- | --- | --- | --- | --- |
| 0.0 | 1 | 0.10 s | 300 cp | 20% |
| 0.25 | 2 | 0.19 s | 169 cp | 10% |
| 0.5 | 4 | 0.28 s | 75 cp | 0% |
| 0.75 | 6 | 0.36 s | 19 cp | 0% |
| 0.95 to 1.0 | unlimited (time-bound) | 0.43 to 0.45 s | 0 (always best) | 0% |

The softmax weights each root move by exp((score - best) / temperature), with mate scores capped at +-2000 so a
weak player can still overlook a mate.

The screen shows a computer opponent as "Robo is thinking" (with a cpu symbol) in the banner and an animated
mark in its player bar while it chooses; the board only takes input on your move, and is drawn from Black's side
when you play Black.

## Tests

`Tests/ChessTests`: perft on the start position (to depth 4), Kiwipete (3), positions 3 (4), 4 and its mirror (3),
5 (3) and 6 (2); incremental hash/score consistency against fresh FEN parses; FEN, SAN, castling, en passant,
promotion and ending rules; mate-in-1 and mate-in-2 puzzles (each independently verified by a brute-force solver in
the test), hanging-queen and defended-pawn checks, limits and cancellation; humanised selection; the reducer
through `GameSimulator` (every illegal path, draws, resign, offers, leaving, Codable round trip); presentation text; the computer opponent (`ChessBotTests`: arena games at every level, strength scaling,
expert against a random mover, draw offers, a scripted human seat, determinism). `ChessBotTests` use a small
node budget in debug; `CHESS_BOT_TOURNAMENT=1 swift test -c release -Xswiftc -enable-testing --filter ChessBotTests`
plays a bigger tournament.
