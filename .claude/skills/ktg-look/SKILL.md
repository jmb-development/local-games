---
name: ktg-look
description: How this app (KTG) should look - the Warm Kitchen art direction, the "toy on a real kitchen table" recipe for 3D game scenes, camera framing, HUD rules and how to check visual work. Use before changing anything a player sees - a 3D scene, a camera, a character model, a HUD, a menu, a colour or an animation.
---

# KTG look

The full spec is `docs/ART_DIRECTION.md`. It wins over older code and comments. Read the sections that match the
task before writing code: section 5 for components, 7 for motion, 8 for the 3D kitchen kit, 9 for per-game notes,
11 for the list of things never to do. `docs/LAUNCH_NOTES.md` has the Racing polish plan and the Kickabout fixes.

## The recipe for every 3D game

Table Kickabout is the reference. Open `Football/FootballWorld3D.swift` and `Football/FootballLook.swift` before
restyling another game. What it gets right:

1. A toy on a real table: a tray or board sitting on a counter, framed by kitchen props at the edges.
2. Toy characters: the shared miniature toy person (`ToyFigure`), rounded boxes and balls, nothing detailed enough
   to look wrong.
3. Few colours: two team or player colours on warm neutrals, and the HUD uses the same colours.
4. Props that are part of the game (fry baskets for goals), not decoration alone.
5. A fixed, high, angled camera that shows the whole play area. No horizon to fill.
6. A solid, warm, rounded HUD. Glass only for chrome floating over content, and never over a light scene.

## Hard rules

- Everything is built in code: SwiftUI shapes, generated textures, RealityKit primitives and lathe meshes from
  `AppUI/Kitchen/`. No bundled image files.
- Use the kit: `KitchenLighting.install`, `KitchenMaterial`, `KitchenProps`, `KitchenTextures`. Do not hand-roll a
  light rig or a material that the kit already has.
- Colours, spacing, radii and motion come from `AppTheme` and `DesignTokens`. No literal hex values in views.
- Cameras follow `AppTheme.TabletopCamera`: 38 to 45 degrees field of view, 35 to 55 degrees elevation, never below
  25 (18 for the Racing chase camera). One exemption: Spoon Ball's batting shot is a behind-the-plate strike-zone
  view about 22 degrees down (`SpoonBallFraming.batting`), because the owner asked for it by name.
- Owner exemption from item 5 (a fixed camera showing the whole play area): Spoon Ball's ball-in-play camera
  follows the ball and the fielder going for it, so catches and pick-ups feel real; the owner asked for
  it (the whole field need not be on screen when the camera readjusts well), with the scale coming from a field
  that feels big, not from bigger pieces: they read about the size they do in the chase shot. Its limits: it keeps
  the tabletop grammar (elevation at least 35 degrees, field of view 38 to 45), every move is a short eased one
  (no cuts mid-play, no jolts), and under Reduce Motion it falls back to the fixed shots, cut to
  (`SpoonBallFraming.aim`, checked by `BaseballFollowCameraTests`).
- Owner exemption from item 2 (peg figures): Spoon Ball's players are small chunky toy people
  (`SpoonBallFigure`, `SpoonBallLook.figure`), so a child can see which way each one faces (the cap's brim), the
  batter's two-handed grip on the spoon, the fielder's oven mitt and a throw. They stay toys: rounded boxes and
  balls, team colour on the cap and torso (the Basils' cream band), one mesh a joint in one material (ten draws a
  figure), posed only by turning joint entities with shared meshes. Each is a person (owner-approved): the
  player's own character, or a teammate generated from the team (`AvatarLook.lineup`), with their head shape,
  hair (showing under the cap), skin, build, height and a painted face with a mouth drawn by the 2D portrait's
  painter (`ToyFigure.Person`, `ToyFigureLook.figure(...look:)`; one small atlas texture a figure). Keep them
  readable at a deep fielder's 34 pt and inside the draw budget (docs/ART_DIRECTION.md section 9, checked by
  `BaseballFigureTests` and `BaseballFigureMeshTests`).
- Characters and the things a player must track stay fully inside the frame on the smallest supported iPhone in
  landscape, clear of the HUD, the joystick area and the Dynamic Island.
- Players own the saturated colour. Set dressing is cream, wood, steel and muted glaze.
- Plain copy. No puns, no emoji, no mascots, no faces on objects.
- Every piece reads as a 32 pt silhouette, colour is never the only cue, text meets 4.5:1.
- 3D scenes never go dark, including in dark mode.

## What this version is for

The owner wants a graphics and design upgrade across the whole app, aiming at a 1.0 candidate. Every game should
look like it belongs beside the best one. A full redesign of a screen or a scene is allowed where a touch-up would
not get there; say which you chose and why.

"Better graphics" here means, within the code-built rule: richer lighting and shadows, better materials and
generated textures, more and better props, a real room around each play area, depth and atmosphere, smoother
character motion, and small touches of life (settle, bounce, dust, a wobble). It does not mean imported models or
image files.

Known problems:

- Spoon Ball: the scene does not look good; it needs the full recipe.
- Placemat Party: the board camera does not frame the characters correctly.
- Table Kickabout: character movement and animation feel rough.
- Racing: the world around the track is thin (see the polish plan in `docs/LAUNCH_NOTES.md`), and the owner wants
  a clear step up in how it looks.
- The games outside the featured six have never had the pass the featured ones got. Judge each one fresh.

## Checking the work

- Do not boot a simulator. The owner's laptop overheats. One agent at the very end of the work does a single
  simulator pass; everyone else works from the code.
- Because nobody is looking at the result while working, be conservative about anything that cannot be reasoned
  out from numbers: check camera framing with arithmetic (field of view, distance, the play area's size, the
  smallest supported screen's aspect ratio and safe areas) and write the calculation in a comment or the report.
- Views only compile for iOS: `swift test` skips them. Compiling is checked by one build at the end, so write view
  code carefully and keep to APIs already used in the codebase or documented in the installed skills.
- Finish with a short list for the owner: what changed on screen, and what to look at on a real phone.
- Do not change the wire format or networking code as part of a look change.
