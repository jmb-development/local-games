# KTG — Architecture

A native iOS app where nearby phones connect directly to each other (no server, no internet) and play
party games together. One phone **hosts** a session; the others **join** over peer-to-peer Wi‑Fi
(Network.framework). Every phone shows the shared table plus that player's private hand.

## Repository layout

```
Packages/LocalGamesKit/        Swift package — ALL logic, networking and SwiftUI views
  Package.swift                every target is already declared here; do not edit it
  Sources/
    GameCore/                  the game contract (read this first): GameDefinition, GameViewContext, AnyGame, GameSimulator,
                               computer players (Bots.swift, BotRuntime.swift, BotArena.swift)
    Cards/                     playing-card model, deck, hand evaluators, CardView
    MentalPoker/               BigUInt + SRA commutative encryption + verifiable shuffle/deal protocol
    RealtimeKit/               fixed-step simulation helpers, interpolation, vector math for real-time games; the shared characters (TinyPerson, posed by ToyFigure.Drive)
    Networking/                Transport protocol, InMemoryTransport (tests), DirectLinkTransport (iOS), lobby + game sessions
    AppUI/                     app shell: home, lobby, join, game container, game-over; shared screen template components
    TicTacToe/                 reference game (copy its shape)
    CrazyEights/ Cheat/ HoldEm/ Werewolf/ Racing/ MemoryMatch/ Reflex/   one module per game
    Chess/ WhoSaidIt/ Sketch/ Minefield/              (call games: Who Said It?, Sketch, Minefield)
    PartyBoard/ Bumper/ PerkDuel/                     (Placemat Party board game + minigames, Bumper Pan, Splat Pack)
    Baseball/ Football/                               (Spoon Ball and Table Kickabout: landscape 3D sports)
    GameCatalog/               `GameCatalog.all: [AnyGame]` — the list the app shows
  Tests/<Target>Tests/         XCTest per module; runs on Linux
App/                           thin iOS app target (Xcode project) that links LocalGamesKit
scripts/test.sh                runs the tests on Linux or macOS (tiers in TESTING.md)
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
SwiftUI, Combine, UIKit, Network, CoreHaptics, AVFoundation, OSLog do **not** exist on Linux.

**UI guard convention: every SwiftUI/UIKit file or block is wrapped in `#if os(iOS)`.** (If a task brief says
`#if canImport(SwiftUI)`, use `#if os(iOS)` instead — the brief predates this rule.) Reason: the package also declares
macOS so `swift test` works on a Mac, and that build must compile only logic, never views that use iOS-only APIs such
as `fullScreenCover` or navigation-bar modifiers. Xcode builds the iOS app and compiles all views. Network.framework
code uses `#if canImport(Network)` (it exists on macOS too). Everything else — all game logic — must
compile and be tested on Linux. `Observation` (`@Observable`) **is** available on Linux and is used by `GameViewContext`.

XCTest on Linux: a `@MainActor` test method must be `async` (`func testX() async throws`). Synchronous
main-actor tests fail to compile in the discovery shim.

Linux has no `simd` module: `RealtimeKit/SIMDLinux.swift` supplies the `simd_*` functions the logic uses, so
`import simd` goes inside `#if canImport(simd)`. CoreGraphics types like `CGSize` aren't `Hashable` there, so a
type holding one writes its own `==` and `hash(into:)`.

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

iOS 26+, SwiftUI only, portrait phones (action games may go landscape, see below), in the Warm Kitchen design system (see "Design system" below; glass only on floating chrome). One screen template for all turn-based games:

- **Top strip** `PlayerStrip`: every player's avatar/name/colour, a badge (card count, score, chips…), and a highlight
  on whose turn it is.
- **Middle** the shared table (community cards, current trick, discard pile, grid…).
- **Bottom** `HandView`: the local player's cards, tap to select, tap again / button to play.

Use `PlayerPalette.colors[player.colorIndex]` for a player's colour everywhere. Cards render with `Cards.CardView`.
Game views must handle `context.players.count == 1` gracefully where the game supports solo.

### Landscape games (AppUI `GameOrientation.swift`, `GameOrientationView.swift`)

The app is portrait (home, lobby, join, results, card and turn-based games). An action game, or one phase of a game,
can ask for landscape from **any view at any depth** of its game view:

```swift
ArenaView(context: context).gameOrientation(.landscape)          // whole match
if view.phase == .board { BoardView() }                          // portrait board...
else { MinigameView().gameOrientation(.landscape) }              // ...landscape minigame
```

