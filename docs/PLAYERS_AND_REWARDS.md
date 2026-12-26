# Players, traits and rewards (design notes, not started)

Status: ideas from John's playtests in November 2026. **Gameplay comes first.** Nothing here gets built until Spoon
Ball's base running, batting and pitching feel right. This page records the ideas and the open questions so they
aren't lost.

## The problem

*Done since: every 3D game, the avatar maker and the portraits draw the same tiny person (`TinyPerson`,
[ART_DIRECTION.md](ART_DIRECTION.md) section 9). What follows is how it stood when this was written.*

Every character looks the same. In Spoon Ball and Table Kickabout every player is the same toy figure in a team
colour with dot eyes, and in Racing the driver is a peg in a helmet. Each player designs an avatar (face shape, hair,
eyes, mouth, extras, shirt colour; `AvatarLook` in `AppUI/Profile.swift`), but it is only drawn as a small portrait
in the turn strip and lobby. John always pictured a Mii-style character that is *you* in every game.

## Three layers, in order

### 1. Your avatar is your player

- **The shared toy figure gets your look.** `ToyFigure` (RealtimeKit) and `ToyFigureLook` (AppUI) draw it; Spoon
  Ball and Table Kickabout already use it.
  - Your face shape, skin tone, hair (a cap or beanie hair style sits under or replaces the team cap), eyes and
    mouth as a face decal, and extras such as glasses, freckles, headphones or a crown.
  - The team colour stays on the uniform, so teams still read at a glance from the high camera.
- **Racing.** The driver peg wears your head: your face under a helmet, or the helmet replaced by your hair style
  on an open kart.
- **Computer players and the rest of a lineup** get generated looks, seeded from their id like default avatars
  already are (`AvatarLook.seeded`). A lineup stops being nine clones.
- **No new sync needed.** Phones already send each player's `look` in `PlayerInfo`.
- **Open:**
  - How much detail survives at fielder size from the high camera? Probably just hair silhouette and skin tone; the
    face only shows in close shots (batter, pitcher, celebrations).
  - Do we need a 3D preview in the profile editor so you see your figure, not just the portrait?

### 2. Players with traits

- **Visible differences that matter in play:** a fast runner, a power hitter, a strong arm, a sure glove. In
  Spoon Ball today every runner runs the same speed and every fielder throws the same.
- **Traits should read on the figure,** for example by build or by gear, not only in a stat bar.
- **Precedent: Racing's garage** (`RaceGarageView`, `KartBuild`), where each part trades one stat for another. Keep
  that "trade-off, not strictly better" shape so a new player isn't simply outclassed.
- **Who is on your team** when you play one on one against a computer or a friend: your avatar plus a roster.
- **Open:**
  - How big can a trait gap be before games with kids feel unfair? The balance tests
    (`BaseballFlightBalanceTests`) would need a version per trait spread.

### 3. Collecting and rewards

- **Earn things for your lineup:** players to collect, and gear (spoons, mitts, caps, kart parts) that changes
  looks and, a little, traits.
- **Rewards come from playing together.** At the end of a match each phone signs a small reward receipt for the
  other: who played, the result, what was earned.
- **Tampering.** The stakes are low: this is a nicer lineup, not money or a leaderboard.
  - Every current iPhone and iPad has a Secure Enclave, so each phone can hold a key that can't be copied off it
    and sign with it.
  - Cross-signed receipts stop one phone inventing rewards alone.
  - They don't stop a modified app or two friends colluding; that would need App Attest and a server, which isn't
    worth it here.
- **Stored locally,** with an iCloud backup so a reinstall doesn't lose a collection.
- **Open:**
  - What earns a reward: a win, playing at all, milestones (first home run, first steal)? Rewarding playing at all
    keeps it friendly for kids who lose a lot.
  - Do rewards carry across games (one collection) or stay per game (a Spoon Ball roster, a garage)?
  - Is there a cap, so a long-time player's lineup doesn't crush a new friend's? Maybe gear is mostly cosmetic and
    traits stay within a band.

## Out of scope

- No money, no purchases, no ads.
- No online accounts or servers.
- No phone-motion controls.
