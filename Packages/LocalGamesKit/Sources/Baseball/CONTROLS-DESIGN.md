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
| `MeterCard` | A meter where the thumb isn't: a plate with the button's symbol and one short word ("Now!") over the meter, shown while a thumb holds. The pitch's is big (`SpoonBallPitchingLayout.timingMeter`: a `HoldMeter` bar with a 30 pt track, `pointer: true` for a gold arrow at the window and a tall needle instead of the knob). (The swing's `PowerBar` is gone with the hold-to-load swing) | 176 x 128 |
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
| Batting aim pad (zone square) + left-half drag + "Push to aim" | `ThumbStickFace` at rest in the aim spot (104 pt), and floating under the thumb anywhere on the left half. A position stick (`SpoonBallAimStick.spot`): the stick's middle is the zone's middle, a full push its edge and a little more (1.15 zone units), eased over 0.045 s; let go, the spoon stays; each pitch starts it in the middle; from the swing it is frozen until the next pitch. (It was a speed stick: in John's video it overshot small corrections, left the zone and started the next pitch on the plate.) + `HintPill` "Aim" for the first pitches | left thumb |
| Swing disc (was: and its power meter) | `ActionButton` primary, 92 pt, in the bottom-right corner (`SpoonBallLayout.swingDisc`), drawn over the right half (which still takes the touch outside Power and Toggle bunt). One tap is a normal swing, timed by the thumb going down: no hold, no power meter (John: "the swing meter feels a bit slow ... focus on the timing"). Greyed until the pitch is on its way, so a press before it visibly does nothing, and greyed (no swing) while Toggle bunt is on | right thumb |
| Power, and Toggle bunt (Nov 24) | John: "power and normal swings the same size, and bunt to say 'Toggle bunt' and be up kind of near where Steal is (and if bunt is toggled on the normal swing buttons grey out), so it's just 2 decently sized buttons". **Power**: `ActionButton` secondary (cream plate, the bolt in the team colour), 92 pt like Swing, just left of it on the same bottom line, 8 pt apart (`SpoonBallLayout.powerButton`; SE x 467 to 559, Swing 567 to 659, both y 275 to 367). Its own touch, acting as the thumb goes down: a power swing timed exactly as Swing's (held before the pitch is on its way, the spoon on the zone shows Power's bowl, `BaseballClient.pressSwing`). 92 and not bigger: at 96 the SE's Power stood over the spoon's low-outside reach and the low outside Simmer in the plate-side shot (`BaseballFramingTests`). **Toggle bunt**: `SpoonBallKit.TogglePill` (156 x 46, a capsule with a small switch: off cream with the knob left; on painted in the team colour, knob right with a check), on the right edge 12 pt over the swings, inside the old call slot and just under Steal (`SpoonBallLayout.buntToggle`; SE x 499 to 655, y 217 to 263; Steal y 135 to 207). On: squared round (the spoon on the zone the bunt's wide level one, "Bunting" in the turn strip and the top slot), Swing and Power greyed and taking no tap (`BaseballClient.swingsLive`, `swing(kind:)` returns nil); the bunt goes by itself as the ball arrives if the ball's middle is on the spoon, otherwise the spoon pulls back for a take (unchanged, `takeIfPassed`). Off: the swings are back. It stays on from pitch to pitch for the at-bat and is off at the next at-bat (a 0-0 count, or someone else batting): a toggle that undid itself every pitch would be a button again, and the greyed swings say it is on at every pitch. Purely on the batter's phone: the bunt goes to the host as before (`k: b`), no wire change. VoiceOver: a toggle, "Toggle bunt", On or Off; the right half's actions "Power swing" and "Turn bunt on/off" | right thumb |
| Pitch chips (Sizzler, Swirl, Simmer) | `PitchChip(compact: 52)` x 3, a column of discs beside the aim stick | left thumb |
| Zone bread board (where to pitch) | a floating `ThumbStickFace` anywhere on the left half, pushed like the batting stick; the target and its dotted pitch preview move that way. "Aim" `HintPill` until it moves | left thumb |
| Pitching hint row | `HintPill`: the pitch and what to do ("Hold the Swirl", "Let go on the gold!", "Swirl: draw a curl") | above the right thumb |
| Pitching countdown | `HintPill` "Throw it! 5" when time runs short (replaces the aim clock); it sat in the hint over Throw, under the right thumb, and John never saw it | the top slot |
| Bread board's press, hold, let go + heat gauge | hold mode: `ActionButton` "Throw" (its word turns "Hold", then "Now!" in the gold), the whole right half is the button; the meter is a big `MeterCard` top-right under the scoreboard, as wide as it and down to just above the hint (`SpoonBallPitchingLayout.timingMeter`, 176 x 128): the word in large title type ("Hold" / "Good" / "Now!" / "Wild!") over a `HoldMeter(.bar, zones: .pitch(kind), trackWidth: 30, pointer: true)`: a fat track with the blue, the gold (chalk-edged) and the plum, a gold arrow pointing at the gold, and a tall needle that never hides it. Up while the Throw half is held. Everything the pitcher watches is left of it (the batter's right edge x 456 on the SE, the card's left 479). It used to be an arc round the Throw disc, under the thumb, then a 96 x 60 card ("so small", John) | right thumb (meter top-right) |
| (new) draw the pitch | draw mode: a plate showing the pitch's shape; the dashed guide is laid under the thumb where it lands, with a `GestureTrail` and target ring | right thumb |
| Catch disc (tap anywhere, no steering) | `ActionButton` "Catch", drawn over the tap-anywhere layer, which still takes the tap | right thumb |
| Chase Run / Catch / Dive disc | `ThumbStickFace` floating where the thumb lands (the push is `SpoonBallStick`'s maths, unchanged), and at rest a faint 104 pt face in the bottom-left corner where the batting stick rests (the column steps aside while my side fields), with a "Drag to run" `HintPill` over it for the first two chances in a game (`SpoonBallStickCue`) + one `ActionButton` (primary, drawn over the right half), shown only as Dive (butter, a falling figure, a firm tap as it appears, with its timing ring `SpoonBallCatchRing`) when the run is coming up just short and a dive would cover it (`BaseballClient.diveIsTheTry`, `Baseball.diveIsTheTry`); the press is the dive (`rightThumbPress`). There is no Catch to press: a routine ball is caught by itself (see "After the Nov 23 playtest" below) | left / right |
| Throw pad (1st, 2nd, 3rd, Home) | `BaseFace` x 4 on a round plate with chalk base paths: live bases painted in the team colour with a light label and a chalk ring (`paintsLive`), the best throw `.best` (breathing halo, star), `.waiting` (cream, no ring) before the pick opens, and one short pop as it opens (`SpoonBallThrowPad.openPulse`; none under Reduce Motion). On a live play it is up whenever the ball is in my fielder's hand (the catch, or the pick-up of a loose ball) and anyone is on the bases, and every base takes the throw (`takesThrow`); the star only where a throw would get someone. The pad's own touch rules and `SpoonBallThrowPad.Layout` are unchanged | right thumb |
| Throw meter ring | still off (`Baseball.throwMeter`, John's call); its ring is unchanged and only draws if it is turned on | right thumb |
| Runner diamond + All | `BasePicker` with `centre: "All"`, 52 pt bases, `showsBest: false`. Each base is the button for the runner who started the play there (the batter at home, "Bat"), for the whole play: the bases never relabel, so the button under the thumb never changes who it is for (John's Nov 21 playtest: Bat turned into 1st and 2nd into 3rd mid-decision). Every runner still running the bases is one dot on the chalk base path where they really are, on a bag too, moving with them every frame (`BaseballClient.runnerDots`, the scene's own live legs on the play clock; during a steal the stealers on the pitch clock), drawn as plain views laid out each frame (the Canvas they were drawn in before stood still between the host's runner events): ink with a chalk ring, a small chalk chevron the way they run (pointing back on a Back), the runner the buttons are for painted in the team colour and a size bigger. Nothing picked by hand, Run and Back are for the **focus runner** (`BaseballClient.focusRunner`): the lead runner who still has a decision and is not committed (past halfway home on the way there), kept while they qualify. Tap a base to pick its runner by hand (a check), again to let go (back to the focus runner); All in the middle for everyone (again: back to the focus runner). A badge on a runner running (a figure) or waiting (an hourglass), the state in VoiceOver's words. On the field every runner stands in a team ring and the base they are going for glows butter; a runner of mine between bases whom the camera has left out gets a small team-colour arrow at the screen's edge pointing at them, with the base they are going for on it, gone once they are in the picture or on a base (`RunnerEdgeArrows`, `SpoonBallRunnerEdge`; kept out of the thumbs' corners, the app's circles and the scoreboard) | left thumb |
| Run / Back | `ActionButton` Run (primary, 108, where the Swing disc sits, an arrow on) + Back (secondary, 72, an arrow back), each naming the bag for the runner they are for (`RunnerButton.word`): Run "Send to 3rd", "Send home" ("Run" for All, "Steal" during the pitch, "Go!" on a tag-up); Back the nearest safe bag (`Baseball.holdChoice`, `RunnerHold`): "Hold 2nd" for a runner on a bag (it also stops auto running sending them, so it is live only while auto has them) or just rounding it (back on it at once, `roundStep`), "Back to 2nd" short of halfway, "Stop at 3rd" past halfway when third is safe; if only one of the two bags is safe, that one; neither, the nearer ("Back" for All, the old rule: the last base touched). VoiceOver hears the whole call ("Runner on 2nd: send to 3rd"). A throw already on its way to the bag Run would send them to ("Throw coming to 3rd!"), or a bag they would be beaten to (auto running's own judgement, `liveRunMargin`: "Too far to 3rd!"), turns Run quiet with a warning sign (a tap still sends them). The runners are live (`Baseball.LiveRunner`): Run sends them one base on from where they are going, a base a tap. Both work any time the ball is live, and only then (`runCallsOpen`). Nothing chosen and no tap: auto running. Tag-ups: while a fly is up and the runners wait on their bags, Run is quiet (on the plate, an hourglass: `RunnerButton.waiting`; a tap still sends them, early); the moment the fly is caught it turns butter, says "Go!", pulses and gives a firm tap, and the base ahead glows on the field (`DrawnRunner.lit`). During a steal only Run (Back never works then) | right thumb |
| Steal (before the pitch) | `ActionButton` secondary, 72, on the right edge just above Toggle bunt, in the space over the swing buttons (`SpoonBallLayout.stealButton`; the batter and the cocked spoon fill the upper left), only for a batter who runs their own runners (one on one: `BaseballClient.armsSteal`) with someone on base, while the pitcher gets ready. "Steal", then painted "Stay" (a tap calls it off); the runners go with the wind-up. It takes its own touch on the Swing half It takes no tap for its first second (`stealArmQuietSeconds`), so a thumb still on Run or Back as the play ends doesn't call a steal. | right thumb |
| Runner headline ("Wait at 2nd for the catch", "Caught! Tap Go!", "Left too soon! Back to 2nd" for a runner off the bag at the catch, "Out at 2nd!" as it is made, "Throw coming to 3rd!" for the runner the buttons are for, "Running to 3rd" with one runner on, "Runner home, batter to 2nd" with more) | two-line `HintPill`: over Run and Back with the ball in play, and the same words up top in the top slot (the thumbs cover the bottom corners: the pad is a glance-down aid); over the picker during a steal, so the zone, the pitch and the call slot stay clear. An Out or a Safe shows only once the host has made it (the runner touched the bag, or the ball got there) | over the thumb, and up top |
| Scoreboard, turn pill, call slot, pitch note, moment cards, throw markers | not controls. While my side fields a ball in play the bottom-left column (turn pill, call slot, pitch note) steps aside for the fielding stick, and the call slot's card becomes the play line in the top slot (`SpoonBallPlayLine`, below) | top / field |

## Screens (852 x 393 landscape; `(x)(...)` are the app's circles, `[score]` the scoreboard)

```
BATTING
+------------------------------------------------------------------+
| (x)(...)   ( You  Your swing  | Sam  Pitching )        [  score  ] |
|                                                                  |
|                     the pitch comes in (a ring round the ball)   |
|              zone + the spoon: bowl ( )== neck                   |
|                                                                  |
|                                                  ( o= Toggle bunt )|
| ( Aim )                                        .-----.  .-----.  |
|  .---.                                        ( POWER )( SWING ) |
| (  o  )  aim stick                             '-----'  '-----'  |
|  '---'                                                           |
+------------------------------------------------------------------+
  left thumb: where the spoon is    right thumb: tap Swing or Power as the ball arrives; Toggle bunt (over them)
  squares round for the at-bat and greys both swings out
  top slot: the turn strip; for a moment after my swing the swing card (over it, a little taller), then the call

PITCHING: hold and let go (Easy's default)
+------------------------------------------------------------------+
| (x)(...)       ( Throw it! 4 )                       [  score  ] |
|                                                  [    NOW!     ] |
|                      zone + target sight + dotted  [     v       ] |
|                      preview, batter beside it   [====#|##==== ] |
|                                         ( Let go on the gold! )  |
|           (Siz)                                                  |
| ( Aim )                                          .---.           |
|  .---.    (Swi)                                 ( THROW )        |
| (  o  )                                          '---'           |
|  '---'    (Sim)                                                  |
+------------------------------------------------------------------+
  left thumb: push to aim, tap a pitch     right thumb: hold, let go (the big timing meter top-right while held:
  the word, a gold arrow (v) over the ink-edged gold (##), the thick ink needle (|)); the countdown, and once
  thrown how the pitch came out ("Swirl, Perfect"), in the top slot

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
| (x)(...)      ( Run to the glove )                   [  score  ] |
|                                                                  |
|                ball in the air                       .-ring-.    |
| ( Drag to run )                                    .' .---. '.   |
|  .---.   (floats under the thumb,                 : ( CATCH ) :  |
| (  o  )   anywhere on the left)                    '. '---' .'   |
|  '---'                                               '------'    |
+------------------------------------------------------------------+
  left thumb: run there (stick at rest: (o))   right thumb: Catch, which says DIVE when you're just short
  (the play line up top: what to do, or why there is nothing to press, then the call)

FIELDING: throw
+------------------------------------------------------------------+
| (x)(...)      ( Throw! Tap a base )                  [  score  ] |
|                                                   ( 2nd* )       |
|                                           ( 3rd )        ( 1st ) |
|                                                   ( Home )       |
+------------------------------------------------------------------+
                                 right thumb: tap a base (* best)

RUNNING (ball in play)
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                             ( Wait at 1st for  ) |
|        ( 2nd )                               ( the catch       ) |
| ( 3rd ) (All) ( 1st*~ )                               .-----.    |
|                                ( <- Hold 1st )  ( Send to 2nd )  |
|        ( Bat> )                                       '-----'    |
+------------------------------------------------------------------+
  left thumb: pick a runner by where they started   right thumb: send on a base, or the nearest safe bag
  (* the runner the buttons are for, ~ waiting, > running; a dot on the path for each runner)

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
| ( Aim )                                        ( o= Toggle bunt )|
| .----.                                         .-----.  .-----.  |
| ( () )                                        ( POWER )( SWING ) |
+------------------------------------------------------------------+
  left thumb: aim                    right thumb: swing, or Steal / Stay, or Toggle bunt
```

## On screen now (where each set sits, and who decides)

- Which set a phone shows is `SpoonBallControlSet.current` (batting, pitching, a throw pick with or without the
  pad, steered fielding, tap fielding, or none), tested; the runner controls come on top when
  `BaseballClient.runsRunners`.
- Places: batting `SpoonBallLayout` (the "Aim" hint is now the kit pill, 92 x 40, in the same spot as the
  pitching one), pitching `SpoonBallPitchingLayout`, the throw pad `SpoonBallThrowPad.Layout` (its `plate` is the
  round plate, 6 pt past the buttons), fielding and running `SpoonBallActionLayout`. Fielding: Catch 108 pt, 18 pt
  in from the safe corner so its ring stays on screen (Dive takes its place, never a second button); the stick at
  rest where the batting stick rests (104 pt, bottom-left), "Drag to run" where the batting "Aim" sits; the play
  line in the top slot (`SpoonBallLayout.topSlot`).
  Running: Run 108 pt where the Swing disc sits (8 pt in); Back 72 pt to its left, its bottom 12 pt higher; the
  runner picker (174 pt) in the bottom-left column's place (the column steps aside while I run); the hint over Run
  and Back in play (as wide as the pair), over the picker during a steal. All checked on the SE, the notched and
  Dynamic Island phones (an island on either side) and a 12.9-inch iPad with its thumb-reach insets
  (`BaseballControlLayoutTests`): inside the safe area, clear of the HUD that is up and of each other; on the
  phones, in play, inside the corners the camera tests measure as kept clear (the catch disc's, the pitching pad's,
  the column's); during a steal, clear of the batting shot's HUD as my phone draws it (`watchersHUD`) and of the
  zone, the spoon ring and every pitch as the batting and plate-side shots project them at the shipped size, and of
  the bases in the steal-throw shot. Spoon Ball is landscape only (`gameOrientation(.landscape)`).
- The touch surfaces did not change: Swing and Catch are still their whole half (a press there dives when the
  button says Dive), tap fielding the whole screen, the throw pad its squares with the same guards, the picker and Run and Back buttons that
  fire on the lift. The kit pieces over them only draw, so the same actions go to the host at the same moments.
- No left-handed mirroring: the controls had none before and have none now.

## On the zone (what the sticks move, and what a swing leaves)

Not controls, but what the controls are read against; drawn in `SpoonBallScene` from `SpoonBallSpoonMark`
(`BaseballSpoonMark.swift`, tested in `BaseballSwingTests`).

- **The spoon, not a ring.** The batting stick moves the spoon: a soft butter bowl with a butter rim on a dark
  edge, its sweet spot filled deeper inside it, and a short, fainter neck out of its left side toward the
  batter's hands. Bowl and neck are exactly the rules' hit area (`Baseball.reachRadii`, `Baseball.neckHit`) for
  the swing shown and the level: Swing's bowl (0.5 x 0.45 zone units on Easy), Power's smaller one (0.8 of it),
  the bunt's wide, flat one (1.5 x 1.05 of it: the spoon held level), changing the moment a thumb is on Power or the batter squares to bunt.
  The bowl is a clean hit (the sweet spot Perfect); the neck (0.75 of the bowl's half-width long, 0.3 of its
  half-height either way) is ticked foul, Off the handle (never a miss); past the tip is a miss. A ball whose middle
  is just off the bowl but with half of itself still over it is met on the bowl's edge (`Baseball.ballOverlap`, 0.12
  zone units all round, half the drawn tomato at the plate; since Nov 23): weak, and off the top or bottom edge a
  foul. What has to be on it is the
  ball's *middle*: a thick, dark-edged chalk ring sits round the ball as this camera sees it all the way in
  (projected along the eye's line onto the zone's plane; it used to sit at the ball's zone position, well above or
  beside the ball until the last quarter-second) and closes onto the ball, its inner edge on the ball's edge as it crosses, carrying a chalk pip
  on its middle; the pip on the spoon as the ring closes is a hit. (John: "it feels like your bat should be making
  contact when the circles were overlapping"; "the spoon probably needs some sort of bat-like hit box".)
- **After the swing.** A hit lights the part of the spoon it met for half a second: the sweet spot butter, the
  bowl chalk, or the bowl's tip or handle end. A miss dims the bowl where it was swung and leaves a soft tomato
  print of the ball with the same pip where its middle crossed; if the middle was outside the bowl, a chalk line
  runs from the bowl's edge to it (never across the bowl). No ring of light spreads over the zone any more.
- **The words: the swing card, top-centre** (`SpoonBallSwingCard`, `SpoonBallLayout.swingCard`). After my swing a
  two-line card goes in the turn strip's place (beside the scoreboard, 330 x 54, a little taller than it; SE x 141
  to 471, y 4 to 58; not the whole top slot, whose left end the spoon aimed high and far reaches) for 1.5 s from
  the tap, in whichever shot is up: over the field too once the camera cuts to a ball in play. For that moment it
  may cover the centre fielder or the spoon's follow-through, so it is not one of `battingHUD`'s rectangles. Both parts: a miss is the timing over where the spoon was
  ("A bit early" / "Spoon too low"; "Good timing" when only the aim was off), a hit the timing over how it came
  off, naming where on the spoon it met when that is what made it ("Good timing" / "Top of the spoon: pop-up,
  58 mph", "Off the handle", "Bottom of the spoon: grounder"; else "Sweet spot" or "Solid"), and the swing
  ("Perfect power", "Good bunt"). Only the home run banner outranks it; a toast waits for it. Then the call
  takes the top slot in the batting shot, in the turn strip's place, keeping the timing beside the count ("Swing
  and a miss · A bit early · 0 and 1"); so do "Bunting: put the spoon on the ball" while squared and, for the first
  pitches, "Tap a swing as the ball arrives". The turn strip is back once nothing else is. **Thumb rule** (John's
  thumbs cover the bottom corners): nothing to read sits there in the batting phase. The swing card used to be in a
  call slot just over the Swing disc, under the right thumb, for half a second before the call replaced it (losing
  the spoon's part), never showed on a ball in play (the camera cut to the field 0.25 s after contact), and the
  field shot's column put a home run's card under the left thumb; my own swing is no longer in that column. (Left
  as they were: the one-word "Aim" pill over the resting stick for the first pitches, and the field shot's
  bottom-left column for the batting side, which steps aside while I run my runners.)
- **When "ring closed" is.** The closing ring's inner edge sits on the ball's drawn edge exactly as it crosses the
  plate (the moment judged Perfect) and not before, the gap between them closing at a steady rate
  (`SpoonBallFraming.closingRingRadius(depth:ball:)`, the ball as the camera sees it on the ring's plane). The old
  ring closed linearly to the ball's plate size while the ball loomed (4.9 to 13.5 pt across on the SE in the last
  quarter-second), so its inner edge met the ball 28 to 48 ms early (3.5 to 4 % of the flight) and the gap shrank
  fastest at the end: it looked shut early. John's 15 swings (not bunts) were all early, mean -0.11 s.
- **The batter's lead.** With the ring shutting on time, John's next 16 swings were still all early (mean -65 ms,
  median -75, sd 31, pitch clock at pace 0.75; Simmer -79, Swirl -64, Sizzler -30). Every phone latency (the frame
  on the glass 1 to 2 refreshes old, the touch handed over a frame late) makes a tap judged later, not earlier, so
  the bias is the batter's: the ball easing into the plate (`plateSpeedShare` 0.6) reads as arriving 29 to 44 ms
  sooner than it does to anyone timing it off its speed a quarter-second out, and taps lead a visual beat anyway.
  A tap is now timed by the touch's own time (`DragGesture.Value.time`, `SpoonBallSwingTiming`, at most 50 ms
  back) and judged `Baseball.swingLead` on, on the batter's phone before it is sent, so every host (older ones
  too) judges the same swing; computers don't get it. The lead was 40 ms for one build and is 0 now (John's call,
  3c74557: the timing is the player's; correct it for everyone only if the logs show everyone early). Next, if it
  is not right for everyone: a per-player lead from the phone's own last swings.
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
  layer comes up at once. The fielder runs under the ball by themselves on both levels (a computer's run,
  `autoRun`), so the stick is for steering, and for a run that comes up short.
- **The catch** (since Nov 23). A routine ball the fielder is under is caught by the host 0.1 s after it gets to
  the glove (`Baseball.autoCatch`, `autoCatchBeat`), for a person and a computer alike, unless it is one of the
  level's misplays (`routineMisplayShare`: Easy 7 % on the ground, 4 % in the air; Pro 11 % and 7 %). The one
  press left is Dive, for a ball just out of reach; it keeps the old windows (`catchWindow`, `catchLate`, the
  wait in the glove on a quick ball). Before: a Catch press timed to a closing ring, the ball waiting in the
  glove until 1.6 s after contact ("Catch it now!").
- **The throw.** The pad comes up as soon as the ball is in my fielder's hand, at the catch or at a loose
  ball's pick-up, for as long as anyone is on the bases (only a fly caught with the bases empty has none); its
  bases wait (cream) until 0.33 s after the glove (`steeredThrowDelay`, for everyone) and never sooner than 0.93 s
  after contact (`earliestPick`), so the camera has the bases in the picture first. Every base takes the throw on
  a live play; the star (and the throw the host makes if nobody picks) is where a throw would get someone. A touch
  counts 0.3 s after it appears; the pick is open 1.87 s, and a person who hasn't picked when an out is about to
  slip away gets the best throw made for them (kept as the fallback John liked). It used to stay down until a
  throw could get someone, so on a clean single it never came up at all. With no out to be had anywhere the host
  throws it in for them 0.8 s after the pick opens (`throwInWait`), to the base the lead runner is going for or
  the one ahead of them (`throwInBase`).
- **Nobody holds the ball** (John: "the fielders just hang onto the ball"). Every live throw leaves at the
  fielder's release: glove to hand and the throw, 0.3 s in the infield (0.4 s seen), 0.9 s for a loose ball an
  infielder picks up off the grass (the grip first, `regrip`), 0.75 s with the crow hop in the outfield (1.0 s
  seen; 0.3 s with the rules table, whose outfield balls are fielded deeper and later), up from a dive 0.95 s;
  the relay turn on the bag stays 1.0 s (0.8 s with the rules table): a kid's pivot, now drawn as one.
  Computers throw the moment they have it, and with nobody to get they throw it in. A throw to a cover still
  running over is lobbed up to 0.35 s softer to arrive with them (`softLob`), and a cover later still takes it on
  the way and carries it onto the bag (`HitRecord.throwHeld`): the call is made once they are on the bag with it,
  exactly as when the fielder used to hold it. The figure shows the time a throw takes as a throw: the ball into
  the throwing hand, a step (a crow hop from the outfield) and the arm drawn back and through at the release, facing
  where it goes (`Baseball.throwPose`). The extra bases the old 1.6 s "gather" kept now come from the kid
  outfielder's arm: a throw from past 40 units out carries at 0.55 of an infielder's speed, at most 0.65 s slower
  (`outfieldArm`, `longThrowExtra`: a really long one comes in on a hop).

  | Glove to release (game s, bot games) | before | now |
  |---|---|---|
  | Infield grounder | 0.30 to 2.2 (mean 0.91: the hold for the cover) | 0.30 |
  | Infield catch in the air | 0.30 + the cover's run | 0.30 |
  | Outfield catch | 2.57 | 0.75 |
  | Loose ball picked up, infield | 0.94 (up to 2.5) | 0.90 |
  | Loose ball picked up, outfield | 2.94 (the pick's time running out) | 0.75 |
  | Dive | 2.7 | 0.95 |
  | Relay turn on the bag | 1.0 (0.8 rules table) | 1.0 (0.8), drawn as a turn |
  | Never thrown, held to the end of the play | 451 of 1,370 plays, 2.0 s | none |

- **After the Nov 21 playtest** (`BaseballRunning.swift`, `BaseballPlaytestFixTests`):
  - *Bobbles*: the ball lay still at the fielder's feet for 2.5 s; now 1.9 s (`fumbleRecover` for a side a person
    fields, `computerFumbleRecover`, which the balance rests on), and a person's tap throws at once with no grip to
    wait out. The aim for a person's side is 0.65 s, waiting on the camera's pick-up shot (see `fumbleRecover`).
    While the ball is loose the call reads "Bobbled!" (`Baseball.bobble`), and a batter safe on one is called
    "Bobbled! · Safe at second", never a double (`Baseball.playWords`).
  - *A tap throws on the tap*: a person's pick leaves 0.1 s after the tap (`tapRelease`), after the glove-to-hand
    at least; it waited for the fielder's own release (an outfielder's crow hop, the grip on a loose ball), up to
    half a second after the tap. Computers' throws are as before.
  - *Nobody to get, no throw*: the pad is up only while someone is on their way or off their bag after a catch
    (`RunPlay.anyoneToGet`); with nobody, nobody throws (computers included) and the play ends 0.35 s later
    (`quietEndBeat`; it was a throw to second and the tag-up's 1.3 s beat after every fly caught with the bases
    empty). A runner still on the way with no out to be had gets the throw in (`throwInWait`) only from the
    outfield (`throwInUseful`, past 40 units); an infielder keeps the ball (the evening playtest: a shortstop's
    bobble picked up with the batter safe at first, thrown to an empty second, and a Run sent the batter into it),
    throws if a runner then breaks and a throw would get them, and the play ends 0.35 s after everyone stops.
  - *The evening playtest* (`BaseballPlayEndTests`): a home run's trot at 1.7 times a runner's stride
    (`trotJog`, drawn with `Follower.trot`), 6.1 game s, was 7.65; a put-out runner stays on the field, slows to
    a stop head down and fades over 0.6 s after a 0.2 s hold (`Baseball.outFade`, `DrawnRunner.fade`); a batter out
    going for one more base keeps his hit ("Double", then out at third; it was "Ground out", `liveKind`); the third
    out stays up 1.4 s (`sideRetiredSettle`, "Out at first · Side retired") before the inning card; the old dive is
    drawn only when the steered run comes up short (`Baseball.drawsDive`); the play line says "1B takes the bag"
    for a carried ball, an out as the call itself ("Out at first", never "In play · Out at first"), and "Diving
    catch" at once (not "Got it" first); the home run banner shows as the ball clears the wall, and the side that
    gave it up gets no confetti; "On time" (plain card) for a well-timed swing met weakly, and "Right at him" on a
    sweet-spot ball caught where its fielder stood.
  - *Running it there*: a fielder nearer a bag (within 10 units of it, `carryReach`) than its cover is on it runs
    it there (`HitRecord.carried`, drawn in the glove, no throw pose): the first baseman takes a grounder a few
    steps off the bag unassisted rather than lob it to the pitcher on the run.
  - *The throw on*: after my throw is caught on a bag, the pad comes back for the fielder there
    (`Baseball.openRelayPick`; the bag the ball is on idle, `relayPickBase` for the camera), stars where it gets
    someone; it leaves on the tap, no sooner than 0.45 s after the catch on the bag (`personTurn`), with the
    fielder's own throw as the fallback. Computers still take the kid's full pivot (1.0 s) on a double play's force
    but throw at a runner going on for an extra base after 0.5 s (`quickTurn`).
  - *Safe calls*: a runner rounding a bag for a further base is not called safe there; one who stops on it is
    (`touch`, `judgeArrival`). A Back to a bag rounded by no more than 0.3 bases (`roundStep`) is back on it at once.
  - *Auto base running* (`autoRun`, on by default: `State.autoRunOn`): a person's runners go on when they would
    make it with 0.25 s to spare and come back when a throw is sure to beat them, the computer's judgement without
    its misjudging; a Run or Back for a runner takes them off auto for the rest of the play (`RunPlay.steered`,
    `onAuto(_:)` for the HUD).
  - *Defending a steal*: a person fielding gets "Stealing!" up top and a Throw! button (`StealThrowButton`) where
    the Steal button sits; one tap throws down; no tap, the computer's rolled throw. (Since Nov 24 the button
    lights at the catch and the throw leaves on the tap: "Fielding input" below.)
  - *Home runs*: the runs go on the board as the ball clears the wall (`homeRunClears`), and the trot eases onto
    the plate (it stopped dead, and the drawn batter overran it).

## After the Nov 23 playtest (the ball, fielding and hitting)

John and a friend played; four things, and what changed (tests: `BaseballBallInPlayTests`):

- **"It might be better if we make it just run underneath it."** The fielder runs under the ball by themselves
  (until the stick is pushed, exactly a computer's run; let go after a push, back onto it at full speed, Pro too),
  and a routine ball they are under is caught with no press (`Baseball.catchesItself`, `autoCatch`), the same
  rule and the same misplay roll for a person and a computer (`routineMisplays`, a hash of the chance: no RNG
  drawn), so a computer is no better at a routine ball than a person. Computers no longer tap for routine balls;
  they still try for dives as before. The one press is Dive. The play line says "Getting under it" / "Fielding
  it", or "Dive!"; "Run to the glove", "Get ready", "Catch it now!", "Wait for it" and "Catch! Tap when the rings
  meet" are gone, and so is the Catch button (only Dive shows). An older phone's Catch tap within 0.1 s of the
  ball still counts as before.
- **"The ball glitches into the ground."** The scene scales the tomato about its middle to keep it readable far
  off (`ballScale`: at the toy scale up to `ballMinimumScreen`, 4.6 to 8 times its size across the outfield; at most
  2.8 since the evening playtest), and
  set that middle one unscaled radius (0.16) over the surface, so a grounder in the outfield sank 0.6 to 1.1 units,
  most of the ball, into the cloth. Now it is lifted by what the scale adds (`SpoonBallFraming.drawnBallLift`,
  `BaseballWorld3D.resting`), and its shadow's height reads the drawn radius. The flight itself never goes below
  the field (checked on 1,500 launches and their misplays, every 0.01 s); the client draws the same flight, so
  nothing there. **The defence taking a while**: the rules have a misplayed ball reached at once (median 0.01 s),
  but a live play holds every loose ball until 1.9 s after the glove (`fumbleRecover`, waiting on the camera's
  pick-up shot; `BaseballRunning`, the base-running side's). Left as it is for now; see the report.
- **"The hit box felt weird."** The tomato at the plate is drawn 0.24 zone units round at the toy scale, half the
  bowl's width, and a hit needed its middle in the bowl: a ball plainly overlapping the bowl's edge was a miss. Now
  half the ball over the edge is met on the edge (`ballOverlap`), weak and often foul; contact with the middle on
  the bowl is graded exactly as before. Perfect is 0.35 of the timing window (was 0.3: +-60 ms at Swing on a 1 s
  pitch on Easy, was 51). The spoon is drawn level 16 ms after the tap (`SpoonBallSwing.atTap` 0.36 to
  `contact` 0.42 of a 0.26 s swing), under a frame or two; the closing ring shuts as the ball crosses; no lead.
- **"Fouls are too rare."** Timing used to aim the ball 50 degrees a window, so only contact past 0.9 of the window
  crossed the line (45 degrees): 2 to 4 % of contact went foul at the spreads people swing with. Now the spray climbs
  steeply past 0.4 of the window (`timingSpray`), so Early and Late contact is pulled or pushed foul, and a ball met
  on the bowl's top or bottom edge (past 0.85 of its half-height, `edgeFoul`) is popped straight back into the net
  (no fielder plays it, `foulIntoNet`) or chopped off the plate. About 28 % of contact goes foul at a timing spread
  of 0.45 windows with the aim 0.25 zone units off (35 % at 0.6). The count rules are as ever (a foul is a strike,
  never the third). The call is the big card ("Foul ball", with the timing and the count), and the swing card says
  which way when it surely went foul ("Pulled foul", "Pushed foul", "Fouled straight back", "Chopped foul").

- **A computer teammate takes its turn at both jobs** (`BaseballRoles.swift`, `whoDefends`, John's Nov 23 playtest:
  playing with a computer teammate he fielded every inning). The rule "a computer never fields for a child who is
  pitching" left the child doing both jobs in their pitching innings, so the child fielded every inning. Now the
  side's two players split the jobs and swap every inning, computer or not, and the inning card says "Swap! Now you
  pitch" / "Swap! Now you catch". The computer runs the fielders in its innings (steering, dives, the throw), as it
  always did on a side of computers (`BaseballRolesTests`: a person and a computer against two computers).
- **After the Nov 23 playtest: plays at the bag** (`BaseballPlays.swift`, `BaseballPlaysTests`, the slow
  `BaseballPlaysBotTests`). John: "there's not really a concept of a close play, or getting caught in a rundown, or
  the AI turning a double play... intent turns into a force out". The controls are unchanged (Run, Back, the
  runner picker).
  - *No reading intent* (`fielderView`): every throw the host chooses for a fielder (a computer's throw, a person's
    fallback, the pad's lit bases and its star, the throw on from a bag) is chosen from the runners as a fielder can
    see them. A Run or a Back counts for the fielders `fielderReaction` (0.3 s) after the runner acted on it; until
    then that runner is read as still going where they were, from where they really are (`LiveRunner.was`,
    `turned`). A throw already on its way to the bag a runner later commits to is fair. The out is always the real
    race.
  - *The race at the bag*: a force is the ball in the glove on the bag against the foot; a tag play adds the tag
    (`tagSeconds`, 0.12 s: it was 0.45 s, which called runners safe with the ball plainly waiting in the glove at the
    bag; now a runner the drawn ball clearly beat is out). Decided by less than `closePlay` (0.25 s), it is a **close play**: the runner slides on in,
    the fielder sweeps the tag at `RunEvent.made`, and the call is made `closeCallBeat` (0.4 s) later. Until then it
    waits on `RunPlay.calling`, so every phone stages it before the words ("Out at 3rd", "Safe at 3rd") show, and
    the runner's HUD line reads "Close play at 3rd". A put-out runner on a close play keeps going until the call
    (`LiveRunner.spot` stops at `out`), and the third out waits for its call.
  - *Rundowns* (`Rundown`): a runner a tag throw catches more than `rundownGap` (0.3 bases) short of the bag ahead
    is caught between the two bags instead of out on the spot, when a fielder is on the bag behind and a throw back
    there would beat them (nearer than that, they just get back: no out). They turn back at a jog (`rundownStride`,
    0.7 of a stride). The fielder with the ball runs at them (`rundownChase`, 0.3 bases a second) and the other
    creeps in (`rundownCreep`, 0.15). The ball is thrown ahead to meet the runner `rundownMeet` (0.18 bases) short of
    the fielder there, up to `rundownThrows` (4) times, then the fielder with it runs them down (`rundownCharge`,
    0.55). Run and Back steer the runner between the two bags; a computer runner or auto running turns as the ball
    gets to the glove ahead (`rundownSteer`; turning as it left the hand ran them back at the thrower and the throw
    back came late). It ends in a tag (the fielder with the ball on the runner, or the fielders boxing them in within
    `rundownBox`, 0.3), the runner getting to a bag, or a bad throw (`rundownBadThrow`: 6 in 100 on Easy, 4 on Pro since the Nov 23 evening; it was 10 and 5, and more rundowns got away than were tagged)
    that gets away for `rundownRecover` (0.8 s). Played out with auto running: 4 throws, about 2.3 s, then the tag;
    in computer games (40 a skill) about 2.5 s on average, 3.2 s at most, half tags and half escapes. The ball is in
    once a rundown starts (nobody else is sent on). Everything about it is on the wire (`RunPlay.rundown`), and every
    phone draws the two fielders, the ball and the throws from it (`rundownFielderSpot`, `rundownBall`,
    `rundownThrowPose`).
  - *Double plays*: the computer already turns them (throw to second, the kid's full 1.0 s pivot, `relayTurn`, on
    to first): about half the double-play chances in computer games (0.50 for the youngest, 0.62 for the best,
    40 games each), every routine grounder to the middle when a person bats (the relay beats the batter by about
    0.3 s), and never once the batter is half a second quicker (`BaseballPlaysTests`). The relay is a real race, so a
    slow roller beats it.
  - *Bolder runners make close plays*: auto running goes for the next base with `autoDaring` 0.1 s to spare (was
    0.25), and the computer runner with 0.28 down to 0.12 (`BaseballBot.runDaring`, was 0.35 down to 0.2). With both
    at the bolder setting close plays went from 3 to 7 in 100 plays at a bag. The computer's own setting stops at
    0.28 to 0.12 (4 in 100 in computer-only games) because bolder put the youngest's double plays outside
    `BaseballFlightBalanceTests`' band; runs a game are about as before. Most calls at a bag are still the routine
    out at first, won by about 1.6 s: the batter takes `runnerToFirst` (3.4 s), and the first baseman is on the bag
    with the ball at about 1.7 s. A batter at 2.7 s doubled the close plays at first but put 1 to 2 more runs a game
    on the board and nearly ended the youngest's double plays, so it is left for John to decide.
  - *Contested throws, where close plays belong* (extra bases, the plate, tag-ups): a fielder with no sure out
    anywhere still goes for one where the lead runner is predicted safe by under `contestMargin` (0.35 s, the tag
    counted, `contestedThrow`), and every live throw comes in a little quicker or slower than the average a runner
    judges by (`throwCarry`: 18 in 100 either way from the outfield, 6 from the infield, rolled by the host and sent
    as the throw's own flight). A throw in no longer goes to a base whose runner it reaches more than `throwInLate`
    (0.6 s) after them, but ahead of the next runner back (it used to throw home a second behind a run that had
    scored, which counted as a "play at the plate"). In computer games at skill 1.0, 30 in 100 extra-base plays and
    40 in 100 plays at the plate are now close (19 and 7 before; tag-ups 1 in 10, there are few). The youngest
    computers stay lopsided at the plate: their throws home are mostly a kid guessing a base that was lit earlier.
    The routine out at first is unchanged. Steals are not retuned: their race (`stealRace`) is its own, tuned to
    steal rates; they slide as before.
  - *A skill check on every throw* (gone: replaced that evening by the two-step throw, and that by a plain tap on
    Nov 24, "Fielding input" below) (John: the steal throw "felt like a pretty solid skill check"; one simple timed
    check at a time). A person's throw is one press on the pad's base at the moment: the steal throw's ring
    (`SpoonBallKit.TimingRing`, round the pad's plate, `BaseballClient.throwRing`) runs for `throwRingSeconds` (1.0 s)
    from the pick opening, gold round the best moment (`throwTapIdeal`, 0.2 s after it opens). The host judges the
    press from its own moment (`ThrowAttempt.time`, no new message; `gradeTap`): in the gold a **great** throw (a
    flat one, `greatThrowCarry` 0.88 of the flight), near it a **good** one (as throws were), well off it a **poor**
    one (`poorThrowLate`, 0.3 s later) or, the further off the likelier, a **wild** one: past the bag, nobody out
    there, the ball loose for `wideRecover` (1.5 s, was 1.0) and the runners going on. Easy: gold ±0.14 s, good
    ±0.3 s, wild at most 15 in 100 on a full miss (under 5 in 100 of presses anywhere in the ring); Pro: ±0.08 and
    ±0.18 s, wild up to 35 in 100. A press in the good band is never wild on either. A computer's throw rolls the
    same grades by difficulty (`computerThrowGrade`): Easy 5 wild, 17 poor, 25 great in 100; Pro 1.5, 8, 40. The
    grade is on the hit (`HitRecord.throwGrade`), and the play line says it until a call is made ("Great throw",
    "Slow throw", "Wild throw!"). A throw the host makes for a person who didn't press is an ordinary good one.
  - *Loose balls* (John: "the defence takes a while to get loose balls"): a side a person fields picks a bobble up
    0.75 s after the glove (`fumbleRecover`, was 1.9 s, which waited on the camera); the throw pick on it opens no
    sooner than `loosePickFloor` (1.55 s) after the miss, when the speed-limited follow camera has the bases on
    screen (it was 2.15 s), and the camera's pull-out after a miss is timed to end then (`SpoonBallFraming.missPull`). A computer side
    kept its 1.9 s scramble then (`computerFumbleRecover`); it is 0.75 s since the evening (below).
  - *Drawn*: runners and fielders sprint (`SpoonBallFigure.sprinting`: a longer stride, `sprintReach`, matched to
    the speed, `sprintAdvance`, the arms pumping bent at the elbow, `pump`, leaning in). They no longer glide: on the
    shared run the feet covered about a third of the ground the figure did. A runner going into a bag past first
    with a throw coming there, and on every close play, slides feet first (`Baseball.liveSlide`,
    `SpoonBallFigure.sliding`: lying back, the lead leg along the table, the other tucked, arms up), stays down a
    beat (`slideHold`) and gets up. Steals use the same slide. The fielder on the bag stretches for a throw coming in
    (`Baseball.bagWork`, `SpoonBallFigure.stretching`: a lunge toward it, the mitt out) and sweeps the tag down on the
    runner (`tagging`). The shared figure's `Drive` takes a stride reach and ankle targets for these (both default to
    the old run).

## After the Nov 23 evening playtest (the batting side) (`BaseballHandednessTests`, `BaseballBattingArmsTests`)

- **Left and right hands.** Each person picks Bats (Right, Left) and Throws (Right, Left) in the profile's Body tab
  (`AvatarLook.bats`, `.throwing`, the last two parts; 0, right, is every older look). Computer players' seeded
  looks and generated teammates bat left about three in ten and throw left about one in four (teammates dealt from
  decks on their own seeded stream, so every phone agrees and nobody's look changed). The host reads the hands at
  the start (`State.leftBatters`, `leftArms`) and says them as data: `PublicView.batsLeft` ("bl"),
  `pitcherThird` ("p3"), `Swing.left` ("l", which the host sets from the batter whatever a phone sent) and
  `PitchRecord.third` ("tb"); each is left out when it is the old way, so a right-hander's wire is unchanged. No
  version bump.
- **A computer bats for its side's lineup (Nov 24).** A match against one computer showed no lefty all game: each
  side is one player, so the computer's one seeded hand (seven in ten right) was every at-bat's. Now a computer's
  turns go round nine people (`Baseball.batterBatsLeft`, `State.lineupLefties`: its own character, then generated
  teammates whose hands are dealt three in ten left), and every phone draws a teammate who bats from that side
  (`batterPerson`). A person always bats as they chose.
- **A computer pitches for its side's staff (Nov 24).** The pitcher had the same cause: a side's one pitcher threw
  with its one hand all game. Now each half-inning a computer takes the mound goes to the next arm of a staff
  (`Baseball.pitcherThrowsLeft`, `State.staffLefties`, dealt like every lineup's throwers, one in four left, so about
  three matches in four against a computer see a lefty on its mound). The host says the hand in the existing
  `pitcherThird`; every phone draws the computer's own character when the hand matches, otherwise a generated
  teammate who throws with that hand (`fieldingPeople`). A person always pitches with their own hand.
- **Between pitches the ball goes back to the pitcher (Nov 24).** The ball used to wait at the mound by itself
  while the pitcher, who had covered a base, slid back in the set stance and took it, and the pitch was offered at
  once. Now (`SpoonBallReturn`, drawn on each phone from what it drew; no rule or wire change) the ball is tossed
  from where it was last drawn (the fielder who ended the play, or the catcher after a take, a foul or a home run)
  into the pitcher's mitt, carried there while he runs back to the rubber, and taken into his hand once he is set.
  Only then do the pitching controls come up (`BaseballClient.pitchOffered`; a failsafe offers it after 2.6 s). A
  pitch that comes before the ball is back (a quick pitcher on another phone, a late phone) finishes the return
  through the first 0.32 s of the wind-up, bringing the pitcher onto the rubber.
- **The swing flows (Nov 24).** The tap goes from the load to contact in one frame, so the count-in now brings on
  most of the crouch the ring will take (`Pose.crouch`, `presetShare`; the hands stay up by the shoulder, the spoon
  cocked over it) and a little of the lean (`presetLeanShare`); leaning back from a close ring the body tilts under
  half of the lean the hands are carried by (`bodyLeanShare`: the arms and the waist reach the rest); the figure's
  searches settle on their edges (`reachingFrom`, `clearedEdge`); the scene eases the body under the hands
  (`SpoonBallFigure.eased`, catching up as fast as the grip needs) and unwinds the batter into the stance after a
  swing (`SpoonBallSwing.unwound`). `BaseballSwingFlowTests`.
- **The batter's boxes** sit wholly in foul ground, moved back and out from the feet as far as it takes
  (`SpoonBallFraming.batterBox`); a box centred on the feet put its front corner across the foul line.
- **Batting left.** In the left batter's box, the stance, the load, the swing and the spoon mirrored. The rules
  judge a lefty as the mirror of a righty (`Baseball.contact`): the spoon's neck is on the bowl's right, toward
  their hands, and the ball's spray is mirrored (`ballPreview`), so early pulls it to right field and a pulled
  foul goes down the right-field line. Timing, height, the windows and the words for where the spoon was (the
  screen's left and right) are the same. The bowl on the zone turns round so its neck points right.
- **Pitching.** A right-handed pitcher holds the tomato on the third-base side, winds up mirrored and lets go from
  the mirrored hand (`Baseball.releaseWorld(third:)`, `SpoonBallFraming.handSpot(third:)`,
  `SpoonBallPitchPath.cock(third:)`); every pitcher used to be drawn left-handed. The flight is solved back from
  the zone crossing as before, so where and when it crosses and how it breaks are unchanged; only the start moves.
  The pitcher's preview arc starts from that hand. One switch (`Baseball.drawnPitcherThrowsLeft`) says which hand
  the old drawing was.
- **Fielders** wear the mitt on the hand they don't throw with (the pitcher's from the view, the others' from
  their looks). A right-handed catcher is drawn as the mirror of the left-handed one the catch was worked out for,
  the big mitt resting on the third-base side (hidden from the toy batting shot either way).
- **The pitcher's own camera** follows the hand: a right-hander's view (`ShotKind.moundThird`) is the mirror of a
  left-hander's (`moundSide`), so it is always out over the glove-side shoulder and the throwing arm never comes
  between it and the plate; both meet every pitcher-view requirement (`testThePitchersViewKeepsItsRequirements`).
- **Computer batters** time the ball about as a person does: their timing spread is held to 0.09 s at a 1 s pitch
  (0.075 at the youngest level, easing back by the middle one; it was 0.14 at the youngest). Over 100 games the
  youngest level fouls 27.5 % of contact (42 % before), strikes out far less and scores 4.9 runs a game (3.0), with
  home runs a ball in play no higher (0.066 against 0.070). The foul rules a person meets are unchanged.
- **Bodies of every shape**: the arms clear the batter's own torso (`ToyFigure.Person.torso`: build, a round middle,
  broad shoulders), leaning in a little where that lets straight arms bend round a wide one.
- **The arms no longer go through the chest** (the screenshots): see `SpoonBallFigure.cleared`. The chest now
  faces the hands with only a little of the spoon's coil (0.95 toward the hands and 0.12 of the spoon's turn, from
  0.75 and 0.3).
- **The tomato in play is never giant**: at most 2.8 times its size (`SpoonBallFraming.ballHeld`; it was 4.6 to
  8), still lifted by what the size adds so it never sinks into the cloth, its chalk ring keeping more of the old
  size.
- **Home runs.** The foul rules above move mistimed balls out of play, so a third of balls met go foul (a sixth
  before). Home runs a ball met did not change (2,047 and 2,052 of 18,408 for the modelled average swing); a ball
  in play is now a home run 0.165 of the time for that swing (0.13 before), only because the weak ones are fouls.
  `testAHomeRunNeedsAGoodSwing` now counts a ball met, with the old limits carried over exactly.

## After the Nov 23 evening playtest (the fielding side) (`BaseballDefenseTests`)

John played the day's build on his phone; seven things about the fielding side, and what changed.

- **Throws go to the fielder, not the base.** A live throw's arc ends in the glove of the fielder covering the bag,
  reached out toward the throw (`Baseball.catchSpot`, `gloveReach` 0.8 field units from where they stand on the bag,
  `coverSpot`), at glove height; a cover still on the way is led (the arc ends where their glove will be,
  `catchGlove`). The scene then pulls the drawn ball onto that figure's real mitt over the last 35 % of the flight
  (`Baseball.throwGlove`, `gloveIn`; `BaseballWorld3D.pulledIntoGlove`, from the mitt as last drawn), keeps it there
  through the stretch and the tag, and lets it go over the first 0.15 s of the next throw (`gloveOut`); a rundown's
  throws the same (`rundownGlove`). The sim's glove height (1.2, drawn 0.9) sat lower than the figure's mitt, so the
  ball read as landing on the base marker. On a tag play the cover catches it and the sweep lands `tagReach`
  (0.2 s) after the ball is in the glove on the bag, never before (`bagWork`); a close play still sweeps as ball and
  runner meet.
- **The throw's check, one thing at a time** (Nov 23, gone Nov 24). The base was chosen on the pad, then a timing
  meter came up high in the middle and a press in its gold made a great throw; the steal throw used the same meter.
  John, Nov 24: "the more I play it the more the skill check just feels weird, I always forget to do it, it's not
  super intuitive". Now a tap on a base throws at once, with no check (see "Fielding input" below).
- **The computer collects the ball briskly.** A computer side's scramble after a miss is 0.75 s, as a person's
  (`computerFumbleRecover`, was 1.9 s): from the miss to an infielder's throw about 1.65 s, was 2.8 s. (The grip,
  `regrip`, stays 0.6 s: at 0.35 the bases lit before the follow camera had pulled out from under the throw pad.) The runs the slow scramble kept for the youngest computers' games
  are won back on Easy by the computer's throws (`computerThrowGrade`: 10 wild and 28 slow in 100, was 5 and 17),
  which a child's side also gets its extra bases from: at skill 0 (100 games, seeds from 1000) 3.29 runs a game,
  against 3.55 with the old 1.9 s scramble (2.88 before the throws were retuned). Both are under
  `testTheYoungestStillGetHitsAndHomeRuns`' 4: the drop is the day's batting changes (fouls a contact 0.42, was
  0.05 at HEAD; strikeouts 819 to 544), not the fielding (HEAD: 4.46). Making a person's fielding worse to get the
  rest back was left alone. With routine balls catching themselves, the rules table took fewer chances than real
  flight at skill 0 (0.76 against 0.82): its routine balls are caught alike (94 and 93 in 100), but a third of its
  chances are dives against under a quarter with real flight, and the youngest computer lands fewer of them. The
  rules table's dive window is 0.26 s (`tableDiveWindow`; real flight's `diveWindow` stays 0.18), and all four
  `BaseballFlightBalanceTests` pass over 300 games, the youngest's runs included (with the batting side's foul fix).
- **Plays go on** (`HitRecord.onward`, `ThrowTimeline.legs`, `liveThrows` 6, was 2). After the first throw and the
  throw on, the fielder with the ball keeps throwing at anyone a throw gets, or makes a close play of
  (`contestedThrow`): a runner rounding too far, one going for an extra base, one caught going back. Each throw after
  the throw on is rolled like a computer's first (`computerThrowGrade`: on Easy now and then slow or wild and loose),
  and a wild one lets runners go on. Two throws no longer put the ball in, so computer runners and auto running keep
  reading the ball (`liveBall` from the last throw's bag) and take an extra base on a wild or slow throw or one that
  goes elsewhere.
- **Trapped between bags.** A runner caught going *back* to a bag the throw beats them to (more than `rundownGap`
  short) is now caught in a rundown between it and the bag ahead, just as a runner caught going on was
  (`startRundown(ball:other:)`): the fielder with the ball runs at them and the throws go back and forth. Nearer the
  bag ahead than a throw there, they just go on to it.
- **Runners turn round.** A runner going back faces the bag they run to (`Baseball.runnerFacing`, from the drawn
  runner's own pace, `DrawnRunner.pace`), in rundowns too, turning at the figure's usual rate (about a quarter of a
  second, and never faster than `runnerTurnMost`, 10 radians a second, so turning round is a pivot of about a third
  of a second); a shuffle back onto a bag (under `runnerTurnPace`, 0.12 bases a second) still faces ahead.
- **Runners at the bags (drawing only, Nov 24).** Running through a bag the facing swings from one line to the next
  across `runnerRoundWindow` either side of it, in step with the feet. A runner keeps `runnerClear` (1.4 field
  units) from every fielder drawn: he steps aside round one in his way, starting two clears out and easing in
  (`Baseball.runnerSidestep`), and stands beside the cover on a bag (still on the plate), never through him. The
  batter-runner sets off from where the batter stood in the box and bends onto the line by `boxLeave` (0.3 of a
  base, `boxOffset`), never jumping onto the plate. None of this moves the rules' runner.
- **Leads.** Before the pitch a runner stands `standingLead` off the bag: a couple of steps, 0.09 of a base at first
  and second (2.4 field units; it was 6.75 at first), 0.16 at third (4.3, the shortest that keeps that runner in
  the pitcher's shot and above its pad). With a runner on first and second open, the first baseman holds him on: he
  stands on the bag's home and foul corner facing the pitcher (`holdSpot`, `fielderBeforePlay`) and steps off to
  his spot as the pitch comes (there by the time it reaches the plate). With the pitch the runners shuffle out to
  `leadOff` (0.2 at first and third, 0.1 at second; was 0.25 and 0.12) by the time it reaches the plate
  (`pitchLead`), and a stealer leans out to `stealLead` (0.2, was 0.25) with a getaway 0.105 s quicker, so every
  steal race comes out as before. In the pitcher's shot on the SE the runner on first now stands 31 pt over the left
  edge (he used to be cut by the bottom edge instead).
- **The fielding stick is there before you touch it** (John: "the joystick fielding doesn't really appear ... it
  isn't automatically there"). While a ball comes to my fielder, the stick's face sits at rest under the left thumb
  (`stickRest`) at full strength, ringed in my team's colour with the knob outlined, quiet (the fielder runs under
  the ball by themselves; the stick is an optional steer). No "Drag to run" pill any more. It hides under a thumb
  that is on it (the live stick is drawn there).
- **Who runs the bases** (`chooseRunBy`, `PublicView.runner`). On a side of two the person not batting runs the
  bases: the runner button, and Steal during the pitch (`stealBy`, never the batter); the batter only bats. They
  swap as the batting order turns. With a computer teammate: when it bats I run; when I bat I bat, and my runners
  are mine once the ball is in play (Steal before the pitch, `stealArmBy`, as before). The runner's phone says
  "You run the bases" while the pitcher gets ready and pitches, as the defence's says "You catch".
- **One runner button** (`BaseballClient.runToggle`, `sendRunToggle`, `RunnerPad`). The base picker and the Run and
  Back pair were two demands at once; a timed "Go for 3rd?" prompt is too quick or too slow, can't be taken back,
  and doesn't cover rundowns. Now a live play has one big button where Run sat, for one runner, the focus runner
  (`focusRunner`: the lead runner with a live decision, kept while they have one). It always says what a tap does
  now, and each tap flips it; there is no timer:
  - "Go to 3rd" while they stand on a bag, head back, or run the first leg the play gave them (the batter to first,
    a forced runner to the next bag);
  - "Back to 2nd" once they are going on past that (sent by me, or by auto running: auto running sets the starting
    direction, so leaving it alone is always sensible); running their first leg into a throw sure to beat them,
    the way back;
  - in a rundown it flips them between its two bags ("Back to 2nd", "Go to 3rd");
  - a tag-up: quiet "Wait for the catch" while the fly is up, then "Go!" (butter, pulsing, a firm tap).
  When the focus runner's choice stops mattering the button moves to the next runner with one, or goes. Its words
  are up top only (the runner line); the hint pill that sat over Run in the thumb's corner hid runners the camera
  framed there, so a live play has none. Everyone
  else runs on auto: forced runners go, nobody passes or crowds the runner ahead (`steered`), and they come back
  when a throw is sure to beat them. The picker and its Steal stay for the steal during the pitch; the dots on the
  field and the edge arrows stay. Tapping a runner to make them the focus was left out (clutter).

  ```
  live play, my side running (852 x 393)
  +--------------------------------------------------------------+
  | (x)(...)  [ runner line: "Running to 2nd" ]          [score] |
  |                                                              |
  |                     field: runners, the focus runner's       |
  |                     bag glowing                              |
  |                                                              |
  |                                                  ( Go to 3rd )|
  +--------------------------------------------------------------+
  ```

## What my thumbs have, every moment of a ball in play (`SpoonBallFieldingWait`, `BaseballFieldingHelp.swift`)

John: "the Catch/Dive buttons aren't always there", with two screenshots of a fielder in a ring and nothing on
screen. Live base running gives the fielding side moments with nothing to press, and the screen used to be empty
then: a ball nobody caught (a miss, a grounder through, a clean hit) has no chance until the fielder picks it up,
so `SpoonBallControlSet` was `.idle` for those seconds; at the pick-up (or a catch) the pad waited for a base
where a throw would get someone, and on most hits there never was one, so the host threw for the player; a
teammate's ball showed a dead Catch disc; after the throw nothing. Now, for my side's phone:

| The ball | My controls | The play line |
|---|---|---|
| in the air, coming to my fielder (mine to run, or nobody's) | the stick, and Dive when a dive is the only way to it | "Getting under it", "Going for it" (a ball only a dive gets), "Dive!" |
| on the ground, coming to my fielder, infield or outfield (mine to cut off, Nov 24) | the stick, nothing else (he makes the first move by himself) | "Cut it off" |
| coming to a teammate's fielder | none | "Sam's ball" |
| loose, not yet picked up | none (the fielder runs it down) | "Getting the ball" (after "Missed it" for a beat) |
| in my fielder's hand, anyone on the bases | the throw pad | "Throw! Tap a base" (from the moment the pad is up, never with the pad down) |
| in my fielder's hand, nobody on the bases | none | "Got it" |
| in a teammate's hand | none | "Sam's throw" |
| thrown (mine too) | none | "Throw to 2nd" for 0.8 s after my own, then "Wait for the throw", then the call ("Out at 2nd") |

How my try went ("Juggled it, got it!", "Too early", "Bobbled it!") is judged against the chance I tapped on
(`BaseballClient.myCatchChance`), never the loose ball's pick-up the view carries later (which judged a bobble
"Too early" for as long as the pick-up was up), and a miss says so for 1.2 s only. "Catch! Tap when the rings
meet" is for a chance coming in, never a pick-up with the pad up. After my throw the line moves on to "Wait for
the throw" (it used to fall back on "Juggled it, got it!" until the call).

**The play line** (`SpoonBallPlayLine`). While my side fields a ball in play, the bottom-left column (who is up,
the call slot, how the pitch came out) steps aside: the fielding stick rests and floats there, and John found the
pitch's cards ("Sprocket, Batting / You, Your pitch", "Good, aim higher / Weak, 56 mph", "Swirl, Perfect")
stacked exactly where his left thumb went. Who is up and the pitch don't matter once the ball is hit; the one card
that does moves up into the top slot between the app's circles and the scoreboard (where the batting shot's turn
strip sits), one row in title type: what to do, or why there is nothing to press, before the call (a live play's
bare "In play" waits behind it; an Out or a Safe comes first). A toast or the home run banner takes the slot
first. It is above everything the follow camera keeps in its box (the box's top is y 56 on the SE, the slot ends
at 46). The batting side's phones keep the column (a runner's phone has the runner picker there, as before).

**Catch or dive** (John: "is that Dive + Catch, or do you have to dive and then time the catch?"). It was always
one press: Dive sent the try as a dive. Since Nov 23 there is no Catch at all (a routine ball is caught by itself):
the one button shows only when the run is coming up just short and a dive would cover the ball, or on a ball only a
dive gets (`Baseball.diveIsTheTry`: the catch band open, the gap past the glove's reach and within a dive): butter,
Dive, a falling figure and a firm tap, the timing ring, and the press dives (the way the stick points, or at the
ball).

**Tag-ups** (John: "hard to gauge when the timing is right"). While a fly is up and my runners wait on their bags,
Run is quiet (on the plate, an hourglass) and the hint says "Wait at 2nd for the catch". The moment the catch is
on my phone, Run turns butter and says "Go!", pulses, gives a firm tap, the hint says "Caught! Tap Go!", and the
base ahead glows on the field. A runner who was off the bag at the catch gets "Left too soon! Back to 2nd" (they
must touch it again first, and can be doubled off).

**The meters** (John: the pitch meter "is a little hard to gauge since it's so small"; then, of the 176 x 128
card, cramped and low contrast: "thin white needle on white fill, narrow gold, fades in during the hold"). The
pitch's timing meter is a 190 x 140 card top-right under the scoreboard, the whole free column right of the
batter (SE x 465 to 655, y 52 to 192; the batter's right edge is x 456; on the 852 phone 591 against 555), well
above the Throw disc: the word in large title type over a 36 pt track, a bigger gold arrow over the gold window,
the gold edged in ink inside chalk, and a thick (11 to 12 pt) ink needle edged in chalk (gold with an ink edge
in the gold, plum past the top). It is up the moment the thumb goes down (no fade in) and fades out after the
throw. The swing has no meter any more (one tap; see "The three swings" below), so the turn strip's place is the
turn strip's again.

**The pitcher's words, out of the corners.** The countdown ("Throw it! 5") sat in the hint over Throw, under the
right thumb, and how the pitch came out ("Swirl, Perfect") in the bottom-left column, under the stick thumb.
Both go up to the top slot on the pitcher's phone: the countdown while aiming, the pitch's words from the throw
until the play line needs the slot; a toast takes the slot first. Everyone else keeps the pitch's words in the
column.

**The scoreboard's bases** were 5 pt squares edged in a hairline, unreadable. Now 10 pt diamonds (14 pt corner
to corner) set out as on the field in a 38 x 25 frame under the inning: a runner's base filled butter with an
ink edge, an empty one hollow with a quieter ink edge.

## Fielding input (Nov 24): steer grounders, tap to throw (`BaseballCutOffTests`, `BaseballGrounderBotTests`)

John: "If it's not in the air you don't have to go get the ball, which is silly, so it's just getting the ball and
then throwing. The throw only seems to do a skill check on the first throw, but the more I play it the more the
skill check just feels weird, I always forget to do it, it's not super intuitive." Two changes, each one simple
thing for one thumb:

- **Grounders: steer to cut it off** (`BaseballCutOff.swift`). A fair ground ball the game sends a person's fielder
  for (the fielder it always sent: the first who can field it in time for an out) is marked by the host
  (`FieldChance.cutUntil`, "cu", an optional key: no version bump) and is that person's to cut off. Only the stick
  moves the fielder: he stands still until it is pushed (since the follow-up below he makes the first move by
  himself), runs the way it points (`cutSpeed`: 1.6 times a fielder's
  run on Easy, 1.4 on Pro, one pace all play) and stops when it is let go. The first moment the ball (on its own
  flight, low enough to field) is within `scoopReach` of him he scoops it up: no tap, no timing, no misplay roll
  (the skill is getting there). Reach: 1.8 times the ordinary reach on Easy (4.5 field units), 1.3 on Pro. The path
  stays open `cutLate` (0.45 s) past the spot the game made the chance for, so a fielder who comes across late can
  still get it behind that spot; past then it rolls through on its own flight for a hit, picked up by whoever gets
  to it first (`cutRolledThrough`). After the scoop he steps to the ball (`scoopStep`, drawn only) and the throw pad
  comes up as for any catch. Fly balls are unchanged (he runs under them by himself, Dive if just short). Computers,
  and a computer teammate, field grounders as before with their level's misplays; a run with no marks at all
  (VoiceOver's Catch) is the old run.
  - *Both phones agree.* The run is a fixed-step walk of the route's stick marks along the ball's flight
    (`cutRun`), reading only the marks, the flight, `cutUntil` and the level, never the chance's glove spot, so the
    host settles the chance onto the scoop (`cutSettle`: its spot and moment become the scoop's, and the throw is
    made from there) without the drawn fielder moving. Every phone draws its own prediction of the same scoop
    (`BaseballClient.drawnChance`), so the ball stops in the glove when he reaches it, before the host's word.
    Scoops are looked for on whole steps only, so a phone mid-step finds the host's scoop.
  - *The cue* (`BaseballWorld3D`, `cutDots`, `reachRing`): the ball's path is drawn on the table from the ball to
    where it ends (the predicted scoop, or the path's close), fourteen chalk dots on a dark edge, and a thin chalk
    ring at the fielder's feet as wide as his reach: where the ring meets the dots, the ball is his. Built in code
    with the kit's chalk and rubber; on the field, which the follow camera keeps clear of the thumbs' corners. The
    glove ring is not drawn on a cut-off (the scoop can be anywhere on the path). The play line says "Cut it off".
  - *Balance* (`BaseballGrounderBotTests`; a bot plays the person's seat with a child's late first push and a
    misjudged meeting point, `BaseballBot.cutMark`), 120 games, the person's side fielding:

    | computer, child | grounders fielded before -> now | hits a ball in play before -> now | the computer's side |
    |---|---|---|---|
    | 0.15, 0.3 | 0.93 -> 0.93 | 0.345 -> 0.358 | 0.372 |
    | 0.45, 0.6 | 0.94 -> 0.97 | 0.323 -> 0.360 | 0.374 |

    Before, a person's grounder was fielded for them (7 in 100 a rolled bobble, mostly still an out); a miss now
    rolls through for a single. With the first tuning (reach 1.6 and 1.5 times the run on Easy) the younger child
    fielded 0.87 and gave up 0.379.
- **Throwing: tap the base.** No meter, no second press, no grade for people: a tap on a base throws there at once
  (it leaves `tapRelease` after the tap, after the glove to hand), on every throw, the throw on from a bag included.
  A person's throw is always a good one (never slow or wild); deciding quickly is the skill. Computers keep their
  level's grades (`computerThrowGrade`). The two-step throw is gone (`twoStepThrow`, `SpoonBallThrowTiming`,
  `ThrowTimingMeter`, `throwTimingLeadIn`, `gradeTap`, `ThrowChoice.picked`/`pickedAt`, `ThrowAttempt.pick`): an
  older phone's base choice ("pk") is now read as the throw itself.
  - *The steal throw-down* used the same meter. It is the only thing the fielding side does against a steal, so
    taking its timing away entirely would leave nothing to do; it is now the same as the pad: Throw! lights the moment
    the catcher has the ball (`BaseballClient.stealThrowLive`; quiet before), and the throw leaves on the tap
    (`stealTapRelease(after:)`: `stealTapBest`, 0.45 s, for a tap as he catches it, that much later for a later tap).
    Reacting quickly is the skill, as on the pad; with no tap before the computer's own rolled release, the throw
    goes by itself.

## Cut-off follow-up (Nov 24, evening): the outfield, and the first move (`BaseballCutOffTests`, `BaseballGrounderBotTests`)

John: "Definitely much better. Outfield still has this 'getting the ball' thing ... But infield had the cut it
off. The ball comes out of hits pretty fast so reaction time can be kind of difficult."

- **The outfield.** Only a ball with a play on it (a catch, a dive, a throw to first) was ever a fielding chance.
  A ball nobody could catch or throw the batter out on (a grounder through the hole, an infield single, a liner or
  bloop that drops in, a ball in the gap) had no chance at all: the game ran the fielder to it and the play line
  said "Getting the ball", on the person's own side as on a computer's. Now, on a side a person fields, every such
  ball is a cut-off like a grounder (`Baseball.groundHitChance`): the chance is the game's own pick-up (who, where,
  when), the fielded ending a hit (the live play decides how far the runners get, so a quick scoop holds the batter
  to a single), and a ball let by rolls on (`cutRolledThrough`, extra bases). A ball hit in the air is never scooped
  before it first comes down (`cutFrom`), and its path is drawn from where it lands; catches and dives are as ever.
  An outfielder's stick burst is small (`cutSpeed`: 1.2 times the run on Easy, 1.1 on Pro; at the infield's 1.6 a
  steering child cut off nearly every gap ball and doubles all but went). Still the game's: a ball that rolls past
  an infielder who missed his cut-off (the outfielder picking it up would be a second chance on one pitch), and every
  computer side's.
- **The first move is automatic.** Once the run is open on the stick (every phone opens it with a let-go as the
  stick comes up), the fielder heads by himself, from `cutAutoStart` (0.12 s), for the point where he can meet the
  ball's path (`cutAutoGoal`, `cutMeeting` from his place) at `cutAutoPace` of his run (infield 0.3 on Easy, 0.25 on
  Pro; an outfielder at his ordinary run, as the game ran him before). The first push takes over from the run he
  already has (rate-limited as ever, no jerk); a let-go before it is no push. Derived only from the flight, the path's
  end and the level, so every phone and the host walk the same run. A route with no marks at all (VoiceOver) is
  still fielded for the player. The path cue shows as soon as the run is open, so it is up before the first push.
- **Numbers**, a person's infield grounder (6,000 random grounders a level, the cut-off walked directly), fielded:

  | | doing nothing, before -> now | steering well (0.3 s) | steering late (0.75 s), before -> now |
  |---|---|---|---|
  | Easy, ball at him | 1.00 -> 1.00 | 1.00 | 1.00 -> 1.00 |
  | Easy, a step aside (within reach + 2) | 0.01 -> 0.93 | 1.00 | 0.62 -> 0.94 |
  | Easy, to the side | 0.00 -> 0.31 | 1.00 | 0.79 -> 0.84 |
  | Pro, ball at him | 1.00 -> 1.00 | 1.00 | 1.00 -> 1.00 |
  | Pro, a step aside | 0.01 -> 0.65 | 0.97 | 0.52 -> 0.79 |
  | Pro, to the side | 0.00 -> 0.10 | 0.92 | 0.61 -> 0.66 |

  Bot games (60 a row, the person's side fielding; ground balls now include the outfield's), grounders fielded and
  hits a ball in play:

  | level, computer/child | doing nothing, before -> now | steering, before -> now | outfield fielded, nothing / steering |
  |---|---|---|---|
  | Easy, 0.15/0.3 | 0.58 -> 0.86, hits 0.550 -> 0.408 | 0.94 -> 0.98, hits 0.384 -> 0.347 | 0.89 / 0.98 |
  | Easy, 0.45/0.6 | 0.58 -> 0.88, hits 0.482 -> 0.381 | 0.97 -> 0.99, hits 0.351 -> 0.333 | 0.91 / 0.98 |
  | Pro, 0.15/0.3 | 0.56 -> 0.75, hits 0.526 -> 0.480 | 0.82 -> 0.91, hits 0.401 -> 0.349 | 0.92 / 0.95 |
  | Pro, 0.45/0.6 | 0.55 -> 0.77, hits 0.513 -> 0.479 | 0.89 -> 0.95, hits 0.378 -> 0.348 | 0.95 / 1.00 |

  ("Doing nothing" before was standing still: the phone's let-go mark stopped the fielder where he stood.)

## The camera at a decision (the thumbs' corners)

John's thumbs sit over the bottom corners, so nothing he must read can be there. On a ball off the wall the
camera stayed on the left fielder for 9.5 s while he made Run and Back calls (no base, runner or edge arrow on
screen, the throw left under Run and Back, the tag never seen); on grounders first base sat under Back and the
"Running to 1st" hint, and on defence under the throw pad; on close plays at first the batter-runner wasn't on
screen until "Out". Fixed in the camera, not with a mini-map:

- **The corners** (`SpoonBallFraming.thumbCorners`): bottom-right the throw pad's plate, Go, Back and the runner
  hint (SE x 455 and right, y 165 and down); bottom-left the column's place, where the runner picker and the
  fielding stick sit (SE x 212 and left, y 193 and down); and the same on the wider phones (checked on every phone
  by `BaseballControlLayoutTests.testTheThumbCornersCoverTheControls`).
- **Safe points** (`Framer.addSafe`): what a player reads at a decision is kept in the follow box and out of both
  corners, with room: a runner 10 pt, a base 14, a throw target's base 24 (its 76 pt marker may reach a little
  into a corner, the base never), the ball 6. A point's box lifts smoothly over a corner as it comes across the
  screen (`safeBox`), and the shot is worked out three times round where the last put the points, so the camera
  still moves smoothly.
- **The decision framing** (`decisionFraming`, every live play): the ball (followed to the glove, held, then
  thrown, as the scene draws it), the fielder with it until the throw leaves the hand, every runner still running
  (now and a moment ahead) and the base each is going for, and the bases a throw can go to.
- **When**: the ball is followed to the catch or the pick-up as before (the catch reads as big as ever); once the
  call is in (and the catch window has closed) the camera eases out to the decision over a second, and stays with
  the play, the throw and the tag included, to the end. A quick play keeps the bases its throw can go to in the
  picture from contact, out of the throw pad's corner. A grounder in the infield keeps first base and the
  batter-runner in the picture, out of the corners, from contact. A loose ball eases into the decision as the
  fielder picks it up.
- **A fly out with nobody on**: 0.3 s after the call the camera eases in to the diamond (`flyOutShot`) rather
  than holding an empty outfield for the 2 to 2.5 s before the next batter.
- **The first shot of a fly**: the ball may sit nearer the edges while a deep fly is followed (`wideBallBox`,
  0.86 across, 0.84 up and 0.8 down against the follow box's 0.74, 0.7 and 0.62), so the first shot is not pulled
  far back and high to keep the ball, still by the plate, in the box with a deep fielder; the fielder and the
  glove ring keep their boxes.

Second playtest (video and match log), and what changed:

- **Outfield balls** (`isDeep`: the ball played 50 or more out): on outfield hits the camera stayed tight on the
  ball and the fielder for 2 to 3 s with the runners off screen, then cut out to the whole tabletop, runners 3 to
  5 px tall. Now one decision framing from contact (`looseFraming`, the ball loose in the outfield) through the
  pick-up and the throw: the ball, the fielder running it down, the lead runner (`leadRunner`, furthest round) and
  the base he goes for, and the bases a throw can go to. The other runners are left to their edge arrows. A
  catch is still followed to the glove as before, then eases out to the same framing.
- **Edge arrows**: they never showed on those plays because a runner behind the camera (by home, the camera out in
  the outfield) projects to nothing and was dropped. `Shot.projectForEdge` puts such a point far off the screen in
  the direction it lies, so the arrow points at him from the bottom edge.
- **Holding still under the pad**: while a pick is open (`Baseball.openPick`, the throw on from a bag included) the
  runners are framed over the whole pick (where they are as it opens and where they will be as it closes), so the
  picture no longer slides toward the target under the tap; after the throw they are kept as far on as the pick
  reached, so the picture doesn't pull back in as the ball leaves.
- **Settling** after an out at first: the bases where runners were put out stay in the framing, and once the play
  is on the board (`RunPlay.done`) the rig holds the framing it had as the play ended (`CameraAim.holds`) until
  the next phase, so first base no longer slides away.
- **The throw on from a bag** (`relayPickBase`): framed with the bag the ball is on and the relay's targets.
- **The thrower under the play line**: the fielder with the ball and the ball keep below `decisionTop` (0.58 of
  the half-height, SE y 79 and down) at a decision, clear of the top slot's pill.

`BaseballFollowCameraTests.checkTheRunnersAreClearOfTheThumbsAtEveryDecision` checks every runner (on an outfield
ball the lead runner; the others off screen with their arrows or clear) and the ball are on screen and clear of
the thumbs through every throw pick (once the camera has had a moment to get there), on the
SE and a wide phone, on the fielder's phone and a batting player's; the throw targets' check now keeps the base
clear of the throw pad and the column's place (its marker of the app's circles and the scoreboard). No runner
chip on the pads was needed.

## The three swings (one tap each; timing is the skill)

John: "The swing meter feels a bit slow when you start holding it down ... maybe we'd rather have just 2-3
different swing buttons, like normal swing, power swing, bunt maybe? And focus on the timing." Then, after a
playtest video: "we probably need some differentiator with power/normal/bunt for how far hits go".
`Baseball.SwingKind`, its numbers in `BaseballSwingKinds.swift`, judged on the batter's phone and recomputed by the
host as every swing is. On the wire inside the swing (`k`: `s`, `p`, `b`), with the power it stands for (0.5, 1,
0.15) so an older host judges it sensibly; a swing without `k` (an older phone) is judged by its power as before.

| | Bowl (against Swing's) | Timing window (against Swing's) | Off the spoon |
|---|---|---|---|
| Swing | 1 (0.5 x 0.45 zone units, Easy) | 1 (0.17 s x pitch and level) | the old half-power swing exactly: no boost, no lift; liners, grounders, gap hits |
| Power | 0.8 | 0.72 | 1.25 times as hard (the old full load was 1.2), only as far as the contact is squared up (`powerTransfer`), and 7 degrees more lift: a good one carries, a mistimed one pops up |
| Bunt | 1.5 wide x 1.05 tall | none to speak of (sent at the plate) | 19 to 26 field units a second (about 27 to 36 mph), on the ground in front of the plate, steered toward a line by where it met the spoon; popped up if the spoon was well under it; foul at the bowl's very edge |

Bunt is a toggle (Toggle bunt, on for the at-bat; Swing and Power greyed while it is on). A squared bunt goes by itself the moment the ball reaches the spoon if the ball's middle is on it; off it, the spoon
comes back and it is a take (`BaseballClient.takeIfPassed`). Computer batters pick too (`BaseballBot`): Power when
ahead in the count (never with two strikes) and now and then on a whim, a sacrifice bunt now and then with a runner
on first or second and fewer than two outs.

## Notes for the branches adopting it

- The pieces only draw and report. Rules, timing windows, cameras and placement stay in the game code
  (`SpoonBallLayout`, `spoonBallThumbReach`, `SpoonBallFraming`'s keep-clear rectangles). Check every new
  arrangement against `BaseballFramingTests`.
- Fielding joystick (built): `ThumbStickFace` at the touch-down point for a floating stick, its value the
  knob's offset over the stick's reach. Use `ThumbStick` for a fixed one. Value is in the unit disc, y down.
- Batting (built): the aim stick is a floating `ThumbStickFace` like the fielding one, a position stick
  (`SpoonBallAimStick.spot`). Swing is `ActionButton(kind.title, ..., size: 92)` drawn over the right half (the
  half takes the touch and swings as the thumb goes down), with Power (`PowerButton`, 92, its own touch) beside it
  and Toggle bunt (`BuntToggle`, the kit's `TogglePill`) over them, in `SpoonBallLayout.powerButton` and
  `.buntToggle`, all in `battingHUD`, so the batting shot's framing tests keep the field, the runners and the
  cards clear of them (`BaseballControlLayoutTests.testTheTwoSwingsSitSideBySideAndToggleBuntBySteal`).
- Pitching (`PitchingControls`, built): two modes, picked per phone in the lobby under "How I pitch · on this
  phone" (`SpoonBallPitchMode`, a GameCore `PhoneSetting`; stored per level, so Easy defaults to hold and Pro to
  draw until the player picks; it can also be switched mid-match from the "..." game options menu). Both throw
  the same `.pitch(Aim)`; the host and the bots don't know which. One pitch per aim (`BaseballClient.pitchSent`;
  a pause clears it, since the host may never have had the pitch).
  How the pitch came out is said once, in the pitch note up top ("Swirl, Perfect"), with a success tap for a
  Perfect (the "Perfect!" pop over the right thumb is gone: it said it twice, in a bottom corner). VoiceOver: the Throw button's value is the time left, announced at 5.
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