- `.gameOrientation(_ : GameOrientation)` (`.portrait` / `.landscape`) sets `GameOrientationPreferenceKey`. The most
  deeply nested declaration on screen wins; among siblings the later one wins; nothing declared = portrait.
- `GameContainerView` reads it while the match is playing and calls `OrientationController.shared.apply(_:)`
  (narrows the mask that `GameOrientationAppDelegate` reports and calls `UIWindowScene.requestGeometryUpdate`).
  Info.plist allows portrait + both landscapes; the app target installs the delegate with
  `@UIApplicationDelegateAdaptor`. `SessionContainerView` (match over, Leave) and `RootView` (session closed)
  restore portrait, so results, lobby and home are always portrait.
- **The curtain** (`GameCurtain.swift`, `GameCurtainCard`): an opaque, centred "Starting Spoon Ball…" card covers
  every turn of the window, so no game or shell screen is ever drawn in the wrong shape. Entering, it is up from
  the Starting phase (from Home's vs Computer / solo sheets, from the tap on Start: the sheet slides away over it
  and the session cover appears over it without a slide) until the container has the declaration, iOS has turned
  and settled; then it fades off the game. Leaving a landscape match (Leave, match over, round ended) it fades in
  over the game, the window turns to portrait under it, then it fades off the results/lobby or slides away with the
  session. Debug builds log each step to the console as `[orientation] +ms …`.
- **Chrome in landscape:** the navigation bar and status bar hide and the home indicator auto-hides; Leave plus a
  menu (How to play, host's End this round) float as two quiet 32 pt glass circles (44 pt hit targets,
  `ChromeCircleLabel`, the same as the portrait toolbar) at the top-leading corner of the safe area. Keep important game UI out of `GameChrome.landscapeCorner` (92 x 48 pt from the safe area's top-leading
  corner). The reconnect pill floats top-centre. Game content gets the rest of the safe area (notch / Dynamic
  Island side included); extend backgrounds with `.ignoresSafeArea()` yourself.
- `@Environment(\.gameOrientation)` is the orientation the container applied. Lay out from real geometry
  (`GeometryReader` / `onGeometryChange`) since rotation animates.
- If iOS has not rotated 1.5 s after a request (it normally does at once), a "Turn your phone sideways" pill shows.
- Pure rules (`GameOrientation.resolved/combine/matches`) are tested in `AppUITests/GameOrientationTests`.

### First-time hints (AppUI `GameHints.swift`, `GameHintView.swift`)

- On this phone's first match of a game, short hints teach its controls one at a time. All the copy is in
  `GameHintCatalog` (by game id). `SessionContainerView` makes one `GameHints` per match (active only when
  `AppModel.hasPlayed` was false before the match was recorded) and passes it down as `\.gameHints`.
- A game reports with `hints?.complete(GameHintCatalog.ID.x)` (the player did it) and `hints?.cue(id, ready)` (its
  moment: my turn, play on, an item in hand). A hint ends when done or after its time on screen; never on the wire.
- Placement: the game's `.gameHintSlot(.below/.above/.center/.fromTop/.fromBottom, busy:)`, or
  `.firstHintRow(id)` on a row that steps aside for it, else its toast slot (treated as a toast), else the top, where it
  covers what the game says there: give every game a place clear of its score, turn line and clock, for a hint of two
  lines, and check it on the pictures ([docs/SCREENSHOTS.md](docs/SCREENSHOTS.md)). "Show hints again" in the How to play sheet restarts them. Tests: `AppUITests/GameHintsTests`,
  `GameCatalogTests/GameHintCoverageTests` (every 1.0 game has hints).

## Design system (AppUI: "Game Box" shell, "Warm Kitchen" worlds)

The spec is `docs/ART_DIRECTION.md` (it wins over older code and comments). The shell is "Game Box": every game is a
printed board-game box on a kraft cardboard shelf (a navy cupboard board in dark mode), with paper cards, 2 pt ink
outlines, hard offset shadows, tight corners and a box-red accent; Bricolage Grotesque for display and Atkinson
Hyperlegible for reading, both bundled. The game worlds stay "Warm Kitchen": toys on a real kitchen table, player
colours chosen for colour-blind separation plus a shape mark per player. No puns, no emoji, no mascots, no bundled
images: everything is drawn in code (the fonts are the only bundled files).

