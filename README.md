# KTG

A native iOS party-game app for playing together while you talk: **hop on a FaceTime call, catch up, and play
a chill game**. One phone hosts, everyone on the call
joins with one tap through SharePlay, and every phone shows the shared table plus that player's private hand.
Phones in the same room can also connect **directly to each other** (no server, no internet, no accounts), and
every game can be played against the computer to kill some time. Built for iOS 26 and designed for iOS 27 with
Apple's Liquid Glass design language.

## Play over FaceTime

On a FaceTime call, open KTG and tap **Play together** (or **Play on FaceTime** on any game). Everyone
on the call gets the SharePlay prompt and lands straight in the lobby; there is nothing to browse or type. Off a call
the FaceTime controls stay hidden: start the call first. Every game works the same
as nearby play (host-authoritative, private hands stay private); messages relay through Apple's servers, so expect
50-150 ms of lag, which only Racing notices. Everyone needs the app installed (TestFlight for friends and family).
See "Testing Play over FaceTime" in [App/README.md](App/README.md).

## The games

| Game | Players | Age | Category | Notes |
| --- | --- | --- | --- | --- |
| Racing | 1–6 | 6+ | Real-time, kids, solo | Kart racer (3D chase view with avatar name signs and a minimap of everyone) at 30 Hz with client-side prediction; the host sends the circuit itself, so phones on different builds share one road. Twelve themed household circuits (Breakfast Table Loop, Toy Box Hairpins, Bubble Bath Speedway…) plus generated ones; drift to charge a boost, boost pads, rocket starts, bumper-kart collisions, and six items from sugar-cube boxes (Pepper Puff, Jelly Shield, Marble Drop, Cork Shot, Syrup Storm, Toaster Rocket), weighted to help the back of the pack. Solo = time trial without items. Computer drivers drift, use items and overtake |
| Splat Pack | 2–4 | 7+ | Real-time, party | Top-down pea-flicking duels across cluttered tables. Everyone who loses a round picks one of three perks from a catalogue of 100 (common, uncommon, rare and legendary; stat boosts, new behaviours like boomerang peas, mines and decoys, and trade-offs with real downsides) that stack into silly builds. Rarer perks show up less often, more so for players who are behind; first to 5 round wins (4 with 3+ players). Twin-stick controls with dodge roll |
| Placemat Party | 2–6 | 6+ | Party, kids | A board game in a giant kitchen, with everyone's own character: roll, hop, pick a way at the forks, save 20 crumbs and reach the golden spoon to buy it before it moves. Six items to hold and play, a pantry to buy them in, a Mouse to pay for a theft, jam traps, salt and pepper duels won by the faster tap, and a sink that floods the spoon bridge. Three maps, each with its own way round and its own trick: the kitchen counter, a cookout whose grill lid opens and shuts, and a garden where the golden spoon hides under a flowerpot. Every round ends in a 3D minigame for everyone, alone or two against two (Crumb Grab, Bumper Pan, Pea Roll, Noodle Tug, and rounds in the spirit of the app's other games: a three-lap race, an icing splat and a kickabout), or one against everyone (Rolling Pin). At the end everyone races up a giant cake for one more spoon, and two bonus spoons go out. Idle players are auto-played so nothing stalls |
| Bumper Pan | 2–6 | 6+ | Real-time, party, kids | Wind-up toy pucks on a giant frying pan: steer with a floating stick, Bonk to dash, knock everyone off. The pan starts cold (nobody goes over in the first seconds), then the safe surface shrinks; last one on wins the round, first to 4 rounds wins (3 with four or more players). Butter patches, a grippy rim that rewards a quick save, and short cast-iron and jelly pickups with a timer ring, landing nearer whoever is behind. Own puck and its bumps predicted, so hits land as the toys touch |
| Spoon Ball | 2–4 | 6+ | Real-time, party, kids | Baseball on a kitchen table with a wooden-spoon bat and a tomato. The pitcher aims, holds and lets go in the green for a Perfect pitch; the batter places the spoon ring and swings on time by their own screen (the host accepts exactly the contact the batter's phone showed). Fielders tap as a ring closes to catch. 3 innings |
| Table Kickabout | 2–4 | 6+ | Real-time, party, kids | Two-a-side football with peg figurines and a cherry tomato on the kitchen counter, played sideways: run, sprint, pass, tackle, and hold Shoot for slow motion to aim. First to 5 goals or 3 minutes. The computer runs any figurine nobody controls |
| Who Said It? | 3–8 | 8+ | Party | Made for a call: everyone answers the same prompt in secret (Catch-up, Family or a mildly Spicy pack, about 300 prompts with quick picks), then guesses who wrote each anonymous answer. The writer taps a decoy too, so nobody can tell; identical answers become a "Jinx!" card; the reveal waits for everyone to tap Next, so stories never get cut off. No computer players |
| Sketch | 2–8 | 6+ | Party, kids | Made for a call: one player draws a secret word (pick from three, about 400 words), everyone else shouts guesses and the drawer taps whoever said it. Typed guesses work too, with a private "So close!" for near misses and a feed of wrong ones to laugh at. Faster guesses score more; 2 players team up and earn up to 5 stars. Strokes stream live, simplified and capped so they fit SharePlay. No computer players |
| Chess | 2 | 6+ | Board | Full FIDE rules (castling, en passant, promotion, repetition, fifty-move rule); tap or drag to move. Computer opponent runs a pure-Swift alpha-beta engine, from beginner to full strength |
| Memory Match | 1–6 | 4+ | Kids, solo, party | Shared grid of SF Symbol picture pairs, themes change every match. Computer players remember what they see, more reliably at higher levels |

**Labs** (only in Xcode builds and TestFlight builds uploaded with `scripts/testflight.sh --labs`, behind **Show experimental games** at the bottom of Home; the App Store build has no Labs but can still join one a tester hosts):

| Game | Players | Age | Category | Notes |
| --- | --- | --- | --- | --- |
| Werewolf | 4–8 | 8+ | Social deduction, party | The app narrates: nobody moderates, nobody closes their eyes. Computer players can't talk, so they act and vote from the public record (a lone person gets a 15 s day and quicker turns) |
| Texas Hold'em | 2–6 | 12+ | Cards, party | No-limit tournament dealt with **mental poker**: no phone, not even the host, can see or rig a card; every hand is verified afterwards. Computer opponents estimate equity by simulation, read pot odds and learn each opponent's habits |
| Crazy Eights | 2–6 | 6+ | Cards, kids | Classic match-the-suit; 8s are wild. Computer opponents count the discards, track missing suits and save their 8s |
| Cheat | 2–8 | 7+ | Cards, party | Bluff, call CHEAT!, or say "I believe you" to keep it moving. Computer opponents count cards, bluff with their spare ranks and call what can't be true (vs Computer seats at least 3 of them: smaller tables can run for an hour) |
| Minefield | 2–6 | 7+ | Party, board | Made for a call: one player secretly buries mines and a treasure, the others take turns digging. The Planter sees where sweepers point, live, so keep a straight face. Dug tiles count the mines around them and sparkle next to the treasure, which shrinks in value with every dig. Everyone plants once. Computer planters guard the treasure and build decoys; computer sweepers deduce from the numbers |
| Reflex | 2–8 | 6+ | Party, kids | Five rounds drawn at random from six micro-games: Green Light, Odd One Out, Quick Math, Colour Word, Tap Frenzy, Simon. Each phone times its own reactions, so the host has no network advantage. Computer players have human-like reaction times |
| Tic-Tac-Toe | 2 | 4+ | Kids, board, party | The reference implementation every other game copies; reference computer opponent (minimax) |

## Play against the computer

No friends around, or on a plane? Every game with a cpu badge can be played offline against computer opponents
(airplane mode is fine: no radio, no permissions). Pick **vs Computer** on a game, choose how many opponents and a
difficulty: **Adaptive** (default) starts gentle and adjusts the computer after every game to keep matches close
(shown as Computer level 1-20; Easy, Medium, Hard and Expert are levels 3, 9, 15 and 20), or fix it at a preset.
Quitting a game counts as a loss, so the computer eases off. Werewolf offers presets only, because computer players
can be on your team there. "Just me", the Solo chip and the vs Computer chip on Home all list these games. Hosts can
also fill empty seats in a nearby game with computer players. Bots see only what a player sees and play by the same rules. See "Computer players" in
[ARCHITECTURE.md](ARCHITECTURE.md) to add one to a game.

## How it is built

- **Host-authoritative games.** One phone owns the game state and runs the rules; everyone else receives a public
  view plus their own private view. Every game is a pure state machine (`GameDefinition`) with no networking inside,
  so all rules are unit-tested on Linux without a phone. See [ARCHITECTURE.md](ARCHITECTURE.md).
- **SharePlay** (GroupActivities) carries the same sessions over FaceTime and Messages; **Network.framework**
  finds phones nearby with Bonjour and connects them directly over Wi‑Fi, encrypted. Both are implementations of one `Transport` protocol, so the
  game sessions don't know which one they run on.
- **Mental poker** (SRA commutative encryption over a 1024-bit safe prime, hash-derived quadratic-residue card
  encodings, commitments, end-of-hand verification) lives in its own dependency-free module, `MentalPoker`.
- **Real-time** games use `RealtimeKit`: fixed-step simulation, snapshot interpolation, prediction helpers, collision
  and track maths.
- Swift package `Packages/LocalGamesKit` holds all logic and SwiftUI; `App/` is a thin Xcode app target.

```
Packages/LocalGamesKit/Sources/
  GameCore  Cards  MentalPoker  RealtimeKit  Networking  AppUI
  TicTacToe CrazyEights Cheat HoldEm Werewolf Racing MemoryMatch Reflex Chess
  WhoSaidIt Sketch Minefield PartyBoard Bumper PerkDuel
  GameCatalog
App/                      Xcode project, Info.plist, assets, setup guide (App/README.md)
scripts/test.sh           runs the tests on Linux or macOS (tiers in TESTING.md)
scripts/check_pbxproj.py  validates the hand-written Xcode project
scripts/testflight.sh     one-command TestFlight upload (docs/TESTFLIGHT.md)
```

## Running it

**On a phone (what you actually want):** follow [App/README.md](App/README.md). Short version: open
`App/LocalGames.xcodeproj` in Xcode 26 or later, pick your team under Signing & Capabilities, run on devices
running iOS 26 or 27. Nearby play needs real devices with Wi-Fi on (the simulator has no peer-to-peer Wi-Fi). Allow the
Local Network prompt on first launch (if friends can't see each other, the Join screen and lobby point to the
setting). For TestFlight (friends and family over FaceTime): `scripts/testflight.sh`, set up once with
[docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

**Tests (Linux or macOS, no Xcode needed):**

```
scripts/test.sh                      # the PR tier: run it before you push (a few minutes)
scripts/test.sh all                  # everything (about 3,100 tests, over half an hour)
scripts/test.sh --filter HoldEmTests # one module
```

On a Mac `swift test` compiles only the logic; the SwiftUI views are compiled by Xcode for iOS.

## Status and known gaps (v1)

- All game logic, networking, crypto and real-time code is tested with `swift test` (about 2,500 tests), and the
  app builds for iOS with Xcode and runs on iPhones.
- Reconnecting: the screen stays awake during a session. If a phone still drops off mid-match (app switched, out of
  range), the host holds its seat for a minute and a half and the phone shows "Getting back to…" and rejoins the
  running match by itself. If it was the host's phone, another one hosts after about ten seconds and the match goes on;
  the old host comes back to their own seat. Leaving on purpose frees the seat at once.
- Hold'em: shuffle and lock rounds run in the background, spread over every core, so the buttons and the host's
  session stay responsive. Verification of each hand also runs in the background. Publishing keys after every hand
  means folded cards become knowable afterwards — inherent to verify-every-hand, and stated in the rules sheet.
- Mixed builds: every phone tells the host which version of each game's messages it speaks, and the lobby names
  who needs to update before a game whose messages changed can be started. Other games still play across builds.
- Release testing on phones (nearby, fake FaceTime lag, real calls, mixed builds): [docs/RELEASE_TESTING.md](docs/RELEASE_TESTING.md).
- Export compliance: the app ships its own cryptography. Decide the `ITSAppUsesNonExemptEncryption` answer before
  submitting (see App/README.md).
