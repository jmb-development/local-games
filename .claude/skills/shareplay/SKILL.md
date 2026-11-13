---
name: shareplay
description: SharePlay and GroupActivities guidance - activities, session lifecycle, GroupSessionMessenger, late joiners, and state sync over a FaceTime call. Use when writing, reviewing or debugging code that imports GroupActivities, or when players on a call fall out of sync or fail to join.
---

# SharePlay

Reference material copied from the Axiom project (MIT, see `LICENSE-axiom.txt`; commit ffafd3b).

| Task | Read |
|---|---|
| How sessions, messengers and participants should be handled; common mistakes | `references/shareplay.md` |
| Exact GroupActivities API signatures and availability | `references/shareplay-ref.md` |

## Notes for this project

- Play over a FaceTime call is the core of the app, so treat anything here that affects joining or sync as high risk
  and keep changes small.
- Do not change the wire protocol version. Keep phones in sync by sending data, not by bumping the version.
- The files mention other `axiom-*` skills and coordinated media playback. Those are not installed and not relevant.
