# Spoon Ball controls: the kit and where it goes

The pieces live in `BaseballControlKit.swift` (namespace `SpoonBallKit`); previews of every piece, and of the four
screens below, are in `BaseballControlKitPreviews.swift` (open either in Xcode, Canvas on).

**The idea.** Two thumbs, one job each, and the field stays the star. Everything is round. Every piece sits on the
same soft cream plate with a chalk edge, and stays quiet until a thumb is on it. The thing you press is painted
in your team's colour. Timing always uses the same three colours, picked to sit apart from both teams (Tomatoes
red, Basils green): sky blue for good, gold with a chalk edge for perfect, plum for too much. Each also has a second
cue besides colour: a chalk edge, a bigger knob, a check or a cross. Team colours never go on a timing element
(meter zones, timing rings, the gesture target). Labels are large and rounded: headline for hints and meter
captions, up to title 3 on the bases, never the 12 pt HUD caption, because the players are 6 to 8. The old
boxes are gone: the square aim pad, the bread board, the thermometer, the beige oat discs, the rounded-rectangle
Go/Back and the rotated-square runner buttons. Every play control is now drawn with the kit (see "On screen now"
below), with no dev flag: it is what the App Store build shows.

## The pieces

| Piece | What it is | Size |
|---|---|---|
| `ThumbStickFace` / `ThumbStick` | Base ring with chevrons and a glazed knob. At rest: cream knob. Held: knob in the team colour, plus an arc on the rim showing the lean. Disabled: faded. `Face` only draws (use it for a floating stick); `ThumbStick` handles its own touches through a `Binding<CGPoint>`, and always ends with `onRelease` (lifted, cancelled by the system, or disabled under the thumb) | 148 pt base |
| `ActionButton` | Round disc with a symbol and one word. Primary is painted, secondary sits on the plate. Fires on tap, or on press and release (a hold always gets its release, even on a system cancel). Optional `TimingRing`: neutral ink progress, gold window, ink tick `marks`; `ringSpan` draws the track only as far round as a meter goes, `ringInside` puts the ring just inside the disc's edge (a button with no room round it). `spoken:` gives VoiceOver the whole of a short word ("Run" says "Runner on 2nd: run to 3rd"). VoiceOver meets it as a real button (`accessibilityRepresentation`), so a disabled one reads "dimmed". Draw-only use: `showsPressed`, `.disabled` for the quiet look and `.allowsHitTesting(false)` over the caller's own touch surface | 108 / 76 pt |
| `HoldMeter` | Hold-and-release meter: `.arc` (240 degrees, with a caption in the middle), `.bar` or `.column`. `Zones.pitch(kind)` uses the host's bands | 168 x 112 arc |
| `MeterCard` / `PowerBar` | A meter where the thumb isn't: a small plate (the button's symbol and one short word, "Big" or "Now!", over the meter as a bar) shown top-right right under the scoreboard and above the Steal button while a thumb holds (`SpoonBallLayout.meterCard`). `PowerBar` is the swing's load as a bar: neutral ink fill, ink ticks, chalk knob, no zones (power isn't timed) | 96 x 60 |
| `BasePicker` / `BaseFace` | Four round bases on a round plate, joined by chalk base paths, with an optional "All" in the middle (the bases move out to keep the halo clear of it). Each base is `empty`, `waiting` (full ink, no ring, no touch yet), `live`, `best` (butter halo + star), `selected` (check) or `done`, and may carry a state `badge` (a symbol at its lower left: a runner running or waiting). `showsBest: false` packs the bases closer (no room kept for a halo). `BaseFace` draws one base only, for a caller with its own touch rules (the throw pad, which paints its live bases: `paintsLive`) | 72 pt bases (52 for runners) |
| `PitchChip` | Pill with a badge, a name and a blurb, or (`compact:`) a round disc with just the badge. When picked it's painted with an outline ring | 54 pt tall; 52 pt disc |
| `GestureTrail` | Fading stroke with a chalk edge, a fingertip, an optional dashed guide, and a target that shows waiting, hit or missed | caller's frame |
| `HintPill` | A short instruction on the plate, in headline type; `lines: 2` wraps a long one in a narrow corner | 40 pt tall (52 for two lines) |

