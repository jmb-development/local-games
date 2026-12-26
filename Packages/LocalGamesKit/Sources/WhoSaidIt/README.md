# Who Said It?

A chatty guessing game made for a group call. Everyone answers the same prompt in secret, the answers come up
one at a time with no names, and everyone taps who they think wrote each one. The reveal of the writer is the
moment to talk: "wait, that was YOU?"

| | |
| --- | --- |
| Game id | `who-said-it` |
| Players | 3-8 (the palette has 8 colors). The lobby won't start it with 2; a match that somehow starts with fewer than 3 ends at once with "Who Said It? needs at least 3 players" |
| Category | Party |
| Symbol | `quote.bubble.fill` |
| Computer players | None: the game is the conversation |

## Flow

1. **Pack vote** (25 s): Catch-up, Family, Embarrassing (`spicy` in code: awkward stories and white lies, never
   explicit) or Mix (Catch-up + Family). Most votes wins and a tie goes to the milder pack (Family, Mix,
   Catch-up, Embarrassing). Embarrassing needs every player's vote. No votes means Mix.
2. **Writing** (90 s): everyone gets the same prompt and writes up to 80 characters, or taps "Stuck?" for
   three quick picks (example answers that fill the box to edit), or skips. Answers and skips can be changed until everyone is done.
3. **Guessing** (20 s per answer, at least 45 s): every answer of the round at once, shuffled and anonymous.
   Everyone picks a writer for each card they didn't write (their own is marked "Yours"). Nobody is revealed
   until guessing ends, so a reveal never narrows down the next answer (wire version 2; version 1 guessed and
   revealed one answer at a time). Identical answers (ignoring case, spacing and punctuation) are one card with
   several writers: picking any of them is right, each writer scores for everyone fooled, and the reveal says
   "Jinx!".
4. **Reveals**, one answer at a time (each until everyone taps Next; a 90 s backstop so a story is never cut off):
   who wrote it, how everyone guessed, the points (added to the scores as each answer is revealed), and a
   question to get people talking. The host scores a reveal as it starts; each phone holds the points and its haptic
   back until its screen has shown the writer, about 1.3 s in, so neither gives the answer away.
5. **Round summary** (20 s, or Next) between rounds. Rounds: 4 with 3 players, 3 with 4-5, 2 with 6-8.
6. **Final scores** (2.5 s) after the last round, then the results screen.

Every phase ends early once all players still in the game have acted. A round with fewer than 2 answers is
skipped with a toast.

## Scoring

- Right guess: +2 (`Points.correctGuess`).
- Writer: +1 per player who guessed someone else (`Points.perPlayerFooled`). A missing guess fools nobody.

## Players leaving

- Their pack vote, answer, guess and Next tap are dropped; guesses that pointed at them are handed back.
- Their answers still waiting to be guessed are dropped (nobody could ask them about it). If the answer on screen
  is theirs, the game moves to the next answer.
- Below 3 players the match ends with the scores so far ("Too few players left"). Over the final scores it brings the
  results at once, unchanged.

## Text safety

`AnswerText.sanitize` runs on the host for every submission: control characters and line breaks become single
spaces, bidirectional overrides, the byte order mark and private-use code points are dropped, whitespace is
collapsed and trimmed, and the result is capped at 80 characters and 1,000 UTF-8 bytes (so a character stacked with
combining marks can't bloat the views). The text field applies `AnswerText.limit` while typing.

## Views and SharePlay

The public view carries only the current prompt, the current anonymous answer (or reveal), who has acted, and
seat-order scores: well under 2 KB. The private view carries the player's own answer, the three quick picks while
writing, whether the answer on screen is theirs, and their guess.

## Files

| File | What it holds |
| --- | --- |
| `WhoSaidIt.swift` | Model, actions, views, rules text, result |
| `WhoSaidIt+Rules.swift` | The reducer: validation, timers, phase changes, scoring, departures |
| `AnswerText.swift` | Answer sanitising |
| `Prompts.swift` | About 300 original prompts with three quick picks each, in three packs |
| `WhoSaidItPresentation.swift` | Banner text, reveal headlines, leaderboard, badges, VoiceOver text (tested on Linux) |
| `WhoSaidItLook.swift` | The look (iOS only): the wooden table, index cards, plates, the status line and the "who is done" row |
| `WhoSaidItView.swift`, `WhoSaidItStages.swift` | SwiftUI (iOS only): the screen, the answer box (wraps, Return sends, opens by itself for a new prompt) and the stages, including the reveal (picks land on the players picked, then the writer's tile lifts) |
