# KTG Art Direction: Warm Kitchen worlds, Game Box shell

The working spec for how KTG looks, moves and feels. The 3D and 2D game worlds are "Warm Kitchen"; since v1.1 the app
shell around them (Home, lobby, sheets, results, buttons, cards) is "Game Box": every game is a printed board-game box
on a cardboard shelf. Game Box replaced the cream-cards, serif-and-terracotta shell, which a reviewer said looked
like a template. The worlds section is built on the "Warm Kitchen" proposal, with the toy-figure
and silhouette rules from "Toybox" and the restraint, scale and accessibility rules from "Clean Kitchen" folded in.
When this file and older code or comments disagree, this file wins. `ARCHITECTURE.md`'s "bright, kid-friendly palette"
line is superseded by it.

## 1. Principles

1. **Kitchen through objects, light and material, never words.** Copy stays plain ("Host", "Start", "Lap 2 of 3",
   "You won"). No puns, no food verbs, no renamed games, no mascots, no faces on objects, no emoji.
2. **Players own the saturated colour.** Shell and set dressing are cream, wood, steel and muted glaze, so a player's
   colour is always the loudest thing on screen.
3. **The shell is printed card.** Cards, buttons, chips and lids are opaque paper and ink: tight corners, an ink
   outline and a hard offset shadow, like a box on a shelf. Liquid Glass is left only to the system bars, toasts and
   HUD capsules over dark scenes.
4. **Set down, not thrown.** Motion has weight: short travel, soft settle, one small overshoot.
5. **Readable first.** Every piece reads as a 32 pt silhouette, colour is never the only cue, text meets 4.5:1.
6. **Code-built.** SwiftUI shapes, Canvas, CoreGraphics-generated textures, RealityKit primitives and lathe meshes.
   No bundled image files.
7. **One of each per screen.** At most one pattern, two display-type moments, one box-red primary action.

## 2. Colour tokens

Raw values live in `AppUI/DesignTokens.swift` (tested), the dynamic SwiftUI colours in `AppUI/Theme.swift`. The shell's
dark mode is described in 2a; the game worlds never switch with dark mode.

### 2a. Neutrals (Game Box shell)

Dark mode is the same boxes on the navy board of a games cupboard, not an inverted kraft: paper cards turn navy, ink
outlines go deeper than the board, and the cards keep their hard shadows.

| Token | Light | Dark | Use |
|---|---|---|---|
| `AppTheme.Surface.base` | #D6B587 kraft | #1A2030 navy board | Screen background with a faint generated fibre (`AppBackground`), launch background |
| `AppTheme.Surface.card` | #FFFDF7 paper | #252D40 | Cards, box lids, rows, panels, secondary buttons |
| `AppTheme.Surface.raised` | #FFF6E6 | #2F3850 | Selected card, popovers |
| `AppTheme.Surface.oat` | #F0E2C8 | #38425C | Pills, wells, empty seats, disabled buttons |
| `Surface.tray` / `traySlot` | #C9A26E / #A9834F | #141927 / #0E121C | The lobby's punched seat tray and its slots |
| `AppTheme.Line.ink` | #1D1A17 | #0B0E16 | The printed outline (2 pt cards and big buttons, 1.5 pt small things) and the hard shadow |
| `AppTheme.Line.hairline` | #D9C8A8 | #434E68 | 1 pt separators inside a card only |
| `AppTheme.Ink.primary` | #1D1A17 | #F3EDE1 | Text (at least 7:1 on every surface) |
| `AppTheme.Ink.secondary` | #4A3B2C | #C3CAD9 | Secondary text (4.5:1 on kraft and every card) |
| `AppTheme.Ink.tertiary` | #6B5A45 | #8D97AD | Captions, disabled only; never body |
| `AppTheme.Stamp.fill` / `label` | #1D1A17 / #FFFDF7 | #F3EDE1 / #1A2030 | Knocked-out stamps: numbered steps |
| `AppTheme.Shadow.warm` | #5A3A22 | (none) | Soft contact shadow under 2D pieces on a table only |

Under Increase Contrast, `Ink.secondary` maps to `Ink.primary`, `Line.hairline` darkens and the kraft fibre is off.

### 2b. Brand accents (never player colours)

| Token | Light | Dark | Use |
|---|---|---|---|
| `AppTheme.Accent.boxRed` | #CF3A24 | #F2735C | App accent and `AccentColor.colorset`; Host, Start, the logo, the selected chip. White label in light, ink in dark |
| `AppTheme.Accent.sage` | #2F7D4F | #7CC593 | Ready / success / "Play on the call" (baize green) |
| `AppTheme.Accent.butter` | #F2B632 | #F2B632 | Current-turn glow, winner, featured badge. Fill only, ink text |
| `AppTheme.Accent.duckEgg` | #7FB7BE | #7FB7BE | Info, ice/frost effects. Fill only |
| `AppTheme.Accent.tomato` | #B3261E | #F07A6A | Destructive, errors |

**Box art** (`BoxArt`, `BoxPalette`): each featured game has a flat printed composition drawn in Canvas (Racing's
track and karts, Splat Pack's plate of peas, Placemat Party's trail and die, Bumper Pan's frying pan and wind-up toys,
Spoon Ball's diamond, tomato and spoon, Table Kickabout's gingham and fry-basket goals), in fixed printing colours that
don't change with dark mode. Other games get the plain printed field: their deep colour with a fine hatch and their
symbol in a paper roundel, until their art is drawn. Box art is never an SF Symbol on a disc.

### 2c. Player palette

Drop-in RGB change to `PlayerPalette.colors` and `PlayerTint(buttonIndex:)`. Indices, order, names and wire format are
unchanged; index 6 keeps the name "Teal". Values chosen for the best measured colour-blind separation of the three
proposals (closest ΔE: deuteranopia 18, protanopia 19, tritanopia 15; today 8 / 17 / 6).

| idx | Name | Bright (avatars, 3D paint, rings) | Bright dark-mode | Deep (button/chip fill) | Label on deep | Mark |
|---|---|---|---|---|---|---|
| 0 | Red | #DB3B36 | #EC5650 | #C0352F | white | `circle.fill` |
| 1 | Blue | #3F78DB | #6FA0F2 | #2F62C4 | white | `square.fill` |
| 2 | Green | #3A9A55 | #45A862 | #2B7A43 | white | `triangle.fill` |
| 3 | Yellow | #F9BD1F | #F9C33A | #D9A520 | ink | `diamond.fill` |
| 4 | Purple | #653399 | #7E4CC6 | #653399 | white | `star.fill` |
| 5 | Orange | #EE7424 | #F58540 | #B9561A | white | `hexagon.fill` |
| 6 | Teal | #4FCDDC | #5FD6E3 | #12808C | white | `seal.fill` |
| 7 | Pink | #EB64AA | #F07AB8 | #C23C80 | white | `heart.fill` |

