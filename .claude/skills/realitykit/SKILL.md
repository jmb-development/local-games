---
name: realitykit
description: RealityKit guidance for the 3D game scenes (entities, components, systems, RealityView, materials, lighting, shadows, physics, level of detail) and for frame-rate problems in them. Use when writing, reviewing or debugging any code that imports RealityKit, when a 3D scene looks wrong, or when a game drops frames.
---

# RealityKit

Reference material copied from the Axiom project (MIT, see `LICENSE-axiom.txt`; commit ffafd3b). Read only the file
that matches the task; they are long.

| Task | Read |
|---|---|
| Building or restructuring a scene: entities, components, systems, RealityView, materials, lights | `references/realitykit.md` |
| Looking up an exact API, including what is new in the iOS 26 and 27 releases | `references/realitykit-ref.md` |
| Something is invisible, mis-lit, mis-placed, slow, or out of sync between players | `references/realitykit-diag.md` |
| Frame rate, frame pacing, 120 Hz, hitches, thermal throttling | `references/display-performance.md` |

## Notes for this project

- The app is an iPhone game collection, not AR and not visionOS. Skip the anchoring, tracking and spatial sections.
- The files mention other `axiom-*` skills, `/axiom:` commands and the `xcprof` and `xcsym` tools. None of those are
  installed here. Use `xcrun xctrace` (see the `ios-performance` skill) where a file suggests `xcprof`.
- For battery, heat and CPU profiling, use the `ios-performance` skill.
