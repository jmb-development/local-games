# KTG

A native iOS party-game app for playing together while you talk: **hop on a FaceTime call, catch up, and play
a chill game**, like checkers over Skype with a parent on a business trip. One phone hosts, everyone on the call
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
| Crazy Eights | 2–6 | 6+ | Cards, kids | Classic match-the-suit; 8s are wild. Computer opponents count the discards, track missing suits and save their 8s |
| Cheat | 2–8 | 7+ | Cards, party | Bluff, call CHEAT!, or say "I believe you" to keep it moving. Computer opponents count cards, bluff with their spare ranks and call what can't be true (vs Computer seats at least 3 of them: smaller tables can run for an hour) |
| Texas Hold'em | 2–6 | 12+ | Cards, party | No-limit tournament dealt with **mental poker**: no phone, not even the host, can see or rig a card; every hand is verified afterwards. Computer opponents estimate equity by simulation, read pot odds and learn each opponent's habits |
| Who Said It? | 3–8 | 8+ | Party | Made for a call: everyone answers the same prompt in secret (Catch-up, Family or a mildly Spicy pack, about 300 prompts with quick picks), then guesses who wrote each anonymous answer. The writer taps a decoy too, so nobody can tell; identical answers become a "Jinx!" card; the reveal waits for everyone to tap Next, so stories never get cut off. No computer players |
| Sketch | 2–8 | 6+ | Party, kids | Made for a call: one player draws a secret word (pick from three, about 400 words), everyone else shouts guesses and the drawer taps whoever said it. Typed guesses work too, with a private "So close!" for near misses and a feed of wrong ones to laugh at. Faster guesses score more; 2 players team up and earn up to 5 stars. Strokes stream live, simplified and capped so they fit SharePlay. No computer players |
| Minefield | 2–6 | 7+ | Party, board | Made for a call: one player secretly buries mines and a treasure, the others take turns digging. The Planter sees where sweepers point, live, so keep a straight face. Dug tiles count the mines around them and sparkle next to the treasure, which shrinks in value with every dig. Everyone plants once. Computer planters guard the treasure and build decoys; computer sweepers deduce from the numbers |
| Werewolf | 4–8 | 8+ | Social deduction, party | The app narrates: nobody moderates, nobody closes their eyes. Computer players can't talk, so they act and vote from the public record (a lone person gets a 15 s day and quicker turns) |
| Placemat Party | 2–6 | 6+ | Party, kids | A board game on a kitchen table: roll, hop, pick a fork (the risky Cutlery Bridge, the Sugar Bowl shortcut), land on crumb piles, Fortune Cookies, Lazy Susan swaps and Salt & Pepper Standoffs. Win Golden Spoons by completing secret recipe cards, sealed-bid Bake-offs and hidden end-of-game awards. Every round ends with one of ten minigames for everyone (Crumb Grab, Plate Shove, Pea Roll, Pancake Flip, Blind Egg Timer, Ice Cube Curl, Sprinkle Count, Shopping List, Whisk Race, Bubble Trouble). Idle players are auto-played so nothing stalls |
| Racing | 1–6 | 6+ | Real-time, kids, solo | Kart racer (3D chase view with avatar name signs and a minimap of everyone) at 30 Hz with client-side prediction; the host sends the circuit itself, so phones on different builds share one road. Twelve themed household circuits (Breakfast Table Loop, Toy Box Hairpins, Bubble Bath Speedway…) plus generated ones; drift to charge a boost, boost pads, rocket starts, bumper-kart collisions, and six items from sugar-cube boxes (Pepper Puff, Jelly Shield, Marble Drop, Cork Shot, Syrup Storm, Toaster Rocket), weighted to help the back of the pack. Solo = time trial without items. Computer drivers drift, use items and overtake |
| Bumper Pan | 2–6 | 6+ | Real-time, party, kids | Wind-up toy pucks on a giant frying pan: steer with a floating stick, Bonk to dash, knock everyone off. The safe surface shrinks; last one on wins the round, first to 3 rounds wins. Butter patches, cast-iron and jelly pickups. Own puck predicted for instant feel |
| Splat Pack | 2–4 | 7+ | Real-time, party | Top-down pea-flicking duels across cluttered tables. Everyone who loses a round picks one of three perks from a catalogue of 100 (common, uncommon, rare and legendary; stat boosts, new behaviours like boomerang peas, mines and decoys, and trade-offs with real downsides) that stack into silly builds. Rarer perks show up less often, more so for players who are behind; first to 5 round wins (4 with 3+ players). Twin-stick controls with dodge roll and a one-thumb auto-flick mode |
| Reflex | 2–8 | 6+ | Party, kids | Five rounds drawn at random from six micro-games: Green Light, Odd One Out, Quick Math, Colour Word, Tap Frenzy, Simon. Each phone times its own reactions, so the host has no network advantage. Computer players have human-like reaction times |
| Memory Match | 1–6 | 4+ | Kids, solo, party | Shared grid of SF Symbol picture pairs, themes change every match. Computer players remember what they see, more reliably at higher levels |
| Maze Chase | 1 | 5+ | Solo, real-time | Pac-Man-style maze with four ghost personalities |
| Chess | 2 | 6+ | Board | Full FIDE rules (castling, en passant, promotion, repetition, fifty-move rule); tap or drag to move. Computer opponent runs a pure-Swift alpha-beta engine, from beginner to full strength |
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
- **SharePlay** (GroupActivities) carries the same sessions over FaceTime and Messages; **MultipeerConnectivity**
  discovers phones nearby over Wi‑Fi and Bluetooth. Both are implementations of one `Transport` protocol, so the
  game sessions don't know which one they run on.