- **Label rule.** `PlayerTint.darkLabelThreshold` (0.36) stays. Only Yellow deep takes ink. Bright Yellow, Teal and
  Pink prefer ink; bright Green now takes white (update that one `AppUITests` assertion).
- **Marks.** `PlayerTint.markSymbol(forIndex:)` next to `names`. Shown at 9-12 pt bottom-trailing on avatars, in
  `PlayerStrip`, scoreboards, results rows and 3D name badges; minimap dots are drawn as the mark shape. On tiny pieces
  (pellets, board tokens) show marks only when `accessibilityDifferentiateWithoutColor` is on.
- **Assignment.** `LobbyState.freeColorIndex(preferred:)` keeps a free preferred colour; otherwise it picks the free
  index with the largest minimum simulated ΔE to colours already taken (host-only, no wire change). Add a
  `PlayerTintTests` case asserting the first four picks stay ≥ 35 ΔE apart under all three simulations.
- **3D** uses the light-mode bright set always (3D never goes dark). Rings and ground markers stay `UnlitMaterial`.

### 2d. Team pairs (one app-wide convention)

| Game | Team A | Team B | Extra cue (required) |
|---|---|---|---|
| Table Kickabout | Mint #34BFCB | Mustard #F9BD1F | Mustard figures get a cream collar band |
| Spoon Ball | Tomatoes #DB3B36 | Basils leaf #7BCB6E (team-only token `TeamColor.basil`) | Basils figures get a cream torso band; Tomatoes solid |

Replaces Spoon Ball's orange/dark-green pair (worst case in review).

### 2e. Kitchen material palette (`KitchenPalette`, AppUI)

Replaces `SpoonBallScene.Palette`, `FootballWorld3D.Palette`, `Race3DScene.Palette`, `DuelColors`, `PartyColors` hexes.

| Token | Hex | Token | Hex |
|---|---|---|---|
| `linen` | #F4ECDD | `tomato` | #D8402E |
| `ginghamCheck` | tomato or #2E5FA6 at 10% (2D) / 55% (3D texture) | `leaf` | #79B54A |
| `woodLight` | #C08A5A | `butter` | #F6D66B |
| `woodDark` | #8A5A36 | `crust` | #C98A45 |
| `woodRaw` | #DCC3A0 | `cookie` | #D49A55 |
| `ceramic` | #F7F0E4 | `syrup` | #A5621E |
| `glazes` | #F2C14E, #7FB2E8, #F4A3B8, #9ED8B4 | `chocolate` | #4A2C1C |
| `steel` | #D9DCE0 | `rubber` | #2C2623 |
| `wall` (3D backdrop) | #F3E6D2 | `wallZenith` | #E9D6BC |
| `chalk` | #FBF8F2 | `contact` | #3A2618 |

No #FFFFFF or #000000 in any world: white is `chalk`, black is `rubber`. Props never use a player hex at full
saturation; glazes are pastel so a mug never reads as a piece (Kickabout goals are fry baskets).

## 3. Typography

Two bundled OFL typefaces (`AppUI/Fonts`, `AppTypeface`, registered by `KTGFonts.register()` at launch, with the
system font as fallback): **Bricolage Grotesque** for display, **Atkinson Hyperlegible** (designed for low vision) for
everything people read. Every role is built with `Font.custom(_:size:relativeTo:)` and scales with Dynamic Type.

| Role (`TextRole`) | Face | Use |
|---|---|---|
| `displayLarge` / `display` / `displaySmall` | Bricolage ExtraBold, `.largeTitle` / `.title` / `.title3` | Winner line, sheet titles, section headings |
| `boxTitle` / `spineTitle` | Bricolage 12pt Condensed ExtraBold, capitals, `.title` / `.headline` | The title printed on a box lid / spine, the logo. At accessibility sizes: regular width, the title's own case, wrapping |
| `cardTitle` | Bricolage Bold `.headline` | Card titles, player names, leaflet headings |
| `bigButton` | Bricolage ExtraBold `.title3` | Big buttons |
| `chip`, `badge` | Atkinson Bold, monospaced digits | Chips, pills, the facts on a box side |
| `eyebrow` | Atkinson Bold `.footnote`, `Ink.secondary`, sentence case | Small labels ("Playing as"). No uppercase tracked eyebrows |
| `body`, `secondary` | Atkinson Regular | Rules, taglines, footers (`Font.ktg(_:weight:)` anywhere else) |
| HUD numerals, countdown | system rounded heavy / black | Unchanged, sized for the games |

## 4. Spacing, radii, strokes, shadows

**Spacing** (`AppTheme.Spacing`): xxs 4, xs 8, s 12, m 16, l 20, xl 24, xxl 32, xxxl 48, gutter 16.

**Radii** (`AppTheme.Radius`, `style: .continuous`): tight, like die-cut card. `tiny` 3 (badges, stamps), `small` 5
(chips, pills, small buttons, chrome squares), `tile` 7 (rows, spines, big buttons), `card` 9 (lids, cards),
`sheet` 14. Shell controls are rectangles, not capsules; HUD controls in games keep their circles and capsules.

**Strokes.** `Stroke.ink` 2 pt round cards, lids and big buttons; `Stroke.inkFine` 1.5 pt round chips, pills, small
buttons, icon tiles; `Stroke.hairline` 1 pt for separators inside a card. Selected / "you": 2 pt in the player's deep
colour, offset 2 pt. Canvas outlines 1.5 pt, chalk lines 2.5 pt.

**Shadows.** Printed and hard: `Elevation.resting` 3 × 4 pt, `.lifted` 5 × 7 pt, no blur, in `Line.ink`, in both
modes. Draw it as the element's shape offset behind it, or flatten (`compositingGroup`) before `.shadow`, or SwiftUI
shadows the text too. A pressed button slides onto its shadow (a dim under Reduce Motion). `Elevation.contact` stays
the soft warm shadow for 2D pieces on a table. Shell cards are matte: no glaze.

