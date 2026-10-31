#if os(iOS) && DEBUG
import SwiftUI
import GameCore
import Networking
import Cards

/// A tiny game used only by previews (AppUI can't import real games: they depend on AppUI).
/// Players take turns bumping their counter; first to 5 wins. Shows off the screen-template components.
enum PreviewGame: GameUI {
    struct State: Codable, Sendable { var players: [PlayerID]; var counts: [Int]; var turn: Int }
    enum Action: Codable, Sendable { case bump }
    struct PublicView: Codable, Equatable, Sendable { var players: [PlayerID]; var counts: [Int]; var current: PlayerID? }
    struct PrivateView: Codable, Equatable, Sendable { var hand: [Card] }

    static let info = GameInfo(id: "preview-bump", title: "Bump Race", tagline: "Tap to bump. First to five wins!",
                               rules: "On your turn tap Bump.\n\nThe first player to reach five wins.",
                               symbol: "arrow.up.circle.fill", categories: [.party, .kids, .solo], minPlayers: 1, maxPlayers: 4,
                               minimumAge: 4, estimatedMinutes: 2)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(players: players.map(\.id), counts: Array(repeating: 0, count: players.count), turn: 0)
    }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.bump, from: player):
            guard result(state) == nil else { throw GameError.gameOver }
            guard state.players.indices.contains(state.turn), state.players[state.turn] == player else { throw GameError.notYourTurn }
            state.counts[state.turn] += 1
            state.turn = (state.turn + 1) % state.players.count
            return [.haptic(.light, players: [player])]
        case .tick:
            return []
        case let .playerLeft(player):
            guard let i = state.players.firstIndex(of: player) else { return [] }
            state.players.remove(at: i)
            state.counts.remove(at: i)
            if state.players.isEmpty { state.turn = 0 } else { state.turn %= state.players.count }
            return []
        }
    }

    static func publicView(_ state: State) -> PublicView {
        PublicView(players: state.players, counts: state.counts,
                   current: result(state) == nil && !state.players.isEmpty ? state.players[state.turn] : nil)
    }

    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        PrivateView(hand: Card.list("AS KH 10D 7C 2H") ?? [])
    }

    static func result(_ state: State) -> GameResult? {
        guard state.counts.contains(where: { $0 >= 5 }) else { return nil }
        var scores: [PlayerID: Int] = [:]
        for (i, p) in state.players.enumerated() { scores[p] = state.counts[i] }
        return .ranked(byScore: scores)
    }

    @MainActor static func makeView(_ context: GameViewContext<PreviewGame>) -> some View {
        PreviewGameView(context: context)
    }
}

private struct PreviewGameView: View {
    let context: GameViewContext<PreviewGame>
    @State private var picked: Set<Card> = []

    var body: some View {
        let view = context.publicView
        let myTurn = view.current == context.me
        let currentName: String = view.current.map { context.name($0) } ?? "Nobody"
        GameScaffold {
            PlayerStrip(players: context.players, current: view.current, badges: badges(view), me: context.me)
        } table: {
            VStack(spacing: 24) {
                TurnBanner(text: myTurn ? "Your turn!" : "\(currentName)'s turn",
                           isMyTurn: myTurn)
                CountdownRing(remaining: 7, total: 20)
                Button("Bump!") { context.send(.bump) }
                    .buttonStyle(.bigPrimary)
                    .disabled(!myTurn)
                    .frame(maxWidth: 240)
            }
        } hand: {
            HandView(cards: context.privateView.hand, selected: picked, size: .small, title: "Your hand") { card in
                picked = HandSelection.toggle(card, in: picked, limit: 2)
            }
        }
    }
}

private func badges(_ view: PreviewGame.PublicView) -> [PlayerID: String] {
    var out: [PlayerID: String] = [:]
    for (i, p) in view.players.enumerated() where i < view.counts.count { out[p] = "\(view.counts[i])" }
    return out
}

/// Builds models and sessions over an in-memory network for previews.
@MainActor
enum PreviewSupport {
    static let games = [AnyGame(PreviewGame.self)]
    static let network = InMemoryNetwork()
    /// Keeps preview clients alive.
    static var clients: [ClientSession] = []

