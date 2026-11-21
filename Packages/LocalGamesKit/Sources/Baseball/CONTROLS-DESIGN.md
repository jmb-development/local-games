# Spoon Ball controls: the kit and where it goes

The pieces live in `BaseballControlKit.swift` (namespace `SpoonBallKit`); previews of every piece, and of the four
screens below, are in `BaseballControlKitPreviews.swift` (open either in Xcode, Canvas on).

**The idea.** Two thumbs, one job each, and the field stays the star. Everything is round. Every piece sits on the
same soft cream plate with a chalk edge, and stays quiet until a thumb is on it. The thing you press is painted
in your team's colour. Timing always uses the same three colours, picked to sit apart from both teams (Tomatoes
red, Basils green): sky blue for good, gold with a chalk edge for perfect, plum for too much. Each also has a second
cue besides colour: a chalk edge, a bigger knob, a check or a cross. Team colours never go on a timing element
(meter zones, timing rings, the gesture target). Labels are large and rounded: headline for hints and meter
captions, up to title 3 on the bases, never the 12 pt HUD caption, because the players are 6 to 8. Today's
boxes go: the square aim pad, the bread board, the thermometer, the rounded-rectangle Go/Back and the rotated-square
runner buttons.

## The pieces

| Piece | What it is | Size |
|---|---|---|
| `ThumbStickFace` / `ThumbStick` | Base ring with chevrons and a glazed knob. At rest: cream knob. Held: knob in the team colour, plus an arc on the rim showing the lean. Disabled: faded. `Face` only draws (use it for a floating stick); `ThumbStick` handles its own touches through a `Binding<CGPoint>`, and always ends with `onRelease` (lifted, cancelled by the system, or disabled under the thumb) | 148 pt base |
| `ActionButton` | Round disc with a symbol and one word. Primary is painted, secondary sits on the plate. Fires on tap, or on press and release (a hold always gets its release, even on a system cancel). Optional `TimingRing`: neutral ink progress, gold window | 108 / 76 pt |
| `HoldMeter` | Hold-and-release meter: `.arc` (240 degrees, with a caption in the middle), `.bar` or `.column`. `Zones.pitch(kind)` uses the host's bands | 168 x 112 arc |
| `BasePicker` | Four round bases on a round plate, joined by chalk base paths, with an optional "All" in the middle (the bases move out to keep the halo clear of it). Each base is `empty`, `live`, `best` (butter halo + star), `selected` (check) or `done` | 72 pt bases (58 for runners) |
| `PitchChip` | Pill with a badge, a name and a blurb, or (`compact:`) a round disc with just the badge. When picked it's painted with an outline ring | 54 pt tall; 52 pt disc |
| `GestureTrail` | Fading stroke with a chalk edge, a fingertip, an optional dashed guide, and a target that shows waiting, hit or missed | caller's frame |
| `HintPill` | A short instruction on the plate, in headline type | 40 pt tall |

Every touch target is at least 44 pt. VoiceOver gets labels, values and named actions: stick nudges, the meter's
zone in words, and the selected trait on picks. Dynamic Type works where there's room to grow; fixed discs cap
it and shrink the word to fit. Springs become short fades under Reduce Motion, and the plate turns solid under
Reduce Transparency.

## Today's controls, mapped

| Today (BaseballControls / RunnerPad / ThrowPad) | Kit piece | Where |
|---|---|---|
| Batting aim pad (zone square) + left-half drag + "Drag to aim" | `ThumbStick` (aim) + `HintPill` "Aim" on the first pitch | left thumb |
| Swing disc and its power ring | `ActionButton` primary, press/release, `progress` = load | right thumb |
| Pitch chips (Sizzler, Swirl, Simmer) | `PitchChip(compact: 52)` x 3, a column of discs beside the aim stick | left thumb |
| Zone bread board (where to pitch) | a floating `ThumbStickFace` anywhere on the left half, pushed like the batting stick; the target and its dotted pitch preview move that way. "Aim" `HintPill` until it moves | left thumb |
| Pitching hint row | `HintPill`: the pitch and what to do ("Hold the Swirl", "Let go on the gold!", "Swirl: draw a curl"); "Throw it! 5" when time runs short (replaces the aim clock) | above the right thumb |
| Bread board's press, hold, let go + heat gauge | hold mode: `ActionButton` "Throw" inside a `HoldMeter(.arc, zones: .pitch(kind))`; the whole right half is the button | right thumb |
| (new) draw the pitch | draw mode: a plate showing the pitch's shape; the dashed guide is laid under the thumb where it lands, with a `GestureTrail` and target ring | right thumb |
| Catch disc (tap anywhere) | `ActionButton` "Catch" + timing ring; the tap-anywhere layer can stay under it | right thumb |
| Chase Run / Catch / Dive disc | `ThumbStickFace` (floating, moves the fielder) + `ActionButton` Catch (primary) + Dive (secondary) | left / right |
| Throw pad (1st, 2nd, 3rd, Home) | `BasePicker`, the best throw as `.best` | right thumb |
| Throw meter ring | `HoldMeter` with `style: .column` beside the picker (a hold on a base needs a press/release hook on the picker: a small follow-up) | right thumb |
| Runner diamond + All | `BasePicker` with `centre: "All"`, 58 pt bases | left thumb |
| Go / Back | `ActionButton` Go (primary) + Back (secondary) | right thumb |
| Runner headline ("Go at the catch") | `HintPill` | over the left thumb |
| Scoreboard, turn pill, call slot, pitch note, moment cards, throw markers | not controls: unchanged | top / field |