**Pattern.** The kraft fibre behind shell screens (off under Increase Contrast and Reduce Transparency). Gingham stays
for game tables and box art.

## 5. Components

- **Box lid** (`BoxLid`, Home's featured games, the lobby hero, the detail sheet and the game curtain): box art on
  top, an ink rule, then a paper strip with the title in condensed capitals, the tagline, and the facts printed like a
  box side (players, minutes, ages, vs Computer) in joined ink-ruled cells. Ink outline, hard shadow.
- **Box spine** (`BoxSpine`, the shelf): a band in the game's deep colour with its art (or symbol on paper) at the
  end, the title in condensed capitals, the whole tagline, and the player count on the side. One column on a phone,
  two in an iPad column (`ScreenLayout.shelfColumns`).
- **Logo** (`BoxLogo`): "Kitchen Table Games" knocked out of a box-red label, turned 1.5 degrees (square at
  accessibility sizes).
- **Buttons.** Printed blocks. `.bigPrimary`: box red (or a deep colour), ink outline, hard shadow. `.bigSecondary`:
  paper. `.capsulePrimary` / `.capsuleSecondary` are the small versions. Disabled: oat, flat, tertiary outline.
- **Chips.** Paper tabs with a fine ink outline; selected = box red with a small hard shadow, `.bounce` on tap.
- **Chrome** (`ChromeCircleLabel`, the "?" and Players buttons): 32-36 pt printed paper squares in 44 pt targets;
  hide the toolbar's shared glass behind them (`.sharedBackgroundVisibility(.hidden)`).
- **Icon tiles** (`SaucerTile`): the symbol on a paper square with a fine ink outline and a 2 pt hard shadow.
- **Lobby.** The hero is the chosen game's lid; who's here sit as tokens in the punched seat tray (`SeatPips`); the
  how-to is a rule leaflet with numbers on ink stamps. Player rows are printed cards.
- **Results.** Standings land last place first, winner last (150 ms gap). Celebration: paper-cut circles and
  rectangles that fall, settle and fade.
- **Toasts.** Untinted glass capsule, auto-dismiss 1.6 s.

### 5a. HUD overlays (landscape)

- Top-leading: the Leave and menu chrome circles, 32 pt each in 44 pt hit targets (keep `GameChrome.landscapeCorner`, 92×48, clear).
- Top-centre: one glass score/status capsule. Team or player halves may use `.regular.tint(deep.opacity(0.85))` with
  white heavy-rounded numerals. Clock in an inset with `.monospacedDigit()`.
- Top-trailing: minimap or round info on glass.
- Bottom corners: controls as 72-78 pt circles (108 pt for the main action). Untinted glass with ink symbols, or a
  painted disc in the player's deep colour with a white symbol; never pastel-tinted glass.
- Max five HUD groups on screen. Nothing in the centre 50% of the play area except momentary moments (goal card,
  countdown).
- Countdown: no glass; ink numeral with a 1 pt chalk outline and `Shadow.warm` 0.45 r4 y2.
- Portrait HUDs follow the same rules with groups stacked top and bottom.

### 5b. Liquid Glass rules

Glass is for the system's bars and sheets, toasts, and HUD capsules over dark or busy 3D scenes. Never on shell
content or shell buttons (they are printed), never `.clear` over scenes, never glass on glass. Reduce Transparency:
glass falls back to `Surface.card`.

## 6. Iconography

- SF Symbols only, `.fill` for on state, outline for off. Never `.multicolor`, never `.foregroundStyle(x.gradient)`
  (remove existing gradient symbols).
- Game icons `.hierarchical` in game colour, `.semibold`. Player marks `.palette(white, deep)` or single deep colour,
  `.bold`. Toolbar `.monochrome` ink `.medium`. HUD `.monochrome` white or ink per glass contrast, `.bold`.
- Weight matches adjacent text. Timers and meters use `variableValue` (`timer`, `hourglass`, boost, charge).
- Kitchen symbols only where they honestly name the thing (`fork.knife`, `cup.and.saucer.fill`, `frying.pan.fill`,
  `carrot.fill`). `cpu` stays for computer players. Remove the decorative five-symbol row in `HomeHeader`.
- Effects: `.bounce` once per discrete event (your tap, a join, a pickup); `.drawOn` for checks and first-appearing
  result symbols; `.replace.downUp` for toggles; `.pulse` only while waiting on someone. No idle loops on Home.

## 7. Motion and haptics

`AppTheme.Motion`:

| Token | Value | Use |
|---|---|---|
| `press` | `.snappy(duration: 0.2)`, scale 0.96 | All buttons and tiles |
| `state` | `.snappy(duration: 0.28)` | Control state |
| `setDown` | `.spring(response: 0.42, dampingFraction: 0.74)` | Card dealt, piece placed, row inserted, goal card |
| `hop` | `.spring(response: 0.28, dampingFraction: 0.62)` | Pieces moving space to space |
| `screen` | `.smooth(duration: 0.45)` | Sheets, results reveal, layout changes |
| `land` | 80 ms squash to y 0.88, x/z 1.06, then `setDown` back | 3D landing, impacts, die stop |

- Entrances: 12 pt rise + fade, 40 ms stagger, cap 6 items. Current turn: butter glow or a 2° rock (1.6 s), not both.
- 3D: critically damped camera lerp (existing `k` pattern). Impacts squash, never shake; max 0.5° roll. Racing speed
  FOV kick capped at +6°.
- Reduce Motion: moves and scales become ≤ 0.2 s cross-fades, rock and stagger off, no FOV kick, no squash.

Haptics via existing `HapticKind` (no new wire cases), max one per 80 ms, never from a tick loop, only for events about
me: `light` selection, join, my tap on a piece, ball contact; `medium` something set down, collision involving me;
`heavy` goal against me, KO, race finish (sparingly); `success` I won; `warning` rejected move; `error` disconnected.
Contact may be scaled to how good it was (section 7a): a whiff `soft`, off the end `light`, a good hit `medium`, a
perfect one `heavy`, always on the hitter's own phone only.

### 7a. Feel: warnings, impacts, big moments

What makes a toy-scale game read as *things happening*, not pieces sliding about. Spoon Ball has the reference
version (`SpoonBallFeel` and `SpoonBallFeelWatch`, platform-free and unit-tested; `SpoonBallEffects` draws it; see
`BaseballFeel.swift`). Other games follow the same rules.

- **Warn first, then hit.** Anything coming at the player gets a warning they can time to: a glint beside the ball
  (its centre 1.3 radii off, at most 2.4 radii across and 80 % opaque, its bright core clear of the ball, so the
  ball is never covered) that swells over the last quarter of its flight and peaks a beat *before* the moment to
  act, gone a moment after; a
  landing marker on the table under anything falling (a dashed chalk ring on a dark edge with a dot, growing from a
  third to full as it comes down). Dashed means "coming"; solid rings mean "here, now".
- **Every impact makes something of the kitchen fly.** Contact: a quick flash (butter on a perfect hit, chalk
  otherwise) and a spray of cookie crumbs, more and further the better it was. A catch: a puff of flour at the glove.
  A drop: crumbs knocked off, falling. A throw into a glove on a base: a flour thud and a chalk ring spreading on the
  table. A slide: flour kicked up behind. Hard running: a small puff each time a foot comes down. Particles are
  crumbs (rounded cookie/crust blocks that tumble and fall), flour puffs (soft camera-facing spots that swell and
  fade) and sprinkles (glazed rods in the four `glazes`); never sparks, smoke or anything not found in a kitchen.
- **Calls on the field.** An out or a safe runner gets a small chip over the bag, runner or glove for under a second,
  the HUD's cream chip with the word and its symbol (cross for Out in tomato, tick for Safe in sage, so colour is
  never the only cue). It sets down with one small overshoot; under Reduce Motion it only fades. It never holds the
  play up, and it says the same words as the call slot, for the same runner, at the moment the host made the call
  (the runner touching the bag ahead of the throw, or the ball getting there first), never before. A
  player's own catch is called at once from their phone's judgement, but once the host's play arrives the call is
  the host's: never Out on a ball the host has dropped.
