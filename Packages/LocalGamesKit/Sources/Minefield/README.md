# Minefield

An asymmetric hide-and-seek game for a call. One player hides mines and a treasure; everyone else digs, while the
hider watches where they point and tries to keep a straight face. Inspired by playing over a video call with a parent
on a business trip: one person hides the mines, the other goes looking.

| | |
| --- | --- |
| Game id | `minefield` |
| Players | 2-6 (computer opponents: 1-5, default 2) |
| Category | Party, Board |
| Symbol | `flag.2.crossed.fill` |

## Rules as implemented

- **Rounds.** Each round one player is the Planter; the order starts at a random seat and goes round the table.
  Everyone plants once; with two players, twice each (4 rounds).
- **The field.** 2 players: 6x6 with 7 mines, and the lone sweeper has 3 lives. 3-4 players: 7x7, 10 mines, 2 lives
  each. 5-6 players: 8x8, 13 mines, 2 lives each.
- **Planting** (90 s). The Planter buries exactly the mine count and one treasure (never on a mine). Tools: toggle a
  mine, hide/move the treasure, "Surprise me" (fill the rest at random), clear, lock in. Sweepers see the progress
  ("6 of 10 mines buried, treasure hidden"). When time runs out, the rest is filled at random.
- **Landing tile.** When sweeping starts the game digs one tile for free: safe, not next to the treasure (so it never
  sparkles), touching as few mines as possible.
- **Sweeping** (60 s per turn). Sweepers dig in turn, starting with the seat after the Planter. Tap a tile to point
  at it (everyone, the Planter included, sees the pointer live), tap again or press Dig to dig it. Any sweeper may
  point and flag at any time, so the table can talk it over; only the sweeper whose turn it is can dig.
  - A safe tile shows how many of its 8 neighbours are mines, and **sparkles** if the treasure is one of them.
  - A mine costs the digger a life and pays the Planter 2. A sweeper with no lives left sits the round out.
  - The treasure scores its finder 12, minus 1 for every safe tile dug this round (never below 3), and ends the round.
    The Planter scores what it lost (12 minus its value, so 1 per safe dig up to 9): holding out pays.
  - If every sweeper is out (or has left), the Planter scores 5 for keeping the treasure.
  - A sweeper with no lives left can still point and flag, to help the table talk it over.
  - A turn that times out digs the tile the sweeper was pointing at. With no pointer, the first timeout in a row just
    passes the turn; a second one in a row digs a random hidden tile for them. Once every sweeper still in has let the
    clock run out twice in a row (nobody is playing), the round ends and the Planter keeps the treasure.
- **Pencil flags** are shared with the whole table (each in its owner's colour) and cleared when the tile is dug.
- **Round over** (30 s). The whole field is shown. The next round starts when everyone taps Next round, or when the
  timer runs out. After the last round the standings appear: most points wins; ties share a place.
- **Leaving.** With fewer than two players left the game ends at once (players who left are listed as "Left the
  game"). A Planter who leaves while planting has their field finished at random; a sweeper who leaves on their turn
  passes it on; rounds a departed player would have planted are dropped.

There is no per-match settings screen in the game contract yet, so timers are always on; they are deliberately long.

## Files

| File | What it holds |
| --- | --- |
| `Minefield.swift` | Types, `GameInfo` and rules text, initial state, public/private views, result |
| `Minefield+Rules.swift` | The reducer: planting, sweeping, turns, rounds, timers, departures |
| `MinefieldBoard.swift` | `Board` (sizes by player count, neighbours) and `Tile` (encoded as one integer) |
| `MinefieldSolver.swift` | What the dug tiles prove: certain safes/mines, mine chances, treasure candidates |
| `MinefieldBot.swift` | The computer player and `BotPlayable` conformance |
| `MinefieldPresentation.swift` | Banner text, event lines, coordinates, VoiceOver labels, tile sizing (tested on Linux) |
| `MinefieldView.swift`, `MinefieldGridView.swift` | SwiftUI (iOS only): the screen, the field and its tiles |
| `MinefieldLook.swift` | The look (iOS only): wooden tray, glazed tiles, clay bed, number colours, turn line |

## Actions and views

`Action`: planting `.toggleMine`, `.hideTreasure`, `.fillRandomly`, `.clearPlan`, `.lockIn`, `.submitPlan(mines:treasure:)`
(bots); sweeping `.point(Int?)`, `.dig`, `.mark`; between rounds `.ready`.

`PublicView` carries the field as one small integer per tile (hidden until dug, everything shown once the round is
over), hits, live pointers, flags, scores aligned with `seats`, lives aligned with `sweepers`, the treasure's current
value, the last event, a `moves` token (pending digs) and a `clock` token plus `phaseDuration` (phones restart their
countdown when it changes). Flags travel as one sorted tile list per sweeper and are capped at the mine count each, so a 6-player view with
real 19-character player IDs, every pointer set and every flag used stays around 2 KB, well inside a SharePlay message.
`PrivateView` is the role plus, for the Planter only, their own mines and treasure during planting and sweeping.

Effects: announcements for the field being ready, mines, the treasure, timeouts, departures and new rounds; haptics
(error for the digger and success for the Planter on a mine, light on a safe dig, success/warning on the treasure,
medium when a role starts).

## Computer players

- **Planter:** weak bots scatter mines at random. Stronger bots guard the treasure with up to 5 of its neighbours
  (never all of them) and, from about medium, build a decoy cluster at least 3 tiles away so a patch of high numbers
  doesn't give the treasure away.
- **Sweeper:** `MinefieldSolver` (single-number rules, the subset rule, the global mine count, "the only treasure
  candidate is safe") gives certain tiles, mine chances and treasure chances from the sparkles. The bot digs the tile
  maximising `P(treasure) * value - P(mine) * cost of a hit + 1.2 * how evenly it splits the treasure candidates`.
  Lower skill adds noise to the mine chances, sometimes ignores the sparkles, and sometimes digs at random. Like a
  person it points first (the Planter sees it), then digs.
- Over 60 two-player games the expert bot beats easy 57-3; each step up the skill ladder wins more than it loses.
