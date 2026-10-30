# Local Games — Architecture

A native iOS app where nearby phones connect directly to each other (no server, no internet) and play
party games together. One phone **hosts** a session; the others **join** over MultipeerConnectivity
(Wi‑Fi + Bluetooth). Every phone shows the shared table plus that player's private hand.

## Repository layout

```
Packages/LocalGamesKit/        Swift package — ALL logic, networking and SwiftUI views
  Package.swift                every target is already declared here; do not edit it
  Sources/
    GameCore/                  the game contract (read this first): GameDefinition, GameViewContext, AnyGame, GameSimulator
    Cards/                     playing-card model, deck, hand evaluators, CardView
    MentalPoker/               BigUInt + SRA commutative encryption + verifiable shuffle/deal protocol
    RealtimeKit/               fixed-step simulation helpers, interpolation, vector math for real-time games
    Networking/                Transport protocol, InMemoryTransport (tests), MultipeerTransport (iOS), lobby + game sessions
    AppUI/                     app shell: home, lobby, join, game container, game-over; shared screen template components
    TicTacToe/                 reference game (copy its shape)
    CrazyEights/ Cheat/ HoldEm/ Werewolf/ Racing/ MemoryMatch/ Reflex/ MazeChase/   one module per game
    GameCatalog/               `GameCatalog.all: [AnyGame]` — the list the app shows
  Tests/<Target>Tests/         XCTest per module; runs on Linux
App/                           thin iOS app target (Xcode project) that links LocalGamesKit
scripts/test.sh                runs the whole suite on Linux
```

## Platform and design language

- **Minimum deployment target: iOS 26.0. Designed for iOS 27** (the current release). Build with Xcode 27 (iOS 27 SDK);
  Xcode 26 also works as long as no `#available(iOS 27, *)` code paths exist in the tree.
- iOS 26 introduced Apple's **Liquid Glass** design. Use it on purpose: system toolbars, tab bars, sheets and alerts pick it
  up automatically when built with the iOS 26 SDK; for custom floating controls use `.glassEffect(_:in:)`,
  `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, `.safeAreaBar(edge:)` for bottom action bars,
  `.scrollEdgeEffectStyle`, and `.backgroundExtensionEffect()` for hero art. Never set `UIDesignRequiresCompatibility`.
- Haptics through SwiftUI `.sensoryFeedback(_:trigger:)`, not UIKit generators. Symbol animations through
  `.symbolEffect` (SF Symbols 7 `.drawOn`/`.drawOff` are available on iOS 26).
- No deprecated API: `foregroundStyle` not `foregroundColor`, `.clipShape(.rect(cornerRadius:))` not `.cornerRadius`,
  `onChange(of:) { old, new in }`, `NavigationStack` not `NavigationView`, `@Observable` not `ObservableObject`.
- iOS 27-only APIs are allowed only for polish, behind `if #available(iOS 27, *)` with an iOS 26 fallback, and only when
  you are certain the API exists. Core functionality must work on iOS 26.
- The package manifest stays at tools-version 5.9 / Swift 5 language mode so that game code written without compiler
  feedback is not tripped up by strict concurrency; the thin app target uses Swift 6 with main-actor default isolation.

## Toolchain on this machine (Linux)

```
export PATH=/opt/swift/usr/bin:$PATH
cd Packages/LocalGamesKit
swift build --scratch-path /tmp/lg-build-$NAME          # NAME = your module, so parallel agents don't fight over .build
swift test  --scratch-path /tmp/lg-build-$NAME --filter <YourModule>Tests
```

Swift 6.0.3 toolchain, Swift **5 language mode** (tools-version 5.9). No external package dependencies — ever.
SwiftUI, Combine, UIKit, MultipeerConnectivity, CoreHaptics, AVFoundation, OSLog do **not** exist on Linux.

**UI guard convention: every SwiftUI/UIKit file or block is wrapped in `#if os(iOS)`.** (If a task brief says
`#if canImport(SwiftUI)`, use `#if os(iOS)` instead — the brief predates this rule.) Reason: the package also declares
macOS so `swift test` works on a Mac, and that build must compile only logic, never views that use iOS-only APIs such
as `fullScreenCover` or navigation-bar modifiers. Xcode builds the iOS app and compiles all views. MultipeerConnectivity
code uses `#if canImport(MultipeerConnectivity)` (it exists on macOS too). Everything else — all game logic — must
compile and be tested on Linux. `Observation` (`@Observable`) **is** available on Linux and is used by `GameViewContext`.

XCTest on Linux: a `@MainActor` test method must be `async` (`func testX() async throws`). Synchronous
main-actor tests fail to compile in the discovery shim.

## The game contract (GameCore)

Read `Sources/GameCore/GameDefinition.swift` and `Runtime.swift`; copy `Sources/TicTacToe/`.

- **Host-authoritative.** The host phone owns `State` and is the only one that runs `reduce`. After every input it
  sends `publicView(state)` to everyone and `privateView(state, for:)` to each player. Clients never see `State`.