- **Big moments are short and skippable.** A home run throws sprinkles from where it lands, at most 1.5 s, a tap on
  the field fades them in 0.15 s. A diving catch gets a pinch at the glove, a double play at the bag where its
  last out is made.
- **The camera nudges, never shakes.** A push in of at most 3 % of the distance to what it looks at, with at most 0.5°
  of roll, up in about 0.07 s and back by 0.24 s, half as much on a phone that only watches. Off under Reduce Motion.
- **Timing and budget.** Every effect is a pure function of state the phone already has (the latest view and its own
  clocks), so it costs no wire change and shows on every phone together. Effects last 0.3 to 0.6 s (sprinkles
  1.4 s). Pools are built once and sized by the tier (`GraphicsProfile.particles`: crumbs 24, puffs 28, sprinkles 30
  at full), no new lists are built per frame, nothing casts a shadow, and a full pool draws fewer pieces rather than
  making more. Seeds come from the pitch, so every phone draws the same burst.
- **Reduce Motion.** No camera nudge, no footfall puffs, half the particles, half the speed and fall, sprinkles drop
  instead of fountaining, calls fade without the pop.

## 8. 3D kitchen kit

Lives in `Sources/AppUI/Kitchen/` (all `#if os(iOS)`, `import RealityKit`; no `Package.swift` change):
`KitchenMaterials.swift`, `KitchenLighting.swift`, `KitchenProps.swift`, `KitchenTextures.swift`. Every builder takes
`unit: Float` = the size of 1 cm in that scene (Spoon Ball ≈ 0.01, Racing/Kickabout ≈ 1), because world scales differ.
Games keep their own geometry but take materials, lights and props from here.

### 8a. Materials (`KitchenMaterial`, `PhysicallyBasedMaterial`, cached `static let`, never per frame)

| Recipe | baseColor | rough | metal | clearcoat / ccRough | Notes |
|---|---|---|---|---|---|
| `ceramic(tint:)` mugs, plates, bowls | tint or `ceramic` | 0.35 | 0 | 0.8 / 0.08 | specular 0.5 |
| `stoneware` foot rings, pots | #E8DCCB / #C9714F | 0.85 | 0 | 0 | |
| `toyPaint(player)` figures, kart bodies, pucks | player bright | 0.5 | 0 | 0.6 / 0.2 | Signature lacquered-toy look |
| `toyPaintDeep(player)` bases, trims | player deep | 0.6 | 0 | 0.4 / 0.3 | |
| `enamel(tint:)` mark pins, numbers, kettle | tint | 0.3 | 0 | 1.0 / 0.05 | |
| `wood(.light/.dark/.raw)` boards, spoons, table | `woodLight` / `woodDark` / `woodRaw` | 0.6 | 0 | 0.2 / 0.4 | optional grain texture |
| `linen(tint:)` / `gingham(check:)` | `linen` / texture | 0.95 | 0 | 0 | sheen white ~0.3 |
| `steel` / `steelBrushed` | #D9DCE0 / #C8CBD0 | 0.22 / 0.4 | 1 | 0 | needs IBL |
| `glazedFood(_:)` tomato, butter, jam | food hex | 0.25 | 0 | 0.8 / 0.1 | jam/syrup opacity 0.85 |
| `matteFood(_:)` crust, cookie, pea | food hex | 0.85 | 0 | 0 | |
| `rubber` tyres | `rubber` | 0.75 | 0 | 0 | |
| `glass` jars, windscreen | #E9F2F2 @ 0.35 | 0.05 | 0 | 1.0 / 0 | `.transparent`; max 2 layers; not in Racing hot path |
| `chalk` lines, pads, rings, decals | `chalk` @ 0.92 | Unlit | | | `UnlitMaterial`, no shadow |
| `contactShadow` | `contact` @ 0.22 | Unlit | | | radial-falloff alpha texture |

All recipes go through one factory that can return a `SimpleMaterial` equivalent (`KitchenMaterial.lite = true`) if
PBR misbehaves or a scene runs hot.

### 8b. Lighting rig: `KitchenLighting.install(on root: Entity, unit: Float, focus: SIMD3<Float>, span: Float, cameraYaw: Float)`

- **Key** `DirectionalLight`: colour #FFE6C4, intensity 3000, azimuth 35° to camera-left, elevation 45°, so shadows
  fall right and away. `Shadow(maximumDistance: span * 1.3, depthBias: 1.5)`. The only shadow caster.
- **Fill** `DirectionalLight`, no shadow: #D7E3F2, intensity 800, opposite azimuth, elevation 22°. Cool fill keeps
  warm scenes from going muddy.
