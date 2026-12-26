// swift-tools-version: 5.9
// LocalGamesKit — all game logic, networking and UI for the KTG iOS app.
//
// Everything that is not SwiftUI/MultipeerConnectivity compiles and tests on Linux
// (`swift test`). SwiftUI views live in files wrapped in `#if os(iOS)`.
import PackageDescription

/// Declares a game module + its test target with the standard layout. `exclude` lists non-source files in the
/// module folder (e.g. "README.md") so SwiftPM doesn't warn about them.
func game(_ name: String, _ extra: [String], exclude: [String] = []) -> [Target] {
    var deps: [Target.Dependency] = [.target(name: "GameCore"), .target(name: "AppUI")]
    for e in extra { deps.append(.target(name: e)) }
    return [
        .target(name: name, dependencies: deps, exclude: exclude),
        .testTarget(name: name + "Tests", dependencies: [.target(name: name), .target(name: "GameCore"), .target(name: "Cards"), .target(name: "Networking"), .target(name: "AppUI")]),
    ]
}

var targets: [Target] = [
    // MARK: Foundations
    .target(name: "GameCore"),
    .testTarget(name: "GameCoreTests", dependencies: ["GameCore", "TicTacToe"]),

    .target(name: "Cards", dependencies: ["GameCore"]),
    .testTarget(name: "CardsTests", dependencies: ["Cards", "GameCore"]),

    .target(name: "MentalPoker"),
    .testTarget(name: "MentalPokerTests", dependencies: ["MentalPoker"]),

    .target(name: "RealtimeKit", dependencies: ["GameCore"]),
    .testTarget(name: "RealtimeKitTests", dependencies: ["RealtimeKit", "Networking"]),

    .target(name: "Networking", dependencies: ["GameCore"]),
    .testTarget(name: "NetworkingTests", dependencies: ["Networking", "GameCore", "TicTacToe"]),

    // MARK: App shell (lobby, home, game container, shared screen template)
    // RealtimeKit for the shared people (`TinyPerson`, posed by `ToyFigure.Drive`), which AppUI/Kitchen builds in RealityKit.
    // Fonts/: the bundled Game Box typefaces (Bricolage Grotesque, Atkinson Hyperlegible) and their OFL licences.
    .target(name: "AppUI", dependencies: ["GameCore", "Networking", "Cards", "RealtimeKit"], resources: [.copy("Fonts")]),
    .testTarget(name: "AppUITests", dependencies: ["AppUI", "Networking"]),

    // MARK: Reference game
    .target(name: "TicTacToe", dependencies: ["GameCore", "AppUI"]),
    .testTarget(name: "TicTacToeTests", dependencies: ["TicTacToe", "GameCore"]),
]

// MARK: Games (one module + one test module each)
targets += game("CrazyEights", ["Cards"])
targets += game("Cheat", ["Cards"])
targets += game("HoldEm", ["Cards", "MentalPoker"])
targets += game("Werewolf", [])
targets += game("Racing", ["RealtimeKit"])
targets += game("MemoryMatch", [])
targets += game("Reflex", ["RealtimeKit"])
targets += game("Chess", [], exclude: ["README.md"])
targets += game("Sketch", [], exclude: ["README.md"])
targets += game("Minefield", [], exclude: ["README.md"])
targets += game("WhoSaidIt", [], exclude: ["README.md"])
targets += game("PartyBoard", ["RealtimeKit"])
targets += game("Bumper", ["RealtimeKit"])
targets += game("PerkDuel", ["RealtimeKit"])
targets += game("Baseball", ["RealtimeKit"], exclude: ["CONTROLS-DESIGN.md"])
targets += game("Football", ["RealtimeKit"])

// MARK: Catalog — the list of every game the app offers.
targets += [
    .target(name: "GameCatalog", dependencies: [
        "GameCore", "TicTacToe", "CrazyEights", "Cheat", "HoldEm",
        "Werewolf", "Racing", "MemoryMatch", "Reflex", "Chess",
        "Sketch",
        "Minefield",
        "WhoSaidIt",
        "PartyBoard",
        "Bumper",
        "PerkDuel",
        "Baseball",
        "Football",
    ]),
    // WireShapes/ holds the recorded wire shapes WireShapeTests reads from disk (not bundled resources).
    .testTarget(name: "GameCatalogTests", dependencies: ["GameCatalog"], exclude: ["WireShapes"]),
]

let package = Package(
    name: "LocalGamesKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        // The iOS app links this single product.
        .library(name: "LocalGamesKit", targets: ["GameCore", "Networking", "AppUI", "GameCatalog"]),
    ],
    targets: targets
)