- **Tokens, platform independent** (`AppUI/DesignTokens.swift`, unit-tested in `AppUITests/DesignTokensTests`):
  `HexColor` (0xRRGGBB, `luminance`, `contrast(with:)`, `mixed(with:amount:)`, `tinted(towardHorizon:)`),
  `ThemeColor` (light / dark / Increase Contrast), `DesignTokens.Surface/Line/Ink/Stamp/Accent` raw values (`Line.ink`
  is the printed outline and hard shadow; `Surface.tray/traySlot` the lobby's seat tray), `DesignTokens.label(on:)`,
  `BoxPalette` (the box art's fixed printing colours), `KitchenPalette` (world colours), `TeamColor` / `TeamStyle`,
  `AppTheme.Spacing` (xxs 4 ... xxxl 48, gutter 16), `AppTheme.Radius` (tiny 3, small 5, tile 7, card 9, sheet 14),
  `AppTheme.Stroke` (`ink` 2, `inkFine` 1.5, hairline 1), `AppTheme.Elevation` (.resting / .lifted with a hard
  `printOffset`, .contact soft), `AppTheme.Motion` numbers, `AppTheme.TabletopCamera`, `AppTheme.HUD`.
- **Fonts** (`AppUI/Fonts`, a package resource, with their OFL licences): `AppTypeface` (names, files, the Dynamic Type
  base sizes; tested), `KTGFonts.register()` (called by `RootView`; registers them and the navigation bar title font;
  the system font is the fallback if one fails), `Font.ktg(_:weight:)` (Atkinson) and `Font.ktgDisplay(_:condensed:heavy:)`
  (Bricolage), both `relativeTo:` their text style.
- **SwiftUI** (`Theme.swift`, `KitchenStyle.swift`, `ButtonStyles.swift`, `BoxArt.swift`): `AppTheme.Surface/Line/Ink/
  Stamp/Shadow/Accent/Label`, `AppTheme.accent` (box red), `AppTheme.Motion.*` + `resolved(_:reduceMotion:)`;
  `.textRole(_:)` (display roles, `boxTitle` / `spineTitle` printed capitals that fall back to regular width at
  accessibility sizes, cardTitle, eyebrow in sentence case, HUD roles), `.elevation(_:)`, `.cardSurface(...)` (paper,
  ink outline, hard shadow), `.printedEdge(_:)`, `SaucerTile` (a printed icon tile), `SectionHeader`, `ChipButton`,
  `InfoPill`, `AppBackground` (kraft with generated fibre), `BoxArt` / `BoxArtKind` (drawn art for the featured
  games, the plain printed field for the rest), `BoxLid`, `BoxSpine`, `BoxSideFacts`, `BoxLogo`, `SeatPips` (tokens in
  the seat tray), `.hudGlass(...)`, `HUDPill`, `CountdownNumeral`, player marks, `GinghamPattern`,
  `GraphicsContext.toyFill`; button styles `.bigPrimary` / `.bigSecondary` and `.capsulePrimary` /
  `.capsuleSecondary` (printed blocks that press onto their shadow), `.pressable`, `.hudControl(...)`;
  `ChromeCircleLabel` / `.printedChrome()` (the small printed chrome squares).
- **Player colours** (`PlayerTint.swift`, values in GameCore `PlayerPalette`): same 8 indices and names;
  `PlayerTint(index:shade:)` with `.bright` / `.brightDark` / `.deep`, `PlayerTint(buttonIndex:)` = deep,
  `PlayerTint.markSymbol(forIndex:)` (circle, square, triangle, diamond, star, hexagon, seal, heart),
  `Color(adaptivePaletteIndex:)` for the shell (3D keeps `Color(paletteIndex:)`). GameCore `PaletteVision`
  simulates colour blindness and `mostDistinctFreeIndex(taken:)` picks the free colour easiest to tell apart (for the
  host's colour assignment).
- **3D kitchen kit** (`AppUI/Kitchen/`, iOS only, RealityKit): `KitchenMaterial` (ceramic, stoneware, toyPaint,
  toyPaintDeep, enamel, wood, linen, gingham, steel, steelBrushed, glazedFood, matteFood, rubber, glass, chalk, unlit,
  contactShadow; cached; `lite` swaps to `SimpleMaterial`), `KitchenLighting.install(on:unit:focus:span:cameraYaw:)`
  (warm key #FFE6C4 3000 lux, 35 degrees camera-left, 45 up, only shadow caster; cool fill #D7E3F2 800; generated
  image-based light with a key + fill fallback), `KitchenTextures` (gingham, linen, wood grain, tea towel, contact
  falloff, horizon fade, mark decals; `TextureResource(image:withName:options:)`), `KitchenMeshes` (lathe, torus,
  ring), `KitchenProps` (plate, mug, bowl, teacup, saltShaker, fork, knife, spoon, woodenSpoon, choppingBoard,
  rollingPin, fryingPan, cherryTomato, pea, lemon, cookie, breadLoaf, broccoli, tableTop, skyDome, figure, die,
  playerMarker, contactShadow, nameBadge, addOutline, castsShadows). Every builder takes `unit` = 1 cm in that scene.
  3D scenes never go dark; tabletop cameras use 38-45 degree FOV and 35-55 degree elevation (never below 25).

## Networking (Sources/Networking)

- `Transport` protocol: `localPeer`, `connectedPeers`, `send(_ data: Data, to: [PeerID], mode: .reliable | .unreliable)`,
  and an event stream (`peerConnected`, `peerDisconnected`, `message(Data, from: PeerID)`). All callbacks hop to the
  main actor.
- `InMemoryNetwork` creates N linked `InMemoryTransport`s with optional latency/drop for tests.
- `LaggedTransport` wraps any transport and holds back what this phone sends (latency, jitter, dropped unreliable
  messages). The app uses it for the test-build **Fake FaceTime lag** setting (`SimulatedLag`, under Show
  experimental games), so FaceTime-like play can be felt with phones in one room. Nearby play only.
- `SharePlayTransport` — play over FaceTime / Messages via GroupActivities; see "Playing over FaceTime (SharePlay)".
- `NearbyTransport` (protocol on top of `Transport`: role, discovered hosts, join state, invite, rejoin token) is
  what the Join and Rejoin screens and `AppModel` use; `NearbyRadio.make(displayName:role:)` builds the phone's one.
  Shared limits and keys (`DiscoveredHost`, `InviteRetryPolicy`, name clamping) are in `NearbyService.swift`.
- `DirectLinkTransport` (`#if canImport(Network)`), the only nearby radio since 1.1 — Network.framework over peer-to-peer
  Wi-Fi, never cellular: Bonjour `_ktg-direct._tcp` (the TXT record carries the host's `PeerID`, session name and
  rejoin token), one TCP connection per phone with fast keep-alive, frames of `DirectFrame` (kind byte + 4-byte
  length) starting with a `DirectHello` each way. The hellos swap X25519 public keys made for that connection, and
  every later frame is encrypted (`DirectLinkSecurity.swift`, CryptoKit: ChaCha20-Poly1305, one key per direction), so
  nobody else on the Wi-Fi can read or change it; it doesn't prove who the other phone is. A listener or browser that
  iOS shut (it does that to suspended apps) is replaced for as long as the game runs, and returning to the foreground
  always makes a new listener, so a phone that dropped can find the game again. `.unreliable` rides the same connection but is skipped while
  `maxUnreliableInFlight` sends to that phone are still queued. The pure half (`DirectLinkWire.swift`) is
  testable on Linux. Wi-Fi only (no Bluetooth). It replaced MultipeerConnectivity (1.0, service `local-games`) after
  issue 75: phones next to each other with no Wi-Fi network could see each other's games but never join. 1.0 phones
  and 1.1 phones can't play together; the Join screen listens for 1.0's `_local-games._tcp` advertisements
  (`OlderVersionScout`, never connects) and shows "ask them to update" when one is nearby.
- `WireMessage` (Codable, versioned): hello, lobby snapshot, start game (gameID, seed, players), action(Data),
  publicView(Data, seq), privateView(Data, seq), actionRejected(message), effect(GameEffect), gameOver(GameResult),
  returnToLobby, ping/pong, and for host takeover standIn(HostSnapshot), takeOver, hostMoved.
- Versions: `WireEnvelope.currentVersion` covers the session messages themselves. Each game also has its own
  `GameInfo.wireVersion` (default 1). Every phone sends the versions of the games it has in its `hello`; the host
  keeps them in `LobbyState.gameVersions`, and `LobbyState.versionGap(for:)` says who is behind for a game. The
  host won't start a game while anyone is behind, and every lobby shows who needs to update. **When a change to a
  game's views or actions would be misread by the previous build, bump that game's `wireVersion`.**
  `WireShapeTests` (GameCatalogTests) plays every game and compares the JSON shape of what it sends with
  `Tests/GameCatalogTests/WireShapes/<id>.txt`; when it fails, decide whether to bump, then re-record with
  `RECORD_WIRE_SHAPES=1 scripts/test.sh --filter WireShapeTests`.
- `HostSession`: owns the lobby (player list, chosen game, ready state, computer players), creates the `HostGameRuntime`, applies
  actions, runs the tick loop, broadcasts views (coalesced per input; unreliable channel when the game asks),
  delivers effects, handles `playerLeft`. The host is also a player: it drives its own `ClientGameRuntime` through an
  in-process loopback, so UI code is identical for host and client.
- `ClientSession`: joins, mirrors lobby, owns the `ClientGameRuntime`, forwards actions, runs `autoActions`.
- **Host takeover** (`HostTakeover.swift`, `HostSession+Takeover.swift`): when the host drops, another phone hosts and
  the match goes on. The host names a stand-in (`LobbyState.standInID`, first in seat order, preferring players in the
  match) and sends it the whole game state about once a second while it changes. After `HostTakeover.delay` (10 s)
  without the host, the stand-in's `ClientSession.onTakeOver` fires and `AppModel` swaps its session for a
  `HostSession(takingOver:...)` on the same screen. Everyone else finds the game by its rejoin token (nearby) or host
  token (on a call), not by the phone that hosted it. Every seat is held for `HostSession.defaultReconnectGrace` (90 s),
  the old host's too, so they come back as an ordinary player in their own seat.
  - Two phones can both believe they host. Each advertises a `HostClaim`: a host with friends beats one without, then the
    later host wins. The lower one stops (`HostSession.onYield`) and joins the other. A host looks for such a rival after
    any friend's phone drops, for as long as that seat is held. Two halves of a room that stayed apart until both gave up
    the others' seats play on as two games.
  - A phone that died can stay listed nearby for minutes. A host that doesn't answer is tried after one that might, and a
    claim nobody could reach is ignored for a minute, longer each time (`HostTakeover.ghostTime`).
  - Leaving on purpose, the host can hand over at once (`leaveToStandIn()`) or end the game for everyone.
  - Phones say they can do this with `HostTakeover.versionKey` among the versions in `hello`; 1.0 phones on a call never
    stand in and are told the game ended.
  - **A game needs nothing for this** as long as its whole `State` survives `Codable` and nothing the rules use lives
    outside it. `HostTakeoverTests` moves every launch game to a new host mid-match; `HostTakeoverFuzzTests` drops,
    sleeps and closes phones at random, nearby and on a call.
- Both expose `@Observable` state for the UI (`lobby`, `phase`, `gameRuntime`, `error`) and are fully testable on
  Linux with `InMemoryNetwork` + `TicTacToe`.

## Playing over FaceTime (SharePlay)

The app's main use is a group call: friends or family on FaceTime, each playing on their own phone.
`SharePlayTransport` (Networking) is a third `Transport`, so `HostSession`/`ClientSession` and every game run
unchanged over a GroupActivities group session.

- **Pieces.** `SharePlayTransport.swift` (pure, tested on Linux): framing, per-destination reliable sequencing and
  reordering (`SharePlayInbox`), chunking, host election, peer mapping, against the `SharePlayChannel` protocol.
  `SharePlayActivity.swift` (`#if canImport(GroupActivities) && os(iOS)`): `PlayTogetherActivity` (the
  `GroupActivity`, also `Transferable` for `ShareLink`) and `GroupSessionChannel`, a thin wrapper around
  `GroupSession` + a reliable and an unreliable `GroupSessionMessenger`. `InMemorySharePlay.swift`: a fake call for
  tests (`InMemorySharePlayCall`). AppUI `SharePlay.swift` (iOS): `SharePlayController` (call state via
  `GroupStateObserver`, starts the activity, listens to `PlayTogetherActivity.sessions()` from launch),
  `SharePlayCard` on Home, the lobby's "On FaceTime" badge. `AppModel.hostOverSharePlay` / `joinOverSharePlay` are
  the pure entry points.
- **Host election.** The phone that starts the activity puts a random `hostToken` in it (and remembers it in
  `UserDefaults`, so a relaunched host is still the host). When the session arrives, a phone whose token it is runs
  `HostSession`; every other phone runs `ClientSession`. Clients send `hostQuery(token)`; the host answers, and
  announces itself to every participant that joins, with `hostAnnounce(token, link)`. Only an announcement for the
  activity's token counts, and a present host can't be displaced. `link` is the epoch the host sends to that phone
  on: a connected client that hears a new one knows the host saw it drop and come back (when it didn't itself), and
  relinks so its session says hello again.
- **Peers.** Participant UUID → `PeerID("<name>#<uuid>")`. The host's name comes from the activity, so its PeerID
  matches on every phone (the reconnect and "Joining Ava's game" UI use it). A client's transport shows only the
  host as connected; the host sees every other participant. Joining the group session = `.peerConnected`, leaving
  it = `.peerDisconnected` (seat held for the reconnect grace, as on the radio). Messages that arrive before the
  participant update connect the sender first. A drop seen by one side only never stalls the link: a receiver
  retires a sender's epoch only when a newer one arrives from it, not when it sees that sender leave.
- **Messages.** A binary frame header (`0xA1`, kind, then epoch/seq/flags for reliable frames) with no JSON or
  base64 on top of the existing `WireMessage` bytes. Reliable messages are numbered per destination; the receiver
  reorders, drops duplicates and, if a frame is missing for `gapTimeout` (1.5 s, e.g. sent while someone was still
  joining), skips to the next message start instead of stalling. Messages over 32 KB (`maxReliableChunk`) are
  chunked, so any view (Hold'em's encrypted deck, Chess history) fits. `.unreliable` sends (Racing's snapshots and
  inputs) use the unreliable messenger up to `unreliableLimit` (2 KB; halved when the framework refuses a send, and
  raised back by a quarter after 300 successful sends in a row, so transient failures don't stick) and go reliably above it. Apple documents no hard messenger limit; these numbers are conservative and live
  in `SharePlayService`.
- **Lifecycle.** `stop()` on the host ends the group session for everyone (after the "host ended the session"
  message has had `flushDelay` to relay); on a client it leaves. If the session ends by itself (call over, SharePlay
  ended from the system UI) the transport disconnects everyone and fires `onEnded`; `AppModel` closes the session
  and shows "SharePlay ended" unless the screen already explains why. A backgrounded phone stays in the group
  session; if it misses messages, gap skipping and the session's reconnect logic recover, and a full resync comes
  with the next view.
- **Latency.** Messages relay through Apple's servers: about 50-150 ms round trip instead of a few ms on local Wi-Fi.
  Turn-based games don't notice; Racing relies on its client-side prediction.
- **Requirements.** Entitlement `com.apple.developer.group-session` (App/LocalGames/LocalGames.entitlements; no
  Info.plist key is needed on iOS). Everyone needs the app installed and SharePlay on.
- **Tests.** `NetworkingTests/SharePlayTransportTests` (frames, ordering, chunking, election, leave/rejoin, end,
  whole matches over `InMemorySharePlayCall`) and `AppUITests/SharePlayAppModelTests`.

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

## Computer players (GameCore Bots*.swift, Networking, AppUI)

Every game can be played offline against computer opponents (`HostSession.vsComputer`, airplane mode, no Local
Network prompt), and a LAN host can fill empty seats with them ("Add computer player"). A bot is **just another
seat**: it sees only its public view, its private view and its own `LocalState`, runs the game's `autoActions` like
any phone (Hold'em's mental poker included), and its actions go through the same validating `reduce` as a human's.

### Opting a game in

```swift
public struct MyBot: GameBot {                       // a value type the runtime owns
    public typealias Game = MyGame
    let me: PlayerID; let skill: BotSkill
    var rng: GameRNG                                 // seeded from makeBot's seed; never SystemRandomNumberGenerator
    public mutating func act(_ ctx: BotContext<MyGame>) -> BotDecision<MyGame.Action> {
        guard ctx.publicView.currentPlayer == me else { return .wait }
        let move = skill.blunders(&rng, weakest: 0.6, strongest: 0) ? randomLegalMove(ctx) : bestMove(ctx)
        return .play(move, after: BotThinkTime.delay(using: &rng))
    }
}
extension MyGame: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> MyBot {
        MyBot(me: me, skill: skill, rng: GameRNG(seed: seed))
    }
    // optional: public static var botSupport: BotSupport { BotSupport(opponents: 1...3, defaultOpponents: 2) }
}
```

`AnyGame(MyGame.self)` detects `BotPlayable` by itself (no catalog edit): `AnyGame.supportsBots`,
`GameInfo.botSupport`, and the home screen's "vs Computer" button/chip appear. `TicTacToe/TicTacToeBot.swift` is
the reference (minimax; `skill` sets the slip chance; at `.expert` it never loses).

- **Skill** `BotSkill.level` is a continuous 0...1 dial (presets `.easy` 0.15, `.medium` 0.45, `.hard` 0.75,
  `.expert` 1). Adaptive difficulty moves it in small steps, so map it smoothly: `skill.scaled(weakest:strongest:)`
  (mistake rates, search depth, reaction time) and `skill.blunders(&rng, weakest:strongest:)`.
- **When `act` runs.** Turn-based games: after every change to the bot's views, ~0.25 s after a rejection (at most 3
  retries until the views change; `ctx.lastRejection` holds the message, don't resend it), and on `wake`. Real-time
  games (`tickRate != nil`): once per host tick, after that tick's views, with `ctx.tickElapsed` set. Each decision
  replaces the one still waiting, so a bot always acts on its newest views. Return `.wait` when it is not your move.
- **Think delays.** `BotDecision.delay` is counted from when the bot *started* on the decision (a re-decision after
  new views does not restart it, so busy tables cannot starve a bot). Turn-based bots use `BotThinkTime.delay`
  (0.5–1.6 s; `BotThinkTime.obvious` 0.35–0.7 s for forced moves). Real-time bots send at once (delay 0) and model
  reaction time themselves.
- **Off the main actor.** Any `act` that can take more than ~2 ms (search, equity simulation) sets
  `static var computesOffMainActor: Bool { true }`: the runtime runs it on a background task and applies the result
  on the main actor; a decision made for views that changed meanwhile is dropped and `act` runs again. Heavy
  `autoActions` work (mental poker rounds) is moved off-main in `prepare(local:wake:)`, e.g. installing a background
  handler that calls `wake` when done; `wake` is `nil` in headless runs, so compute inline there.
- **Bots must not** read `State`, use global/static mutable state, do I/O, or depend on wall-clock time (use
  `ctx.now`). A bot's own fields are its only memory.

### Testing bots: `BotArena`

`BotArena<MyGame>` plays whole matches headlessly, synchronously and deterministically on a fake clock with the
same `BotDriver` the app uses (views go through JSON, `autoActions` run, `.scheduleTick` and `tickRate` honoured):

```swift
@MainActor func testHardBeatsEasy() async throws {
    var wins = 0
    for seed in 1...40 as ClosedRange<UInt64> {
        let first = seed % 2 == 0                                    // alternate seats
        let arena = BotArena<MyGame>(skills: first ? [.hard, .easy] : [.easy, .hard], seed: seed)
        let result = try XCTUnwrap(arena.run(timeLimit: 600))        // fake seconds
        if result.winners == [arena.ids[first ? 0 : 1]] { wins += 1 }
        XCTAssertTrue(arena.rejections.isEmpty)
    }
    XCTAssertGreaterThan(wins, 25)
}
```

Seats can be `.bot(skill)`, `.custom(anyGameBot)` (e.g. a `ScriptedBot { ctx in ... }` playing randomly) or `.idle`
(protocol steps only). `arena.send(_:as:)`, `playerLeft(_:)`, `advance(by:)`, `state`, `effects`, `acceptedActions`
and `rejections` cover the rest. `GameCatalogTests/BotCatalogTests` also smoke-runs every catalog bot through the
type-erased path; add your game id to its `gamesWithBots` list.

### Sessions

Bots are lobby players with no phone: `PlayerInfo.isBot` (optional on the wire, only the host sets it) and ids
starting `bot-` (`BotRoster`). `HostSession.addBot(skill:)`, `removeBot(_:)`, `setBotSkill(_:_:)`,
`setAllBotSkills(_:)`, `botSkills`, `bots`. They count toward min/max players, never go away or time out, stay in the
lobby across matches, and give up their seat to a human joining a full lobby. A game without bots can't start while
bots are seated. Per match the host builds a `BotRuntime` per bot seat (`AnyGame.makeBotRuntime`), feeds it the same
changed views it would send a phone (and real-time ticks), and applies its actions through the normal path (source
`.bot`). `HostSession.makeBotClock` lets tests swap in a `ManualBotClock`.

### Adaptive difficulty (AppUI `ComputerOpponents.swift`)

Per game and per player profile a `ComputerRecord` (level, wins/losses/draws, games) lives in a
`ComputerRecordStore` (`UserDefaultsComputerRecordStore` in the app). After each vs-computer match the player's
placement becomes a performance in 0...1 (alone 1st = 1, last = 0, ties share the average place); for **Adaptive**
the level moves by `gain * 2 * (performance - 0.5)`, with the gain shrinking from 0.15 (fast calibration) to 0.04,
clamped to 0.05...1, so the player wins about half of 1v1 games and averages mid-table with more opponents. Presets
(Easy...Expert) never change the level; the record always updates. Players see "Computer level 1-20"
(`AdaptiveDifficulty.displayLevel`; the presets are levels 3, 9, 15, 20). `AppModel.playVsComputer(_:opponents:difficulty:)` starts a match and records
the outcome (`lastComputerOutcome`, shown on the results screen); a rematch uses the updated level. Leaving a
running vs-computer match (`AppModel.leaveSession`) records a loss and, for Adaptive, moves the level as for last
place (`AdaptiveDifficulty.recordQuit`). A first place counts as a win when anyone placed below the player (team
wins included); a draw only when everyone shares first.

Per-game knobs on `BotSupport`: `adaptsLevel: false` for games where bots can be the person's teammates (Werewolf:
one shared level would weaken your own side after a loss), which then offer presets only
(`BotDifficulty.choices(for:)`); `adaptiveGain` (0...1) slows the level for luck-heavy games (Crazy Eights and
Hold'em use 0.5); `defaultOpponents` and `opponents` set the setup sheet's stepper (Cheat requires 3+ opponents
because smaller tables can run for an hour).

### Learning the person's habits (GameCore `BotLearning.swift`)

Bots in Hold'em, Cheat and Racing learn how the *person* plays and remember it across matches, on top of the skill
dial. A game opts in with `HabitLearningGame` (on top of `BotPlayable`): a small Codable `Habits` value built from
decayable counters (`HabitRate` hits/trials, `HabitMean`), a `Watcher` that turns the stream of **public** views
into one match's `Habits` for one player (it sees only what anyone at the table sees: public actions, hands shown
at a showdown, called claims), `makeBot(..., habits:)`, and a one-line `habitInsight(before:after:)` for the results
card. `AnyGame.habitLearner` erases it.

- **Estimates** are Bayesian-smoothed (`HabitRate.estimate(prior:strength:)`), so a handful of samples only nudges
  the population default. **Recency**: after each match the stored habits are multiplied by
  `HabitLearning.matchDecay` (0.8) before the match is added (`HabitLearning.merged`).
- **Skill scaling**: `BotSkill.exploitation` is 0 up to about Easy/Medium and 1 at Expert, and each read is also
  weighted by its own confidence (`HabitLearning.confidence`). Bots also run the game's tracker on their own views,
  so they learn during the match too.
- **Session**: `HostSession.learnsHabitsOf` (the local player) and `knownHabits` (a provider) make the host run a
  watcher per watched person in every match **with computer players**, feed it every changed public view, and seat
  bots with `AnyGame.BotSeat.habits`. `learnedHabits(for:)` returns the stored habits merged with this match. Nothing
  learned ever crosses the network.
- **App**: `AppModel` wires vs-computer, LAN and SharePlay host sessions, stores `LearnedHabits` (versioned by
  `habitsVersion`, payload capped at 8 KB) per game and profile in a `PlayerHabitStore`
  (`UserDefaultsPlayerHabitStore`, next to the computer records), shows `ComputerMatchOutcome.learningInsight`, and
  offers "Reset what the computer has learned about you" in the setup sheet. A quit mid-match still keeps what was
  seen. A game may suggest a level matching the person's measured ability (`suggestedLevel`, Racing's pace);
  adaptive difficulty moves `AdaptiveDifficulty.suggestedLevelPull` (25%) of the way toward it after each match.
- **Per game**: Hold'em (`HoldEmHabits`: VPIP, PFR, aggression, folds to bets / c-bets / raises, showdown bluffs by
  bet size; bots bluff and c-bet more into folders, value-bet thinner and bigger against stations, call down
  bluffers, give credit to passive bettors, bluff-raise bettors who fold to raises), Cheat (`CheatHabits`: called
  lies by claim size and on last cards, call rate and accuracy; bots lean their lie estimate on the person's record
  and bluff more boldly against tables that rarely call), Racing (`RacingHabits`: lap pace vs the racing line's
  ideal lap, per track difficulty; bots aim their pace at the person's, calibrated by `RacingBot.paceBySkill`).
- **Tests**: `GameCoreTests/BotLearningTests` (math), `AppUITests/LearnedHabitsTests` (store, versioning, reset,
  session flow), and per game `*LearningTests` with scripted people: learning bots beat an always-bluffing person
  clearly more than non-learning bots (`learns: false`) in Hold'em and Cheat.
