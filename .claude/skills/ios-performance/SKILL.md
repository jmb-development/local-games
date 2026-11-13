---
name: ios-performance
description: Diagnosing and fixing iOS performance problems - dropped frames, SwiftUI hitches, hangs, slow launch, battery drain and a hot phone - including recording and reading Instruments traces from the command line. Use when the app feels slow or janky, a device runs hot, or before and after any change made for performance.
---

# iOS performance

Reference material copied from the Axiom project (MIT, see `LICENSE-axiom.txt`; commit ffafd3b). Measure before
changing code, and read only the file that matches the symptom; they are long.

| Symptom or task | Read |
|---|---|
| Not sure which tool fits; general slowness, CPU or memory | `references/performance-profiling.md` |
| SwiftUI views updating too often, stuttering animation, slow scrolling | `references/swiftui-performance.md` |
| The phone gets hot or the battery drains: where to start | `references/energy.md` |
| A specific energy symptom, worked through as a decision tree | `references/energy-diag.md` |
| Energy-related API details | `references/energy-ref.md` |
| The UI freezes for a second or more | `references/hang-diagnostics.md` |
| Recording and exporting an Instruments trace without the GUI | `references/xctrace-ref.md` |

## Notes for this project

- 3D frame rate and frame pacing live in the `realitykit` skill (`references/display-performance.md`).
- Apple's `swiftui-specialist` skill is the authority on SwiftUI invalidation and `@Observable`; prefer it where the
  two disagree.
- The files mention other `axiom-*` skills, `/axiom:` commands and the `xcprof` and `xcsym` tools. None of those are
  installed here. Use `xcrun xctrace` directly.
- Simulator numbers do not represent a real phone on a FaceTime call. Treat them as relative, before-and-after
  comparisons only, and say so when reporting them.
- The development laptop overheats easily: record short traces, boot one simulator at most, and shut it down after.
