# Local Games

A native iOS party-game app where nearby iPhones connect **directly to each other** — no server, no internet, no
accounts. One phone hosts, friends join from the lobby, and every phone shows the shared table plus that player's
private hand. Built for iOS 26 and designed for iOS 27 with Apple's Liquid Glass design language.

## The games

| Game | Players | Age | Category | Notes |
| --- | --- | --- | --- | --- |
| Crazy Eights | 2–6 | 6+ | Cards, kids | Classic match-the-suit; 8s are wild |
| Cheat | 2–8 | 7+ | Cards, party | Bluff, call CHEAT!, or say "I believe you" to keep it moving |
| Texas Hold'em | 2–6 | 12+ | Cards, party | No-limit tournament dealt with **mental poker**: no phone, not even the host, can see or rig a card; every hand is verified afterwards |
| Werewolf | 4–8 | 8+ | Social deduction, party | The app narrates: nobody moderates, nobody closes their eyes |
| Racing | 1–6 | 6+ | Real-time, kids, solo | Arcade racer (3D chase view, or 2D top-down) at 30 Hz with client-side prediction; hold or slide a thumb on the arrows to steer; solo = time trial |
| Reflex | 2–8 | 6+ | Party, kids | Five rounds drawn at random from six micro-games: Green Light, Odd One Out, Quick Math, Colour Word, Tap Frenzy, Simon. Each phone times its own reactions, so the host has no network advantage |
| Memory Match | 1–6 | 4+ | Kids, solo, party | Shared grid of SF Symbol picture pairs, themes change every match |
| Maze Chase | 1 | 5+ | Solo, real-time | Pac-Man-style maze with four ghost personalities |
| Tic-Tac-Toe | 2 | 4+ | Kids, party | The reference implementation every other game copies |

## How it is built

- **Host-authoritative games.** One phone owns the game state and runs the rules; everyone else receives a public
  view plus their own private view. Every game is a pure state machine (`GameDefinition`) with no networking inside,
  so all rules are unit-tested on Linux without a phone. See [ARCHITECTURE.md](ARCHITECTURE.md).
- **MultipeerConnectivity** discovers phones over Wi‑Fi and Bluetooth. The transport is an abstraction, so a
  Network.framework / Wi‑Fi Aware transport can be added later.
- **Mental poker** (SRA commutative encryption over a 1024-bit safe prime, hash-derived quadratic-residue card
  encodings, commitments, end-of-hand verification) lives in its own dependency-free module, `MentalPoker`.
- **Real-time** games use `RealtimeKit`: fixed-step simulation, snapshot interpolation, prediction helpers, collision
  and track maths.
- Swift package `Packages/LocalGamesKit` holds all logic and SwiftUI; `App/` is a thin Xcode app target.

```
Packages/LocalGamesKit/Sources/
  GameCore  Cards  MentalPoker  RealtimeKit  Networking  AppUI
  TicTacToe CrazyEights Cheat HoldEm Werewolf Racing MemoryMatch Reflex MazeChase
  GameCatalog
App/                      Xcode project, Info.plist, assets, setup guide (App/README.md)
scripts/test.sh           runs the whole suite on Linux or macOS
scripts/check_pbxproj.py  validates the hand-written Xcode project
```

## Running it

**On a phone (what you actually want):** follow [App/README.md](App/README.md). Short version: open
`App/LocalGames.xcodeproj` in Xcode 26 or later, pick your team under Signing & Capabilities, run on devices
running iOS 26 or 27. MultipeerConnectivity needs real devices (the simulator can't do Bluetooth). Allow the
Local Network prompt on first launch (if friends can't see each other, the Join screen and lobby point to the
setting). For TestFlight: Archive → Distribute.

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
