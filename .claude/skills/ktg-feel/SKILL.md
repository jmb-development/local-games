---
name: ktg-feel
description: How this app (KTG) should feel in play - smooth frames, immediate controls, and no visible difference between playing a computer, a phone in the same room, or a phone on a FaceTime call. Covers the real-time architecture, the reported smoothness problems, what to measure and what must not change. Use before touching a game's frame loop, camera, snapshot interpolation, prediction, input sending or anything done per frame.
---

# KTG feel

The goal for this version: a match against the computer, against a phone in the room and against a phone on a
FaceTime call should all feel the same, and all feel smooth.

## How the real-time games work

Read "Real-time" and "Playing over FaceTime" in `ARCHITECTURE.md` first. In short:

- The host runs the simulation on a fixed tick and sends snapshots. The host is also a player, through an in-process
  loopback, so a solo game against the computer runs the same client path as a networked one.
- Each client keeps a `SnapshotBuffer` (`RealtimeKit/`), draws other players interpolated about 100 ms behind, and
  predicts its own player at "now" (`Racing/RaceClient.swift`, `Racing/RacePrediction.swift`,
  `Football/FootballClient.swift`).
- 3D scenes redraw on RealityKit's `SceneEvents.Update`. Input goes out from a separate loop that sleeps 33 ms.
- Frame state lives in plain classes, not observable ones, so a frame does not invalidate SwiftUI views.

Because a solo game uses the same path, a smoothness problem that shows against the computer is not a network
problem. Look at the frame loop, the camera, the interpolation clock and per-frame allocation first.

## Reported problems

These are the owner's descriptions, not diagnoses. Find the cause before changing code.

- Racing: "screen tearing". iOS does not tear, so expect one of: the camera or world jittering between frames,
  uneven frame pacing, hitches, or render time drifting against the snapshot clock. A chase camera magnifies all of
  these because the whole world moves with it.
- Table Kickabout: characters "feel a bit jank" and performance "isn't perfect". Separate the two: movement and
  animation quality, and frame time.
- Spoon Ball: the game itself "doesn't feel good" to play, on top of how it looks. Its batting, pitching and
  fielding feel are open for redesign.
- Everywhere: play should feel seamless, including against the computer.

## Device targets

- The owner tests on an iPhone 18 Pro (120 Hz screen).
- The phones that matter most are iPhone 14 and newer. They should be smooth with the full look.
- The owner also has an iPhone 12 Pro (A14 chip, 60 Hz screen). It should be playable at a steady frame rate with
  reduced graphics. It is the floor, not the focus.
- Graphics scale by phone tier: weaker phones get cheaper graphics. Use one shared tier setting for the whole app
  (for example low, standard, high), decided once from device capability, that every 3D scene reads. Anything
  expensive (extra shadow-casting lights, shadow resolution and range, dense props, particles, transparency,
  high-resolution generated textures, 120 Hz rendering) hangs off that tier. `KitchenMaterial` already has a `lite`
  switch; fold it into the tier rather than keeping two mechanisms.

## Method

1. Find the cause by reading the code before editing. Do not boot a simulator or record traces: the owner's laptop
   overheats, and one agent at the very end does a single simulator pass.
2. Look for: work done every frame that could be done once (mesh, material and texture creation, entity churn),
   SwiftUI views that re-render every frame or on every snapshot, HUD state updated more often than it changes,
   camera smoothing that depends on frame time or mixes two clocks, and shadow or light cost.
3. Prefer fixes that can be proved without a screen: a unit test on the timing maths, an allocation moved out of
   the frame loop, a view that provably stops invalidating.
4. Logic changes need tests. Run only the affected module: `scripts/test.sh --filter RacingTests`.
5. The `ios-performance` and `realitykit` skills hold the reference material, including how the final pass should
   measure.

## Limits

- Anything that can only be judged on a phone or on a call goes on a list for the owner to test, with exactly what
  to look for. The owner judges by playing, not by reading reports.
- No full test-suite runs; filter to the module you touched.
- Do not bump the wire protocol version. If phones need new data, send it as data.
- Do not change game rules or balance while fixing feel, except Spoon Ball, where the play itself is being
  reworked. Elsewhere, if a fix needs a rule change, stop and report it.
- Prediction and interpolation are covered by tests in `RacingTests`, `FootballTests` and `RealtimeKitTests`. Keep
  them passing and add a test for any timing bug fixed.