- **IBL**: 128×64 equirect `CGImage` drawn at runtime (top `wall` with a #FFF3DD window patch at the key azimuth,
  bottom #8A6A4E table bounce) -> `EnvironmentResource` -> `ImageBasedLightComponent` on root plus
  `ImageBasedLightReceiverComponent` on model roots, exponent ~0.3. **New API here: verify the iOS 26 initialisers
  on device first.** Fallback: key + fill only, fill to 1300, ceramic roughness to 0.45.
- **Shadows**: only moving heroes (figures, karts, ball, die) cast; static props and decals
  `DynamicLightShadowComponent(castsShadow: false)`. Every moving hero also gets `contactShadow(radius:)` scaled by
  1/(1 + height × 0.02).
- 3D scenes never switch to dark mode; only the SwiftUI chrome does.

### 8c. Textures (`KitchenTextures`)

256×256 `CGImage` drawn once with CoreGraphics, cached, `TextureResource` (semantic `.color`, mipmaps): gingham,
linen weave, wood grain (sine-perturbed bands), tea-towel stripe, radial contact falloff, vertical sky gradient. Tile
with `textureCoordinateTransform.scale`. One textured cloth plane replaces many stripe entities. Generated detail
normal maps (`detailNormal`) are added on the high tier only.

**Surfaces with depth** (`KitchenSurfaces`, platform-free and unit-tested; `KitchenTextures.surface`,
`KitchenMaterial.surface(_:base:second:...)`). A scene's few biggest surfaces should never read as flat colour.
Each pattern bakes its light and shade into the colour (so the depth shows on every tier, even with no normal map),
averages out to its palette colour from across the table, tiles exactly, and gives a height for a normal map:

- `gingham`: woven, thread over thread; the thread on top shows its colour, so a single band is half coloured and
  the crossings fully; rounded threads in light and shade, a little fibre. `linen` is the same weave with no check.
- `board`: long grain with wandering latewood lines, pores along the grain and a few fine knife marks.
- `chocolate`: two raised squares per bar segment, bevelled down to a darker groove, lit from the top left; glossier
  (roughness 0.35, clearcoat 0.5) because tempered chocolate shines.
- `cookie`: crumb and pits at three sizes, toasted in patches.

Unlike the kit's other detail maps, a surface's normal map is added on the **standard** tier too (iPhone 12): it is a
handful of textures for the scene's largest surfaces, not one per prop. The simple tier keeps a flat colour at the
pattern's average. The textures are worked out off the main thread before the scene is built
(`KitchenTextures.prewarmSurfaces`, awaited in the `RealityView`'s make), so the first frame doesn't hitch.

### 8d. Camera, background, haze

- **Tabletop** grammar (Spoon Ball, Kickabout, any 3D board): vertical FOV 38-45°, elevation 35-55°, never below 25°.
  - Owner exemption: Spoon Ball's camera follows the ball in play (the ball and the fielder going for it, pieces at
    about their chase-shot size with plenty of field round them: a big field, not big pieces)
    rather than holding the whole field, because the owner asked for it so catches and fielding feel real
    (`SpoonBallFraming.aim`). Limits: elevation at least 35° and FOV 38-45° throughout, only short eased moves (no
    mid-play cuts or jolts), and Reduce Motion falls back to the fixed shots, cut to.
  - Owner exemption: Spoon Ball's views along the pitch (`SpoonBallFraming.batting`, `plateSide`, `moundSide`)
    look along the pitch rather than down on the table, because the owner asked for a broadcast's strike-zone
    camera: today 22 to 25° down; with the toy people the batting shot is the low strike-zone camera from the
    catcher's place (about level, the catcher put away, FOV 42) and the pitcher's own view a long lens from well
    behind the mound (11.5° down). Limits: only while a pitch is aimed and thrown; the play keeps the grammar.
- **Chase** grammar (Racing): existing wide FOV, never below 18° elevation.
- Every scene: unlit gradient sky dome `wall` (horizon) -> `wallZenith`, and a matching SwiftUI `.background(wall)` so
  letterboxing never flashes. Racing outdoor themes keep their sky, warmed 10% toward #FFE0B8.
- Haze (no fog in RealityKit): props beyond 60% of far distance lerp up to 35% toward the horizon at build time
  (`tinted(towardHorizon:)`); the cloth/ground fades to `wall` over its outer 35% via texture. No hard horizon edge.

### 8e. Prop list (`KitchenProps`, each `(unit:, tint:) -> Entity`)

One shared `lathe(profile: [SIMD2<Float>], segments: 24)` mesh builder plus `generateBox(cornerRadius:)`, cylinder,
sphere, cone and the existing `ring()`.

- **Crockery**: mug (lathe + torus-segment handle), teacup + saucer, bowl, plate with rim (lathe), jug, egg cup,
  butter dish.
- **Wood**: chopping board (rounded box, end-grain edge, handle hole), wooden spoon (ellipsoid bowl + capsule handle),
  rolling pin, bread board.
- **Cloth**: `tableTop(span, cloth: .linen | .gingham(colour) | .wood)`, folded tea towel (bent boxes), placemat
  (rounded box, stripe border), napkin.
- **Metal**: fork, knife, spoon (extruded profiles), toaster, kettle, frying pan (lathe + handle), colander.
- **Food**: cherry tomato with stem, pea, lemon, cookie with chips, cracker, bread loaf/slice, sugar cube, jam jar.
- **Play pieces**: `figure(paint:deep:mark:look:)` peg figurine (legacy: the miniature toy person, section 9, is
  the default figure for the kitchen games): deep base disc (1.4× body) carrying the enamel mark
  pin, capsule body in `toyPaint`, sphere head in avatar skin at 0.85× body width, ~2.5 heads tall, two `rubber` unlit
  dot eyes, no mouth. `die(face:)`. `playerMarker(index:)`: the mark shape as an unlit ground decal (replaces plain
  rings).
- **Utility**: `contactShadow(radius:)`; name badge restyled to a `Surface.card` cream card with hairline, avatar disc
  in player colour.

Rules: one hero colour per prop at most; everything else cream, wood or steel. Silhouette rule: recognisable as a
solid 32 pt silhouette, at most 3 primitives per readable part, no detail under 6% of object height. Optional outline
(inverted hull, scale 1.03-1.04, `rubber` unlit, `faceCulling = .front`) for figures, karts, ball and goal baskets only,
off by default, capped ~120 extra entities. Budget ~250 draw calls per scene.

## 9. Per-game notes

- **The miniature toy person (shared default figure).** The kitchen games read as miniature people playing in a
  giant kitchen, so their players are the small chunky toy person Spoon Ball introduced: `ToyFigure` (proportions,
  poses, meshes; RealtimeKit, tested on Linux) built in RealityKit by `ToyFigureLook.figure(palette:outfit:scale:)`
  and posed by `ToyFigureRig` / `ToyFigureState` (AppUI/Kitchen). A game picks its colours
  (`ToyFigurePalette`, e.g. `init(key:team:)` from a `TeamStyle`), its outfit (`ToyFigure.Outfit`: team cap, cream
  band, oven mitt on one hand) and its people-to-table `scale`, and adds its own poses on top of the shared stand,
  run, lean and reach. Spoon Ball and Table Kickabout use it; Splat Pack moves to it next. The peg
  figurine (`KitchenProps.figure`, 8e) is legacy until they do.
  - **People, not copies.** The figure is a particular person: a player's character (`AvatarLook`) on the
    shared body (`ToyFigure.Person`, `ToyFigure.models(_:person:)`, RealtimeKit; built by
    `ToyFigureLook.figure(palette:outfit:scale:look:)`). The player's own figure is their character; every other
    player on a team is a teammate generated from a seed (the team's side and who is on it,
    `AvatarLook.lineup`), the same on every phone with nothing sent, and spread on purpose (every skin tone, every
    build and height pairing, six or more hair styles a nine-a-side team, no two within four parts of each other).
    What the person changes: the head's shape (round, soft square, tall, wide; never shallower in front than the
    plain head, so the face stays out under the brim), skin, ears, hair as 3D pieces for each style (shaped to
    show under a team cap at the sides and back: curls, a bun out the back, long hair down it, so a cap never
    hides who someone is), glasses and headphones, the look's own cap or beanie or a crown when no team cap is
    worn (the headwear is its own slot, `ToyFigure.Headwear`, for later cosmetics; a held thing like the mitt is
    its own model), the build (torso and limbs thinner or broader) and the height (head higher or lower over a
    longer or shorter torso). All cosmetic: no joint moves, so every pose, grip, reach, hitbox, speed and rule is
    the plain figure's.
    The hair is sculpted toy hair: a shell over the head and locks along its edge (scalloped, long and short in
    turn), sideburns, a fringe under the brim, curls, buns, a ponytail or braids, with a cut for each style
    (`AvatarLook.cutNames`: short, side part, crop, fringe; curly, big curls, coils, curly top; long, ponytail,
    braids, bob; four buns; two mohawks; spiky or messy), so two people under the same cap still look different.
    The body has rounded shoulders, a collar, a deep hem on each sleeve, a mitten hand with a thumb, socks and a
    two-tone shoe, and a shape (straight, round middle, broad shoulders). The kit below the team's (undershirt
    sleeves, socks, shoes) comes in quiet colours that sit with any team, or the team's own; with none chosen the
    parts are the colours they always were. Each material reads as itself up close (`ToyFigurePalette.
    personRoughness`): satin skin, glossy sculpted hair, matte cloth, lacquered hats and shoes, matte rubber. A
    generated team wears one kit of socks, and the match's seed (the one the host already sends to start it) mixes
    into the lineup, so the same friends meet new teammates each match and every phone builds the same ones.
  - **Cosmetic slots** (`ToyFigure.Cosmetics`): a hat in the headwear slot (over the team cap only if it says so)
    and a held item in one hand, both parts of meshes the figure already draws, so still ten draws. Only the shapes
    live here (placeholder bucket hat, visor, beret, pennant and trophy, shown with DEBUG
    `-LGDebugScreen lineup -LGDebugCosmetics`); what exists, who earned it and how it is sent are the cosmetics
    system's to decide.
  - **A painted face with a mouth** (owner-approved, replacing dot eyes and no mouth): eyes, brows, mouth,
    cheeks, freckles and facial hair painted on the front half of the head by the 2D portrait's own painter
    (`AvatarPainter.paintFigureFace`), in the portrait's proportions to the head (small, well-spaced features:
    the eyes only a little bolder than the portrait's, about 1.4 pt at a deep fielder's 34 pt, a few pixels; the
    Nov 24 screenshots had them nearly twice that, so happy arcs merged into a band and dots filled the glasses), in toy proportions (the eyes just below the head's middle, a 3D nose just under them, the mouth
    below that, the same layout in the portrait, `AvatarPainter.layout`), and still low enough that the game's 26
    to 35 degree cameras see most of each eye under the brim on every head shape (`ToyFigurePersonTests`).
    Glasses are 3D rims centred on the painted eyes, tipped to the face's curve, the bridge over the nose. The
    person's cap ends in a rolled band with a shorter rounded brim coming out of it, tipping down a little (not a
    flat board out of the crown's middle), short and high enough to keep those eyes in view from the game cameras. The icon and the figure are clearly the same person. Eye styles: dots,
    happy, sleepy, wide, wink, shades, lashes, bean and focused (the last three appended, so older builds wrap
    them round).
  - **Budget.** Still ten draws and two shadow casters a figure, one material: one small texture a figure, the
    atlas (`ToyFigure.Atlas`: 16 colour cells on the left, the face square on the right; 128 x 64 on the low tier,
    256 x 128 standard, 512 x 256 high), shared by every figure that looks the same. Meshes are cached by shape
    (the head by head, hair, extra, height and cap; the chest by build, height and band; limbs by build). About
    4,400 triangles for the plain figure, under 9,500 for the busiest person (coils under a cap with glasses).