    static func model(name: String = "Ava") -> AppModel {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("preview-\(name)"), name: name,
                                                                avatar: "hare.fill", favoriteColorIndex: 1))
        return AppModel(games: games, store: store) { display, _ in
            network.addPeer(named: "\(display)-\(UUID().uuidString.prefix(6))")
        }
    }

    /// A hosted session with two guests in the lobby.
    static func lobbyModel() -> AppModel {
        let model = model()
        let host = model.host(sessionName: "Game night", gameID: PreviewGame.info.id)
        for (i, info) in [PlayerInfo].sample(3).dropFirst().enumerated() {
            let guest = PlayerInfo(id: PlayerID("guest-\(i)-\(UUID().uuidString.prefix(4))"), name: info.name,
                                   avatar: info.avatar, colorIndex: info.colorIndex)
            let transport = network.addPeer(named: "\(info.name)-\(UUID().uuidString.prefix(6))")
            clients.append(ClientSession(transport: transport, me: guest, games: games, host: host.transport.localPeer))
        }
        return model
    }

    static func playingModel() -> AppModel {
        let model = lobbyModel()
        model.activeSession?.host?.startGame(seed: 1)
        return model
    }

    static func gameOverModel() -> AppModel {
        let model = model()
        if let solo = model.playSolo(games[0]), let rt = solo.gameRuntime {
            for _ in 0..<5 { rt.sendAction((try? GameCoding.encode(PreviewGame.Action.bump)) ?? Data()) }
        }
        return model
    }
}

#Preview("Home") {
    RootView(model: PreviewSupport.model())
}

#Preview("Lobby (host)") {
    RootView(model: PreviewSupport.lobbyModel())
}

#Preview("Playing") {
    RootView(model: PreviewSupport.playingModel())
}

#Preview("Game over") {
    RootView(model: PreviewSupport.gameOverModel())
}

#Preview("Game card") {
    GameCardView(info: PreviewGame.info)
        .frame(width: 180)
        .padding()
}

#Preview("Components") {
    VStack(spacing: 24) {
        PlayerStrip(players: .sample(5), current: PlayerID("p2"), badges: [PlayerID("p1"): "7", PlayerID("p2"): "3"],
                    me: PlayerID("p1"))
        TurnBanner(text: "Your turn!", isMyTurn: true)
        CountdownRing(remaining: 4, total: 30)
        Button("Start") {}.buttonStyle(.bigPrimary)
        Button("Lobby") {}.buttonStyle(.bigSecondary)
    }
    .padding()
    .background { AppBackground() }
}

/// DEBUG only: every palette color as a primary button, chip-style label and turn banner, plus each game's
/// accent, so contrast and color identity can be checked at a glance in previews and screenshots.
public struct StyleGalleryView: View {
    @State private var bannerTick = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the gallery.
    public init() {}

    /// The view content.
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
                TurnBanner(text: bannerText, isMyTurn: bannerTick % 2 == 0)
                    .frame(maxWidth: .infinity)
                    .onTapGesture { bannerTick += 1 }
                ForEach(0..<PlayerPalette.count, id: \.self) { i in
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: AppTheme.Spacing.xs) { pair(i) }
                    } else {
                        HStack(spacing: AppTheme.Spacing.xs) { pair(i) }
                    }
                }
                Button("Start the game with everyone") {}.buttonStyle(.bigPrimary)
                Button("Not now") {}.buttonStyle(.bigSecondary)
                Button("Waiting for Dad…") {}.buttonStyle(.bigPrimary).disabled(true)
                ForEach(PreviewSupport.galleryGames, id: \.id) { info in
                    TurnBanner(text: info.id, isMyTurn: true, tint: AppTheme.buttonColor(for: info))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xl)
        }
        .background { AppBackground() }
        .task {
            // Swap the banner text quickly, the way fast bot turns do.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(350))
                bannerTick += 1
            }
        }
    }

    @ViewBuilder private func pair(_ i: Int) -> some View {
        Button(PlayerTint.name(forIndex: i)) {}
            .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: i)))
        Button("Bright") {}
            .buttonStyle(.bigPrimary(tint: Color(paletteIndex: i)))
    }

    private var bannerText: String { bannerTick % 2 == 0 ? "Your turn!" : "Waiting for Grandma Jo to play…" }
}

extension PreviewSupport {
    /// Stand-ins for every catalog game id (AppUI can't import the games themselves).
    static var galleryGames: [GameInfo] {
        GameInfo.accentIndices.keys.sorted().map { id in
            GameInfo(id: id, title: id, tagline: "", rules: "", symbol: "star", categories: [.party],
                     minPlayers: 1, maxPlayers: 4, minimumAge: 4, estimatedMinutes: 2)
        }
    }
}

#Preview("Style gallery") {
    StyleGalleryView()
}

#Preview("Confetti") {
    ConfettiView()
}
#endif
