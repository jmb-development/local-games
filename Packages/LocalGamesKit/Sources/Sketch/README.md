# Sketch

A draw-and-guess game built for a group call. Each round one player picks a secret word from three and draws it;
everyone else shouts guesses down the call, and the drawer taps whoever said it ("They got it!"). Typing works too:
typed guesses are matched for you, a near miss gets a private "So close!", and wrong guesses scroll past for
everyone to laugh at. The honour system suits a call (nobody has to type on a phone while talking) and the feed
keeps the banter going.

| | |
| --- | --- |
| Game id | `sketch` |
| Players | 2-8 (2 players is a co-op score attack: one team score) |
| Category | Party, kids |
| Symbol | `scribble.variable` |
| Computer players | None (guessing out loud needs people) |

## Files

| File | What it holds |
| --- | --- |
| `Sketch.swift` | The `GameDefinition`: phases, timing and scoring rules, state, actions, views, result, rules text |
| `Sketch+Rules.swift` | The reducer: actions, 1 s ticks, hints, the phase machine, departures |
| `SketchInk.swift` | Drawing data: inks, brushes, quantised `SketchPoint`, `PackedPoints` (compact Codable), `SketchStroke`, `StrokeChunk`, `SketchLimits`, Ramer-Douglas-Peucker `StrokeSimplifier`, and `SketchPage` (the host's page) |
| `SketchGuess.swift` | `GuessMatcher`: normalising, correct / close / wrong matching, hint patterns |
| `SketchWords.swift` | About 400 original, family-friendly words in three tiers (`SketchTier`) |
| `SketchPad.swift` | The drawer's local pad: strokes show at once, are batched into chunks, and merge with the host's page (undo and clear included) |
| `SketchPresentation.swift` | Display text (status line, feed lines, spoken patterns, reveal lines), tested on Linux |
| `SketchLayout.swift` | Big-screen sizes (tested on Linux): the stage cap that lets the square page fill an iPad, and the reveal drawing's size. The drawing's coordinates never depend on them |
| `SketchLook.swift` | The look (iOS only): the wooden table, the paper stack, and the two ink layers (finished strokes, redrawn only when they change, and the line in progress) |
| `SketchCanvasView.swift` | The drawer's drawing surface (the line under the finger is local state on its own layer) and the tool tray |
| `SketchView.swift`, `SketchStages.swift` | The screen and its stages (iOS only). The drawer's `SketchPad` sits in a plain class, so a moving finger never re-renders the screen |

## Rules as implemented

- Rounds: every player draws once in turn (twice with 3-4 players, three times with 2). The first drawer is chosen
  from the match seed.
- `choosing` (15 s): the drawer sees one easy, one medium and one hard word (no repeats in a match). If time runs out
  one is picked at random.
- `drawing` (75 s): guessers see the word as blanks. At half time one letter appears (words of 4+ letters), at three
  quarters a second one (7+ letters). The round ends when every guesser has it, the time runs out, or the drawer gives
  up.
- Scoring: a guesser scores 50 plus up to 50 for speed (in steps of 5) plus the tier bonus (easy 0, medium 10, hard
  20). The drawer scores 25 for the first person who gets it and 10 for each one after. Points are banked at the end
  of the round; the score strip shows them live. The drawer can take back an award tapped by mistake.
- Typed guesses: case, accents, punctuation and spaces don't matter ("Ice-Cream" = "ice cream" = "icecream"). One
  letter off (words of 4+ letters) or two (8+) is "close": only the guesser sees "So close!", the feed says "Ben is
  close!" without the text. Up to 40 guesses of up to 40 characters per player per round.
- `reveal` (until everyone taps Next, at most 20 s): the word, the drawing and who scored what, with time to laugh
  about it. Then the next drawer. Two-player team games end with a star rating (about 100 points a round is 5 stars).
- Leaving: a drawer who leaves while choosing passes the turn on; while drawing the round ends at once (the guessers
  keep their points, the drawer scores nothing for it). A guesser who leaves is simply dropped, and if everyone left
  had already got it the round ends. Leavers never draw again and stay in the standings marked "Left". Fewer than two
  players left ends the game.

## Actions and views

`Action`: `.choose(Int)`, `.ink(StrokeChunk)`, `.undo(strokeID:)`, `.clear`, `.award(PlayerID)`, `.revoke(PlayerID)`,
`.giveUp` (drawer) and `.guess(String)` (guessers).

`PublicView`: phase and its serial, round / total, drawer, seats, departures, live scores, `secondsLeft` (updated by
1 s ticks, so a reconnecting phone shows the right time), the blank pattern and tier, the newest strokes
(`liveStrokeID` marks the one in progress, `lastStrokeID` the newest id), `inkLeft`, who has solved it, the last 6
feed entries, and the round summary during the reveal. `PrivateView`: whether you are drawing, your three choices,
the word (drawer, or once you have it), the answer to your last typed guess, and the settled strokes (`page`).
`Sketch.Sheet(publicView, privateView)` puts the page back together.

Effects: a heavy haptic for the next drawer, a light one for guessers when drawing starts, success for whoever gets
it (light for the drawer), warning for a close guess or a revoked award, and announcements for departures.

## Drawing over the network

- Coordinates are fractions of a square page quantised to 0...4095 and stored as Int16 pairs. `PackedPoints` encodes
  them as one URL-safe base64 string (4 bytes per point before base64), so a stroke costs a few bytes per point in
  the JSON views.
- The drawer's phone draws locally at once and sends `.ink` chunks at most every 120 ms while the finger moves (up to
  96 points each, tiny moves skipped). The host appends to the live stroke, simplifies it in place once it passes 200
  raw points, and simplifies every finished stroke with Ramer-Douglas-Peucker (tolerance 6 units, about 0.15% of the
  page).
- The page is capped at 1,800 points and 150 strokes. When it fills, finished strokes are re-simplified with a
  growing tolerance (up to 48 units) before any ink is refused; the toolbar shows the ink running low, and undo or
  clear frees it. A test scribbles hundreds of long random strokes and checks the views stay under 16 KB (a second test
  fills the page with the maximum number of short strokes, eight players and realistic IDs), well inside one
  32 KB SharePlay message.
- Only what changed is re-sent. The host re-sends a view only when its bytes change, so the page is split: the
  public view carries the newest strokes (the one in progress plus the last few finished, up to about an eighth of
  the page and at most 200 points or 12 strokes), and the older, settled strokes ride in the private views, which
  change only when a batch of strokes settles (or on undo, clear or compaction). A chunk's update is about 1 KB
  instead of the whole drawing (up to about 11 KB) eight times a second; `testDrawingSendsOnlyWhatChanged` measures
  it. A phone that joins or reconnects gets both views, so it sees the whole page. The private view is sent before
  the public one, so a stroke that just settled can briefly be in both; `Sheet` shows the settled copy once.
- `SketchPad` merges the host's page with strokes, undos and clears still in flight, keyed by stroke id (ids rise
  through the whole match), so the drawer's picture never flickers while the host catches up.