- `reduce(&state, input) throws -> [GameEffect]` must **validate first, mutate second**; throw `GameError("…")`
  for illegal moves (the message is shown to that player as a toast). Inputs: `.action(A, from:)`, `.tick(elapsed:)`,
  `.playerLeft(id)`. Games must survive a player leaving mid-game.
- Randomness: keep a `GameRNG` (Codable, deterministic) inside `State`, seeded from `initialState(players:seed:)`.
  Never use `SystemRandomNumberGenerator` in a reducer.
- Timers: event-driven games return `.scheduleTick(after:)` and get a `.tick` later. A game whose *first* phase is
  timed implements `initialEffects(_ state:)` (default `[]`) to schedule that first tick; the host runs those effects
  right after creating the match. Real-time games set
  `GameInfo.tickRate` (e.g. 30) and get `.tick` continuously; their `PublicView` is a full snapshot and they set
  `sendsViewsUnreliably: true`.
- `result(state)` becomes non-nil when the game is over → the app shows the standings screen.
- `LocalState` + `autoActions`: client-only secrets/buffers (mental poker keys) and automatic protocol steps.
  Most games keep the default `NoLocalState`.
- **UI:** conform to `GameUI` and implement `makeView(_ context: GameViewContext<Self>) -> some View` inside
  `#if os(iOS)`. The view reads `context.publicView`, `context.privateView`, `context.localState`,
  `context.me`, `context.players`, and calls `context.send(action)`. `context.lastError` holds the latest rejection.
- **Tests:** use `GameSimulator<YourGame>` (in-memory host + clients, runs auto actions). Every game needs tests for:
  legal play through to a `result`, every illegal-action path, `playerLeft` mid-game, and `codableRoundTrip()`.

Views are sent as JSON (`GameCoding`). Keep `PublicView`/`PrivateView` small — they are re-sent whole on every change.
Don't put the full deck in a public view; put counts.

## Shared UI conventions (AppUI)

iOS 26+, SwiftUI only, portrait phones, Liquid Glass accents on a bright, kid-friendly palette. One screen template for all turn-based games:

- **Top strip** `PlayerStrip`: every player's avatar/name/colour, a badge (card count, score, chips…), and a highlight
  on whose turn it is.
- **Middle** the shared table (community cards, current trick, discard pile, grid…).
- **Bottom** `HandView`: the local player's cards, tap to select, tap again / button to play.

Use `PlayerPalette.colors[player.colorIndex]` for a player's colour everywhere. Cards render with `Cards.CardView`.
Game views must handle `context.players.count == 1` gracefully where the game supports solo.

## Networking (Sources/Networking)

- `Transport` protocol: `localPeer`, `connectedPeers`, `send(_ data: Data, to: [PeerID], mode: .reliable | .unreliable)`,
  and an event stream (`peerConnected`, `peerDisconnected`, `message(Data, from: PeerID)`). All callbacks hop to the
  main actor.
- `InMemoryNetwork` creates N linked `InMemoryTransport`s with optional latency/drop for tests.
- `MultipeerTransport` (iOS only) — service type `local-games`; host advertises, clients browse and invite.
  MultipeerConnectivity remains the transport for v1 (it discovers over Wi‑Fi and Bluetooth with no setup); the
  `Transport` protocol keeps the door open for a Network.framework / Wi‑Fi Aware transport later.
- `WireMessage` (Codable, versioned): hello, lobby snapshot, start game (gameID, seed, players), action(Data),
  publicView(Data, seq), privateView(Data, seq), actionRejected(message), effect(GameEffect), gameOver(GameResult),
  returnToLobby, ping/pong.
- `HostSession`: owns the lobby (player list, chosen game, ready state), creates the `HostGameRuntime`, applies
  actions, runs the tick loop, broadcasts views (coalesced per input; unreliable channel when the game asks),
  delivers effects, handles `playerLeft`. The host is also a player: it drives its own `ClientGameRuntime` through an
  in-process loopback, so UI code is identical for host and client.
- `ClientSession`: joins, mirrors lobby, owns the `ClientGameRuntime`, forwards actions, runs `autoActions`.
- Both expose `@Observable` state for the UI (`lobby`, `phase`, `gameRuntime`, `error`) and are fully testable on
  Linux with `InMemoryNetwork` + `TicTacToe`.

## Mental poker (Sources/MentalPoker)

SRA commutative encryption over a large safe prime: each player encrypts and shuffles the deck in turn, then the deck
is re-encrypted with per-card keys so individual cards can be dealt by releasing key shares. Cards are mapped to
quadratic residues to avoid the Legendre-symbol leak. Every player commits to keys up front and all keys are
published at the end of a hand so anyone can verify the whole deal. Hold'em uses this via `LocalState` +
`autoActions`; the host only sequences messages and never learns a secret.

## Real-time (Sources/RealtimeKit)

Host simulates at `tickRate`; clients send inputs as actions every tick; the host's `PublicView` is a snapshot with a
tick number; clients interpolate between the last two snapshots and may predict their own entity. RealtimeKit provides
the vector math, fixed-step integration helpers, a snapshot interpolation buffer, and simple 2D collision helpers.
