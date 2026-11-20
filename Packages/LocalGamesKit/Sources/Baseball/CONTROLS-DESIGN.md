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
| `PitchChip` | Pill with a badge, a name and a blurb. When picked it's painted with an outline ring | 54 pt tall |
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
| Pitch chips (Sizzler, Swirl, Simmer) | `PitchChip` x 3, in a column | left thumb |
| Pitching hint row ("Press where to pitch"...) | `HintPill` | above the right thumb |
| Aim clock (kitchen timer) | unchanged; a `TimingRing` round the number fits later | top of right cluster |
| Zone bread board (press, hold, let go) | hold mode: `ThumbStick` (aim; holding winds up). draw mode: `GestureTrail` over the field | right thumb |
| Heat gauge (thermometer) | `HoldMeter(value:zones:style:)` with `zones: .pitch(kind), style: .arc` | over the right thumb |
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

PITCHING: hold and release
+------------------------------------------------------------------+
| (x)(...)                                             [  score  ] |
|                                                       .-~~~~~-.  |
| ( Sizzler )                                          / Let go! \ |
| ( Swirl   )                                             .---.    |
| ( Simmer  )                                            (  o  )   |
|                                                         '---'    |
+------------------------------------------------------------------+
  left thumb: pick a pitch         right thumb: aim, hold, let go

PITCHING: draw it
+------------------------------------------------------------------+
| (x)(...)       ( Draw to the target )                [  score  ] |
|                                            (  o  ) target        |
| ( Sizzler )                                 .'                   |
| ( Swirl   )                               .'  trail              |
| ( Simmer  )                             *  fingertip             |
+------------------------------------------------------------------+
  left thumb: pick a pitch         right thumb: draw on the field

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
- Hold-and-release pitching: `HoldMeter(value: needle, zones: .pitch(kind), style: .arc, isHolding: winding,
  caption: "Let go!")`, with the needle from the client on each frame. Draw-the-pitch: record the drag points
  with times and feed `GestureTrail` from a `TimelineView`.
- Ends are covered: `ThumbStick` calls `onRelease` and a hold `ActionButton` calls its release whether the thumb
  lifts, the system cancels the touch, the control is disabled under the thumb, or it leaves the screen. A tap
  that was cancelled or disabled before the lift does not fire.
- Why frosted rather than glass: docs/ART_DIRECTION.md 5a/5b say clear glass washes out over the light kitchen.
  So the plate is a thin material under a 72% cream wash (solid cream under Reduce Transparency): translucent
  enough to feel light, opaque enough for a 6-year-old to read.