- **Mental poker** (SRA commutative encryption over a 1024-bit safe prime, hash-derived quadratic-residue card
  encodings, commitments, end-of-hand verification) lives in its own dependency-free module, `MentalPoker`.
- **Real-time** games use `RealtimeKit`: fixed-step simulation, snapshot interpolation, prediction helpers, collision
  and track maths.
- Swift package `Packages/LocalGamesKit` holds all logic and SwiftUI; `App/` is a thin Xcode app target.

```
Packages/LocalGamesKit/Sources/
  GameCore  Cards  MentalPoker  RealtimeKit  Networking  AppUI
  TicTacToe CrazyEights Cheat HoldEm Werewolf Racing MemoryMatch Reflex MazeChase Chess
  WhoSaidIt Sketch Minefield PartyBoard Bumper PerkDuel
  GameCatalog
App/                      Xcode project, Info.plist, assets, setup guide (App/README.md)
scripts/test.sh           runs the whole suite on Linux or macOS
scripts/check_pbxproj.py  validates the hand-written Xcode project
scripts/testflight.sh     one-command TestFlight upload (docs/TESTFLIGHT.md)
```

## Running it

**On a phone (what you actually want):** follow [App/README.md](App/README.md). Short version: open
`App/LocalGames.xcodeproj` in Xcode 26 or later, pick your team under Signing & Capabilities, run on devices
running iOS 26 or 27. MultipeerConnectivity needs real devices (the simulator can't do Bluetooth). Allow the
Local Network prompt on first launch (if friends can't see each other, the Join screen and lobby point to the
setting). For TestFlight (friends and family over FaceTime): `scripts/testflight.sh`, set up once with
[docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

**Tests (Linux or macOS, no Xcode needed):**

```
scripts/test.sh                      # everything (about 1,000 tests)
scripts/test.sh --filter HoldEmTests # one module
```

On a Mac `swift test` compiles only the logic; the SwiftUI views are compiled by Xcode for iOS.

## Status and known gaps (v1)

- All game logic, networking, crypto and real-time code is tested with `swift test` (about 1,000 tests), and the
  app builds for iOS with Xcode and runs on iPhones.
- Reconnecting: the screen stays awake during a session. If a phone still drops off mid-match (app switched, out of
  range), the host holds its seat for 25 seconds and the phone shows "Reconnecting…" and rejoins the running match
  by itself. Leaving on purpose frees the seat at once.
- Hold'em: shuffle and lock rounds run in the background, spread over every core, so the buttons and the host's
  session stay responsive. Verification of each hand also runs in the background. Publishing keys after every hand
  means folded cards become knowable afterwards — inherent to verify-every-hand, and stated in the rules sheet.
- Mixed builds: phones on different builds of the app may not understand each other's game messages. Install the
  same build on every phone.
- Export compliance: the app ships its own cryptography. Decide the `ITSAppUsesNonExemptEncryption` answer before
  submitting (see App/README.md).