## Screens (852 x 393 landscape; `(x)(...)` are the app's circles, `[score]` the scoreboard)

```
BATTING
+------------------------------------------------------------------+
| (x)(...)            [ turn strip ]                   [  score  ] |
|                                                                  |
|                     the pitch comes in                           |
|                                                     [ Strike 1 ] |
| ( Aim )                                                .-----.   |
|  .---.                                               .'       '. |
| (  o  )  aim stick                                   (  SWING  ) |
|  '---'                                               '. ring  .' |
|                                                        '-----'   |
+------------------------------------------------------------------+
  left thumb: move the spoon ring        right thumb: hold, let go

PITCHING: hold and let go (Easy's default)
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                      zone + target + dotted preview              |
|                                         ( Let go on the gold! )  |
|           (Siz)                                .-~gold~-.        |
| ( Aim )                                       /  .---.   \       |
|  .---.    (Swi)                                 ( THROW )        |
| (  o  )                                          '---'           |
|  '---'    (Sim)                                                  |
+------------------------------------------------------------------+
  left thumb: push to aim, tap a pitch     right thumb: hold, let go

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
|                ball in the air                                   |
|  .---.                                      ( Dive )             |
| (  o->)  move the fielder                              .-----.   |
|  '---'                                                ( CATCH )  |
|                                                        '-----'   |
+------------------------------------------------------------------+
  left thumb: run there              right thumb: catch or dive

FIELDING: throw
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                                   ( 2nd* )       |
| ( Throw it! )                             ( 3rd )        ( 1st ) |
|                                                   ( Home )       |
+------------------------------------------------------------------+
                                 right thumb: tap a base (* best)

RUNNING
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
| ( Fly ball! Wait for the catch )                                 |
|         ( 2nd )                                                  |
| ( 3rd )  (All)  ( 1st )                     ( Back )             |
|         ( Bat )                                        .-----.   |
|                                                       (  GO   )  |
|                                                        '-----'   |
+------------------------------------------------------------------+
  left thumb: pick runners                right thumb: go or back
```

## Notes for the branches adopting it

- The pieces only draw and report. Rules, timing windows, cameras and placement stay in the game code
  (`SpoonBallLayout`, `spoonBallThumbReach`, `SpoonBallFraming`'s keep-clear rectangles). Check every new
  arrangement against `BaseballFramingTests`.
- Fielding joystick: use `ThumbStickFace` at the touch-down point for a floating stick. Use `ThumbStick` for a
  fixed one. Value is in the unit disc, y down.
- Batting aim stick: `ThumbStick(value: $aim, tint: team, label: "Aim")`. Swing:
  `ActionButton("Swing", systemImage: "hand.tap.fill", tint: team, progress: load, window: sweet,
  onPress: startLoad, onRelease: swing)`.
- Pitching (`PitchingControls`, built): two modes, picked per phone in the lobby under "How I pitch · on this
  phone" (`SpoonBallPitchMode`, a GameCore `PhoneSetting`; stored per level, so Easy defaults to hold and Pro to
  draw until the player picks; it can also be switched mid-match from the "..." game options menu). Both throw
  the same `.pitch(Aim)`; the host and the bots don't know which. One pitch per aim (`BaseballClient.pitchSent`;
  a pause clears it, since the host may never have had the pitch).
  A Perfect or Good pitch pops "Perfect!" / "Good!" with a ring that turns gold in the hint's spot as the
  controls fade (`SpoonBallPitchPopView`). VoiceOver: the Throw button's value is the time left, announced at 5.
  Everything a person times counts real seconds whatever the game's pace: the time left (`BaseballClient.aimClock`),
  the hold (`BaseballClient.heldSeconds`) and a stroke's pace (scored over `Baseball.clockRate`).
  - Hold: `HoldMeter(value: needle, zones: .pitch(kind), style: .arc)` round a hold `ActionButton`, the needle
    from the client each frame. Let go in the gold for Perfect, the blue for Good; early hangs, late goes wild.
  - Draw (`SpoonBallDrawPitch`): Sizzler a quick flick up, Swirl a curl, Simmer a rainbow. The stroke is scored
    on shape, pace and finish into a release the host grades like a held one; finishing off the ring nudges the
    pitch that way (at most 0.3). The stroke is measured from where the thumb landed (the start dot), and the
    guide and ring are drawn from there too (`drawnGuide`), so what is traced on screen is what is scored; a pause
    or a mode change drops a stroke being drawn, and a mode change lets a wind-up go unthrown.
  - Places: `SpoonBallPitchingLayout`, checked in `BaseballFramingTests` on the 667, 852 and 844 phones.
- Ends are covered: `ThumbStick` calls `onRelease` and a hold `ActionButton` calls its release whether the thumb
  lifts, the system cancels the touch, the control is disabled under the thumb, or it leaves the screen. A tap
  that was cancelled or disabled before the lift does not fire.
- Why frosted rather than glass: docs/ART_DIRECTION.md 5a/5b say clear glass washes out over the light kitchen.
  So the plate is a thin material under a 72% cream wash (solid cream under Reduce Transparency): translucent
  enough to feel light, opaque enough for a 6-year-old to read.