Every touch target is at least 44 pt. VoiceOver gets labels, values and named actions: stick nudges, the meter's
zone in words, and the selected trait on picks. Dynamic Type works where there's room to grow; fixed discs cap
it and shrink the word to fit. Springs become short fades under Reduce Motion, and the plate turns solid under
Reduce Transparency.

The sizes the play layouts need (the ring round a button, the picker's spread and plate) live in plain Swift,
`SpoonBallKitGeometry` (`BaseballControlLayout.swift`), which the kit reads, so the layouts are tested on Linux with
the kit's own numbers.

## The controls, mapped (all built)

| Before | Kit piece | Where |
|---|---|---|
| Batting aim pad (zone square) + left-half drag + "Push to aim" | `ThumbStickFace` at rest in the aim spot (104 pt), and floating under the thumb anywhere on the left half (the push is `SpoonBallAimStick`'s maths: a full push crosses the zone in about 0.8 s, a half push moves two fifths as fast) + `HintPill` "Aim" for the first pitches | left thumb |
| Swing disc and its power ring | `ActionButton` primary, drawn over the whole right half (which still takes the touch): the full 108 pt Swing disc, "Let go" and pressed while loading. The power is the `MeterCard` top-right under the scoreboard (`SpoonBallSwingMeter`: a `PowerBar` with ink ticks at a tap, half and full power, "Easy" / "Big" / "Full!"; no gold, since the power isn't timed), up while the swing loads and until it has drained after the swing. It used to be a ring just inside the disc's edge, which the thumb covered (John's playtest) | right thumb (meter top-right) |
| Pitch chips (Sizzler, Swirl, Simmer) | `PitchChip(compact: 52)` x 3, a column of discs beside the aim stick | left thumb |
| Zone bread board (where to pitch) | a floating `ThumbStickFace` anywhere on the left half, pushed like the batting stick; the target and its dotted pitch preview move that way. "Aim" `HintPill` until it moves | left thumb |
| Pitching hint row | `HintPill`: the pitch and what to do ("Hold the Swirl", "Let go on the gold!", "Swirl: draw a curl"); "Throw it! 5" when time runs short (replaces the aim clock) | above the right thumb |
| Bread board's press, hold, let go + heat gauge | hold mode: `ActionButton` "Throw" (its word turns "Hold", then "Now!" in the gold), the whole right half is the button; the meter is a `HoldMeter(.bar, zones: .pitch(kind))` in the `MeterCard` top-right under the scoreboard (`SpoonBallPitchingLayout.timingMeter`, the same spot as the swing's), with "Hold" / "Good" / "Now!" / "Wild!", up while the Throw half is held. It used to be an arc round the Throw disc, under the thumb | right thumb (meter top-right) |
| (new) draw the pitch | draw mode: a plate showing the pitch's shape; the dashed guide is laid under the thumb where it lands, with a `GestureTrail` and target ring | right thumb |
| Catch disc (tap anywhere, no steering) | `ActionButton` "Catch", drawn over the tap-anywhere layer, which still takes the tap | right thumb |
| Chase Run / Catch / Dive disc | `ThumbStickFace` floating where the thumb lands (the push is `SpoonBallStick`'s maths, unchanged), and at rest a small faint face just right of the bottom-left column, under everything the follow camera follows, with a "Drag to run" `HintPill` beside it for the first two chances in a game (`SpoonBallStickCue`) + `ActionButton` Catch (primary, drawn over the right half, with its timing ring: `SpoonBallCatchRing`, gold exactly while a press is in time, which on a quick ball runs on while it waits in the glove: "Catch it now!") + Dive (secondary, its own round touch, painted butter when the run is coming up short) | left / right |
| Throw pad (1st, 2nd, 3rd, Home) | `BaseFace` x 4 on a round plate with chalk base paths: live bases painted in the team colour with a light label and a chalk ring (`paintsLive`), the best throw `.best` (breathing halo, star), `.waiting` (cream, no ring) before the pick opens, and one short pop as it opens (`SpoonBallThrowPad.openPulse`; none under Reduce Motion). The pad's own touch rules and `SpoonBallThrowPad.Layout` are unchanged | right thumb |
| Throw meter ring | still off (`Baseball.throwMeter`, John's call); its ring is unchanged and only draws if it is turned on | right thumb |
| Runner diamond + All | `BasePicker` with `centre: "All"`, 52 pt bases, `showsBest: false`. Each runner shows at the last base they touched (the batter at home, "Bat", until first): tap a base to pick the runner who was last there (the one off the bag when two share it), tap it again or All for everyone. All to begin with and again every play. A check on the picked runner (the pick follows them round the bases), a badge on a runner running (a figure) or waiting (an hourglass), the state in VoiceOver's words | left thumb |
| Run / Back | `ActionButton` Run (primary, 108, where the Swing disc sits, an arrow on) + Back (secondary, 72, an arrow back), one short word each ("Run", "Back"; "Steal" during the pitch: `RunnerButton.word`), the whole call for VoiceOver ("Runner on 2nd: run to 3rd", "All back"). The runners are live (`Baseball.LiveRunner`): Run sends the pick (or All) one base on from where they are going, a base a tap; Back sends them back to the last base they touched. Both work any time the ball is live, so a runner can be turned round and sent again. Nothing chosen: the batter runs to first, a forced runner a base, everyone else stays. Run pulses after a catch when a runner on their bag can tag up. During a steal only Run (Back never works then) | right thumb |
| Steal (before the pitch) | `ActionButton` secondary, 72, on the right edge just above the call slot (`SpoonBallLayout.stealButton`; the batter and the cocked spoon fill the upper left), only for a batter who runs their own runners (one on one: `BaseballClient.armsSteal`) with someone on base, while the pitcher gets ready. "Steal", then painted "Stay" (a tap calls it off); the runners go with the wind-up. It takes its own touch on the Swing half | right thumb |
| Runner headline ("Wait at 2nd for the catch", "Caught! Tap Run to tag up", "Out at 2nd!" as it is made, "Running to 3rd") | two-line `HintPill`: over Run and Back with the ball in play; over the picker during a steal, so the zone, the pitch and the call slot stay clear. An Out or a Safe shows only once the host has made it (the runner touched the bag, or the ball got there) | over the thumb |
| Scoreboard, turn pill, call slot, pitch note, moment cards, throw markers | not controls: unchanged | top / field |

## Screens (852 x 393 landscape; `(x)(...)` are the app's circles, `[score]` the scoreboard)

```
BATTING
+------------------------------------------------------------------+
| (x)(...)            [ turn strip ]                   [  score  ] |
|                                                           [ ^ ]  |
|                     the pitch comes in                    [ | ]  |
|              zone + the spoon's bowl ( )==               [Big]  |
|                                                     [ Strike 1 ] |
| ( Aim )                                                .-----.   |
|  .---.                                                (  SWING  ) |
| (  o  )  aim stick                                     '-----'   |
|  '---'                                                           |
+------------------------------------------------------------------+
  left thumb: move the spoon     right thumb: hold, let go (power meter top-right while held)

PITCHING: hold and let go (Easy's default)
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                      zone + target sight + dotted preview  [ | ] |
|                                                            [Now!]|
|                                         ( Let go on the gold! )  |
|           (Siz)                                                  |
| ( Aim )                                          .---.           |
|  .---.    (Swi)                                 ( THROW )        |
| (  o  )                                          '---'           |
|  '---'    (Sim)                                                  |
+------------------------------------------------------------------+
  left thumb: push to aim, tap a pitch     right thumb: hold, let go (timing meter top-right while held)

PITCHING: draw it (Pro's default)
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                      zone + target + dotted preview              |
|                                          ( Swirl: draw a curl )  |
|           (Siz)                    .-- .                         |
| ( Aim )                           (     )  guide under the thumb |
|  .---.    (Swi)                    '-. *  <- trail, fingertip    |
| (  o  )                              (o) target ring             |
|  '---'    (Sim)                                     [ plate ]    |
+------------------------------------------------------------------+
  left thumb: push to aim, tap a pitch    right thumb: draw the shape

FIELDING
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                                                  |
|                ball in the air                       .-ring-.    |
|  .---.   (floats under the thumb,                  .' .---. '.   |
| (  o->)   anywhere on the left)        ( Dive )   : ( CATCH ) :  |
|                                                    '. '---' .'   |
| [ who's up / call / pitch ]  (o) ( Drag to run )     '------'    |
+------------------------------------------------------------------+
  left thumb: run there (stick at rest: (o))   right thumb: catch or dive

FIELDING: throw
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                                   ( 2nd* )       |
| ( Throw it! )                             ( 3rd )        ( 1st ) |
|                                                   ( Home )       |
+------------------------------------------------------------------+
                                 right thumb: tap a base (* best)

RUNNING (ball in play)
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                             ( Wait at 1st for  ) |
|        ( 2nd )                               ( the catch       ) |
| ( 3rd ) (All) ( 1st*~ )                               .-----.    |
|                                   ( <- Back )        ( RUN -> )  |
|        ( Bat> )                                       '-----'    |
+------------------------------------------------------------------+
  left thumb: pick a runner by their last base   right thumb: run on a base, or back
  (* picked, ~ waiting, > running)

RUNNING (a steal, during the pitch: the batting shot's HUD round it)
+------------------------------------------------------------------+
| (x)(...)            [ turn strip ]                   [  score  ] |
| ( Tap Steal: they  )     the zone and the pitch                  |
| ( go on the pitch  )                                 [ call    ] |
|        ( 2nd )                                                   |
| ( 3rd ) (All) ( 1st )                                 .-----.    |
|        ( Bat )                                       ( STEAL  )  |
+------------------------------------------------------------------+
  left thumb: pick runners                    right thumb: steal

BATTING with my own runner on (one on one: steal before the pitch)
+------------------------------------------------------------------+
| (x)(...)            [ turn strip ]                   [  score  ] |
|                                                                  |
|                          the zone                     ( STEAL )  |
| ( Aim )                                              [ call    ] |
| .----.                                                .-----.    |
| ( () )                                               ( SWING )   |
+------------------------------------------------------------------+
  left thumb: aim                    right thumb: swing, or Steal / Stay
```

## On screen now (where each set sits, and who decides)

- Which set a phone shows is `SpoonBallControlSet.current` (batting, pitching, a throw pick with or without the
  pad, steered fielding, tap fielding, or none), tested; the runner controls come on top when
  `BaseballClient.runsRunners`.
- Places: batting `SpoonBallLayout` (the "Aim" hint is now the kit pill, 92 x 40, in the same spot as the
  pitching one), pitching `SpoonBallPitchingLayout`, the throw pad `SpoonBallThrowPad.Layout` (its `plate` is the
  round plate, 6 pt past the buttons), fielding and running `SpoonBallActionLayout`. Fielding: Catch 108 pt, 18 pt
  in from the safe corner so its ring stays on screen; Dive 76 pt to its left, 18 pt clear of the ring, its bottom
  24 pt higher; the stick at rest just right of the column, under the follow camera's box (`followFloor`).
  Running: Run 108 pt where the Swing disc sits (8 pt in); Back 72 pt to its left, its bottom 12 pt higher; the
  runner picker (174 pt) in the bottom-left column's place (the column steps aside while I run); the hint over Run
  and Back in play (as wide as the pair), over the picker during a steal. All checked on the SE, the notched and
  Dynamic Island phones (an island on either side) and a 12.9-inch iPad with its thumb-reach insets
  (`BaseballControlLayoutTests`): inside the safe area, clear of the HUD that is up and of each other; on the
  phones, in play, inside the corners the camera tests measure as kept clear (the catch disc's, the pitching pad's,
  the column's); during a steal, clear of the batting shot's HUD as my phone draws it (`watchersHUD`) and of the
  zone, the spoon ring and every pitch as the batting and plate-side shots project them at the shipped size, and of
  the bases in the steal-throw shot. Spoon Ball is landscape only (`gameOrientation(.landscape)`).
- The touch surfaces did not change: Swing and Catch are still their whole half, tap fielding the whole screen,
  Dive its own circle, the throw pad its squares with the same guards, the picker and Run and Back buttons that
  fire on the lift. The kit pieces over them only draw, so the same actions go to the host at the same moments.
- No left-handed mirroring: the controls had none before and have none now.

## On the zone (what the sticks move, and what a swing leaves)

Not controls, but what the controls are read against; drawn in `SpoonBallScene` from `SpoonBallSpoonMark`
(`BaseballSpoonMark.swift`, tested in `BaseballSwingTests`).

- **The spoon, not a ring.** The batting stick moves the spoon's bowl: a soft butter face with a butter rim on a
  dark edge, its sweet spot filled deeper inside it, and a short, fainter neck out of its left side toward the
  batter's hands. The bowl is exactly the rules' reach oval for the power loaded and the level, so it shrinks as
  the swing loads. What has to be in it is the ball's *middle*: the closing ring carries a chalk pip on the ball's
  middle, and the pip in the bowl as the ring closes is a hit. (The ball is big against the bowl at the toy scale,
  about 0.24 zone units against 0.4 x 0.36 at full power, so the old two rings overlapped on many misses; John:
  "it feels like your bat should be making contact when the circles were overlapping".)
- **After the swing.** A hit lights the part of the spoon it met for half a second: the sweet spot butter, the
  bowl chalk, or the bowl's tip or handle end. A miss dims the bowl where it was swung and leaves a soft tomato
  print of the ball with the same pip where its middle crossed; if the middle was outside the bowl, a chalk line
  runs from the bowl's edge to it (never across the bowl). No ring of light spreads over the zone any more.
- **The words.** The call slot's swing card says both parts: a miss is the timing over where the spoon was
  ("A bit early" / "Spoon too low"; "Good timing" when only the aim was off), a hit the timing over how it came
  off ("A bit early" / "Topped, 64 mph"); the call that follows keeps the timing beside the count ("Swing and a
  miss", "A bit early · 0 and 1"). One card at a time: the old one goes at once as the next sets down, so the
  call is never drawn over the swing card.
- **Pitching.** The target is a butter sight (an open ring with four ticks pointing in), and the dotted preview
  runs into its open middle, where the ball crosses the plate. The cone that hung over my own piece in my colour
  (big and blue over the pitcher in the long-lens shot) is gone: the controls and the turn strip already say whose
  turn it is.

## Fielding, crack to throw (real seconds at `pace` 0.75)

Measured over 1,500 swept contacts (real flight, Easy). Most chances are quick: a liner caught in the air is in the
glove 0.40 s after contact (half of them by 0.44 s), a grounder 0.87 to 1.1 s, a fly 1.6 to 2.4 s, a dive 0.9 to
2.3 s. Before, the catch window closed 0.3 to 0.35 s after the ball: a liner had to be caught by 0.7 s and a
grounder by 1.2 s, with the camera only just onto the play. Now:

- **Contact.** The camera cuts onto the play (toy scale) with the glove ring already on the spot; the stick
  layer and the Catch disc come up at once. On Easy the fielder jogs to the ball by themselves (every air ball
  and grounder in the sweep is reached with the stick let go; about 7 in 10 dives), so the stick is for going
  faster, and for dives.
- **The catch.** The ring on Catch closes over 1.6 s as the ball comes; a press in the beat before the window
  waits for it on Easy. A quick ball then waits in the glove, the ring still lit and the hint saying "Catch it
  now!", until 1.6 s after contact on Easy (1.3 s on Pro, `Baseball.catchReadSeconds`, `catchLate`). The catch
  counts from when the ball got there, but the throw can't go before the press, so a slow press costs throw
  time. Too early is still too early; a fly's window is unchanged. Computers time their tries on the ball as
  before, so their play is unchanged.
- **The throw.** The pad comes up 0.33 s after the glove (`steeredThrowDelay`, now for everyone) and never
  sooner than 0.93 s after contact (`earliestPick`), so the camera has the bases in the picture first. It stays
  down while nobody is running. A touch counts 0.3 s after it appears; the pick is open 1.87 s, and a person who
  hasn't picked when an out is about to slip away gets the best throw made for them.

## Notes for the branches adopting it

- The pieces only draw and report. Rules, timing windows, cameras and placement stay in the game code
  (`SpoonBallLayout`, `spoonBallThumbReach`, `SpoonBallFraming`'s keep-clear rectangles). Check every new
  arrangement against `BaseballFramingTests`.
- Fielding joystick (built): `ThumbStickFace` at the touch-down point for a floating stick, its value the
  knob's offset over the stick's reach. Use `ThumbStick` for a fixed one. Value is in the unit disc, y down.
- Batting (built): the aim stick is a floating `ThumbStickFace` like the fielding one (a fixed `ThumbStick` would
  have changed the feel: the spoon moves as fast as it is pushed, from wherever the thumb lands). Swing is
  `ActionButton("Swing", ..., size: 108, showsPressed: loading, ...)` drawn over the right half, and its power
  `MeterCard { PowerBar(value: fill, marks: SpoonBallSwingMeter.barMarks) }` top-right
  (`SpoonBallLayout.meterCard`, in `battingHUD` as "power meter", so the batting shot's framing tests keep the
  field, the runners and the cards clear of it).
- Pitching (`PitchingControls`, built): two modes, picked per phone in the lobby under "How I pitch · on this
  phone" (`SpoonBallPitchMode`, a GameCore `PhoneSetting`; stored per level, so Easy defaults to hold and Pro to
  draw until the player picks; it can also be switched mid-match from the "..." game options menu). Both throw
  the same `.pitch(Aim)`; the host and the bots don't know which. One pitch per aim (`BaseballClient.pitchSent`;
  a pause clears it, since the host may never have had the pitch).
  A Perfect or Good pitch pops "Perfect!" / "Good!" with a ring that turns gold in the hint's spot as the
  controls fade (`SpoonBallPitchPopView`). VoiceOver: the Throw button's value is the time left, announced at 5.
  Everything a person times counts real seconds whatever the game's pace: the time left (`BaseballClient.aimClock`),
  the hold (`BaseballClient.heldSeconds`), a stroke's pace (scored over `Baseball.clockRate`) and both aim sticks
  (`SpoonBallAimStick.realSeconds`: the batter's spoon and the pitcher's target move as fast in real time at any pace).
  - Hold: a hold `ActionButton` under the thumb, and `HoldMeter(value: needle, zones: .pitch(kind), style:
    .bar)` in a `MeterCard` top-right (`SpoonBallPitchingLayout.timingMeter`, in its `pieces`, and in the
    pitcher's view checks as "timing meter"), the needle from the client each frame. Let go in the gold for
    Perfect, the blue for Good; early hangs, late goes wild.
  - Draw (`SpoonBallDrawPitch`): Sizzler a quick flick up, Swirl a curl, Simmer a rainbow. The stroke is scored
    on shape, pace and finish into a release the host grades like a held one; finishing off the ring nudges the
    pitch that way (at most 0.3). The stroke is measured from where the thumb landed (the start dot), and the
    guide and ring are drawn from there too (`drawnGuide`), so what is traced on screen is what is scored; a pause
    or a mode change drops a stroke being drawn, and a mode change lets a wind-up go unthrown.
  - Places: `SpoonBallPitchingLayout`, checked in `BaseballFramingTests` on the 667, 852 and 844 phones.
- Running (built, `BaseballRunning.swift`): the runners are live. The host moves each one along its leg (from a
  spot at a moment toward a base, `LiveRunner`) every step and sends the legs in the view; every phone draws them
  with `LiveRunner.spot(at:)` on the play clock, with its own calls drawn at once (`Baseball.predicted`) and any
  disagreement glided out. Outs and Safes are made when they happen (`RunPlay.events`): a throw judged as it gets to
  its bag, a runner touching a bag with the throw still on its way. The play goes on the board once everyone stands
  on a base with the ball held (`settleLive`), not on a timer.
- Ends are covered: `ThumbStick` calls `onRelease` and a hold `ActionButton` calls its release whether the thumb
  lifts, the system cancels the touch, the control is disabled under the thumb, or it leaves the screen. A tap
  that was cancelled or disabled before the lift does not fire.
- Why frosted rather than glass: docs/ART_DIRECTION.md 5a/5b say clear glass washes out over the light kitchen.
  So the plate is a thin material under a 72% cream wash (solid cream under Reduce Transparency): translucent
  enough to feel light, opaque enough for a 6-year-old to read.