- **Racing.** Toaster-bodied karts in `toyPaint` with a `steelBrushed` toaster shell and enamel mark on the roof,
  cookie wheels in `matteFood(cookie)`. Kitchen tracks dress the verges with `KitchenProps` (shadowless, hazed).
  Migrate `RaceTheme` / `KitchenMeshes` onto shared props so cookie, tomato and board match every game. Heaviest scene:
  `lite` materials allowed, no `glass` material, outlines only if frame time allows. HUD: place in heavy rounded
  `.largeTitle`, "LAP 2 / 3" eyebrow, minimap with mark-shaped dots.
- **Spoon Ball.** Bread-board infield with flour lines on a blue gingham cloth, small dinner plates for bases, a
  bigger plate for home, a cookie-cutter strike zone, a chocolate-bar wall, an oven mitt for the catcher.
  Wooden-spoon bat in `wood(.light)`, tomato ball in `glazedFood`. Teams Tomatoes / Basils (2d) with the required
  torso band. Backdrop moves to `wall`.
  - Spoon Ball's players are the shared toy person above (`SpoonBallFigure` is `ToyFigure` plus Spoon Ball's
    poses; built in `SpoonBallLook.figure` through `ToyFigureLook`), because the game needs to show which way each player
    faces, that the batter holds the spoon in both hands, where the glove is, and a throw; a peg or a salt shaker
    shows none of that to a 6-year-old. Each is still a toy, not a character: rounded boxes and balls, about three
    heads tall, 6 units to the top of the cap (a tall person a little more). A cap in the team colour with a deep
    brim that points where the figure looks, the player's or a generated teammate's head with a painted face (see
    "People, not copies" above), a team torso (the Basils with the cream band),
    team sleeves and bare forearms, deep legs, rubber shoes, and a linen oven mitt with a blue cuff on each
    fielder's glove hand. Posed only by turning joint entities (running from speed, reaching, throwing, the
    batter's grip, the catcher's crouch into the big mitt); nothing allocated per frame.
  - Draw budget. A figure is one mesh on each of its ten joints in one material, its team's toy-paint palette
    (`KitchenMaterial.palette`: a small texture of colour cells, each with the separate material's roughness and
    clearcoat; every part samples the middle of its cell), so ten draws; only the chest and the head cast shadows
    (two shadow draws; the contact shadow grounds the feet). With the contact shadow and the team ring (one
    two-colour mesh) a ringed fielder or runner is 12 draws, the pitcher, catcher and batter 11. With the bases
    loaded the figures with their rings and contact shadows are 153 draws (7 x 12 + 3 x 11 + 3 x 12), and about
    163 all told on a review recount, down from about 284; the whole scene is about 270 (it was about 390 with
    the separate-part figures, about 240 to 270 with the salt shakers), plus about 26 shadow draws for the figures. Counted on Linux from the part list (`BaseballFigureMeshTests`); on device, check the
    frame time in the field shot with runners on.
  - Readability at the smallest size (a deep fielder, about 34 pt tall on an SE): the brim sticks out past the
    face by over 4 pt, the eyes are about 2.4 pt dots, the mitt about 6 by 5 pt (hand-sized since the Nov 23 evening playtest: a rounded
    palm with a cupped lip and a thumb lobe on a snug cuff over the wrist, a muted cream in satin on a cuff in the team's
    deep, so it reads as part of the kit rather than a block; it was 8 by 6). The eyes sit low on the face and
    the brim high at the crown's widest, so from the game's 26 to 35 degree cameras most of each eye shows under
    the brim, facing the camera or turned 30 degrees from it (a ray-cast test, `BaseballFigureTests`).
  The spoon is rigid, one size (about 1.6 figures long), and never stretched: at contact it crosses the aim ring
  wherever the rules allow it, by the batter's hands moving to the ring's height, a short step and a lean, and the
  bowl turning flat for a low ring, never by stretching (`SpoonBallSwing`). A remote swing snaps to its ring.
  Before the swing the batter waits in a ready stance, the spoon up and back over the rear shoulder, clear of the
  zone; the count-in draws it on back and the swing brings it round from there.
  - The arms stay outside the torso (the Nov 23 screenshots had both going through the chest): the chest faces the
    hands, with only a little of the spoon's coil, and each elbow bends the way that keeps its arm clear
    (`SpoonBallFigure.cleared`, `clearElbows`; the shared rig's `Drive.elbows`, nil for every other game). The
    forearms and hands never enter the torso's rounded box and the sleeves' middle lines stay outside it
    (`BaseballBattingArmsTests`); both hands stay on the handle.
  - Left and right hands (`AvatarLook.bats`, `.throwing`, each person's choice in the Body tab; generated teammates
    and computers about three in ten bat left and one in four throw left). A left-handed batter stands in the left
    batter's box (both boxes are chalked) and is drawn as the exact mirror of a right-handed one swinging at the
    mirrored ring (`SpoonBallSwing.Pose.mirrored`, the shared rig's `Drive.mirrored`: joints only turned, never
    flipped, so a face and a side parting stay the person's own); the batting camera is centred on the plate, so
    it frames a lefty as the mirror. The spoon mark turns round so its neck points at a lefty's hands. A
    right-handed pitcher holds the tomato on the third-base side of the mound and winds up as the mirror of the
    left-hander every pitcher was drawn as (`Baseball.drawnPitcherThrowsLeft`), and their own camera is the mirror
    too, over the glove-side shoulder (`ShotKind.moundThird`); a fielder wears the mitt on the hand they don't throw
    with, and a right-handed catcher is drawn mirrored. Mirroring keeps the figure at ten draws. The arms clear each
    batter's own torso, a stocky build and broad shoulders included (`ToyFigure.Person.torso`).
  - The tomato in play is drawn at most `ballHeldMost` (2.8) times its size (2.1 at 40 units from the camera, 2.7
    at 80): it was held to a fixed size on screen, 4.6 to 8 times its size across the outfield, bigger than a deep
    fielder's head. Beside a 34 pt deep fielder it is about the size of the fielder's head (9 pt); further off it is
    found by its chalk ring, which keeps more of the old size (`ballRingScale`, up to 1.6 times the tomato's), and
    its shadow. The pitch in the batting and plate-side shots is unchanged (it never asks for more than 1.6).
  - Proportions: one knob, `SpoonBallProportions.figureScale` (0.4, with the zone fitted to the batter's knees and
    chest, `zoneFit` 1: the toy scale the camera is designed for; 1.0 and 0 give the look the game was built
    with, exactly). Everything sized to a person follows
    it: the figures, the spoon, the mitts and the catcher's big one, the plates, team rings, contact shadows and
    mark tokens, the footprint, the zone (size and height over the batter's feet) and its frame, the box and
    where the batter and catcher stand, and the pitcher's hand and release (the pitch's pull scales with it, so its
    shape in zone units holds). It never changes a rule: the field, the wall clearance (fixed; the footprint must
    fit inside it), the tomato, timings and the host's judging do not follow it. At 0.4 a base path is about 11
    figure-heights; the cameras' shots have a design for each look (`SpoonBallFraming.toyShare`), and
    `BaseballProportionsTests` and the camera tests check both.
  - The strike zone is a thin frame (a slim, shallow enamel band with a chalk hairline and a very faint fill),
    not a glass box: it marks the zone without covering the batter and the pitch.
  Fielders (not pitcher or catcher) and runners stand in a thin team ring, team deep on a chalk edge (one mesh),
  raised over every flour and chalk line (`SpoonBallLayers`). The team deeps keep a clear lightness step (1.6:1); Basils
  controls use a darker green (`TeamStyle.controlFill`) so their white labels reach 4.5:1.
- **Table Kickabout.** Chopping-board pitch (`wood`, chalk lines) on gingham cloth (replaces cool #D6E3F7 table and
  #E6EDFA backdrop). Goals are wire fry baskets on their side, wide and low: team-coloured frame and handle, see-through steel mesh. Mint / Mustard figurines, mark-shaped
  ground markers. The players are the shared toy person (`KickaboutFigure`: team cap, Mustard with the cream band, 45
  scene units to the cap) with Kickabout's own poses: a kick that swings through, the poke tackle with a foot jabbed
  out, the slide feet first along the board, the dive, dizzy arms out. Goal: the basket billows and settles, cream card with "Goal" in serif `.largeTitle` and scorer avatar,
  `setDown`, clears after 1.4 s; `heavy` for the conceding side's own player only, `medium` for scorers.
- **Splat Pack** (2D `DuelCanvas`). Tablecloth arena in `KitchenPalette` (linen + 10% gingham). Pellets and players
  drawn with `toyFill`. Splats use player bright colour at 0.85 with soft edges; never cover marks or names. Perk
  rarity uses tiers of ink/terracotta/butter, not new hues.
- **Placemat Party** (3D, `PartyBoard/Views/Stage`; shots in `Stage/StageCamera.swift`). A giant kitchen the players are
  tiny in, never a printed board: each map (`Maps/BoardMap+<Name>.swift`) is a place with real things to walk over and
  one trick of its own. The counter has a sink that floods, a wooden spoon for a bridge, a toaster that throws you up to
  a shelf and a towel to slide down. The cookout is a picnic table in the yard: a grill whose lid shuts the short way for
  two rounds in four and whose coals flare, a tray of hot dogs, and a spatula that flips you up on the cooler. The garden
  hides the golden spoon under one of seven flowerpots, with a hose that sweeps the plank through the carrots, a mushroom
  that bounces you up on the stump and a gutter to slide down. Spaces are small food you stand on, one shape and colour per kind
  (`SpacePieces`). People are the shared toy figure in their own look, bigger than life so faces read. The camera takes
  the shot for the moment (`StageShotKind`) inside the part of the screen the HUD leaves free. Minigames (`ArenaScene`)
  happen on a plate, a pan, a baking tray, a biscuit and chopping boards in the same kitchen (`RoundScenery`: sardine-tin cars on cookie
  wheels round a loaf, icing in everyone's colour, a pitch walled with breadsticks, a rolling pin
  someone balances on), upright, with the controls under the arena. The last
  one is a race up a party cake (`CakeScenery`), its steps, candles and cherries all food. The board and the arenas take
  turns in one 3D view (`PartyStage`), changing over behind a cover: two at once is hundreds of megabytes on an iPad.
- **Bumper Pan** (2D Canvas). Frying pan in `castIron`-dark #2E2D2C with a warmer rim highlight; heat shown as a
  terracotta-to-butter radial glow shrinking with the usable area; butter patch in `butter` at 0.6 with a soft sheen
  line. Pucks are `toyFill` discs in player bright with a deep rim and the avatar; cast iron pickup dark matte, jelly
  pickup translucent glaze.
- **Card games** (Crazy Eights, Cheat, Hold'em, Memory, others using `Cards.CardView`). Table: `linen` (Hold'em may
  use a deep felt green #2F6B4F as its one exception). Cards are cream card stock #FFFDF8 with hairline, radius
  `tiny`-to-`small` scaled to card size, `Elevation.contact` at rest and `lifted` when held. Red suits use
  `Accent.tomato`, black suits `Ink.primary`. Deal and play with `setDown`. Chips/stacks in muted glazes, not player
  colours, except the player's own seat ring.

### 9a. 2D helper: `GraphicsContext.toyFill(_ path:, colour:, deep:, lift:)`

Draws (1) contact shadow (offset y = 2 × lift, blur 3, `Shadow.warm` 0.18), (2) fill, (3) top highlight (white 0.35 ->
0 over top 40%, clipped), (4) 1.5 pt edge in the deep colour. Used by every 2D table game for pieces.

## 10. Accessibility checklist

Text ≥ 4.5:1 (large bold ≥ 3:1); never colour alone (marks, team bands, text labels); Dynamic Type everywhere;
Reduce Motion, Reduce Transparency, Increase Contrast and Differentiate Without Colour all honoured; HUD readable at 50%
screen brightness and with a FaceTime PiP covering a corner; test all 8 player colours side by side in each 3D scene.

## 11. DON'Ts

- No puns, food wordplay, chef/cook verbs, renamed games or cute copy. Plain sentences in errors and empty states.
- No emoji anywhere, including toasts, names and debug-visible strings. SF Symbols only.
- No mascots, no faces on objects or food (avatars and figurines only).
- No bundled images, textures or icon files; everything is code-drawn.
- No names or looks borrowed from commercial games.
- No clutter: one pattern per screen, max five HUD groups, one hero colour per prop, no idle decorative loops.
- No pure #000/#FFF in worlds, no black shadows in 2D, no coloured glows (except current turn), no gradients on
  symbols, no `.multicolor`, no `.clear` glass over scenes, no glass on glass, no glass content.
- No uppercase tracked eyebrow labels, no capsule-everything, no soft blurred card shadows, no SF Symbol on a disc as
  a game's art in the shell.
- No wire/protocol version bumps for any of this; colours, marks and assignment are local or host-only.

## 12. Order of work

1. Tokens in `Theme.swift`, `PlayerPalette` values, `PlayerTint.markSymbol`, assignment in `LobbyState`, colorsets,
   CVD test.
2. Shell: Home, Lobby, Game Over, cards, buttons, glass rules.
3. `AppUI/Kitchen/` kit, adopted first in Table Kickabout as the reference, then Spoon Ball, then Racing.
4. 2D: `toyFill`, `KitchenPalette` swap in Splat Pack, Placemat Party, Bumper Pan, then card games.
