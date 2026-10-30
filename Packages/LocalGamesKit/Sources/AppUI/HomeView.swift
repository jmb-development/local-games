#if os(iOS)
import SwiftUI
import GameCore

/// Home: a bright hero header with the profile chip, category chips, the 2-column game grid and a glass
/// Host / Join bar that content scrolls under.
struct HomeView: View {
    @Bindable var model: AppModel
    @State private var detailGame: AnyGame?
    /// The game whose "vs Computer" setup sheet is open.
    @State private var computerGame: AnyGame?
    /// What to do once a sheet has finished dismissing (presenting a cover mid-dismissal can fail).
    @State private var afterDetail: (() -> Void)?
    @State private var editingProfile = false
    @State private var tapTick = 0
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HomeHeader(profile: model.profile) { editingProfile = true }
                if let sharePlay { SharePlayCard(controller: sharePlay) }
                CategoryChips(categories: model.categories, showsComputerChip: !model.botGames.isEmpty,
                              filter: $model.filter)
                gameGrid
            }
            .padding(.bottom, 24)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background { AppBackground() }
        .navigationTitle("Local Games")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .safeAreaBar(edge: .bottom) { actionBar }
        .sheet(item: $detailGame, onDismiss: runAfterDetail) { game in
            GameDetailSheet(game: game,
                            onHost: { close(then: { model.path.append(.hostSetup(gameID: game.id)) }) },
                            onSolo: { close(then: { _ = model.playSolo(game) }) },
                            onComputer: { close(then: { computerGame = game }) })
        }
        .sheet(item: $computerGame, onDismiss: runAfterDetail) { game in
            ComputerSetupSheet(model: model, game: game) { opponents, difficulty in
                afterDetail = { _ = model.playVsComputer(game, opponents: opponents, difficulty: difficulty) }
                computerGame = nil
            }
        }
        .sheet(isPresented: $editingProfile) { ProfileEditorSheet(model: model) }
        .alert("SharePlay", isPresented: Binding(get: { sharePlay?.errorMessage != nil },
                                                 set: { if !$0 { sharePlay?.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharePlay?.errorMessage ?? "")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tapTick)
        .animation(.snappy, value: model.filter)
    }

    private func close(then action: @escaping () -> Void) {
        afterDetail = action
        detailGame = nil
    }

    private func runAfterDetail() {
        let action = afterDetail
        afterDetail = nil
        action?()
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 14), count: count)
    }

    @ViewBuilder
    private var gameGrid: some View {
        let games = model.filteredGames
        if games.isEmpty {
            ContentUnavailableView {
                Label("No games match", systemImage: "magnifyingglass")
            } description: {
                Text("Try another category or player count.")
            } actions: {
                Button("Show all games") { model.filter = CatalogFilter() }
                    .buttonStyle(.glass)
            }
        } else {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(games) { game in
                    Button {
                        tapTick += 1
                        // Browsing for something to play alone: go straight to the computer setup.
                        if model.filter.wantsComputer(for: game.info) { computerGame = game } else { detailGame = game }
                    } label: {
                        GameCardView(info: game.info)
                    }
                    .contextMenu {
                        if game.supportsBots {
                            Button("Play vs Computer", systemImage: "cpu") { computerGame = game }
                        }
                        Button("Details", systemImage: "info.circle") { detailGame = game }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Players", selection: $model.filter.playerCount) {
                    Text("Any number").tag(Int?.none)
                    ForEach(1...8, id: \.self) { n in
                        Text(n == 1 ? "Just me" : "\(n) players").tag(Int?.some(n))
                    }
                }
            } label: {
                Label("Players", systemImage: model.filter.playerCount == nil ? "person.2" : "person.2.fill")
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                editingProfile = true
            } label: {
                PlayerAvatarView(player: model.profile.playerInfo, size: 30)
            }
            .accessibilityLabel(Text("Edit profile"))
        }
    }

    private var actionBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    model.path.append(.hostSetup(gameID: nil))
                } label: {
                    Label("Host a game", systemImage: "antenna.radiowaves.left.and.right")
                }
                .buttonStyle(.bigPrimary)
                Button {
                    model.path.append(.join)
                } label: {
                    Label("Join a game", systemImage: "person.badge.plus")
                }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// Greeting, profile chip and a playful row of game symbols over a gradient that extends under the toolbar.
private struct HomeHeader: View {
    let profile: PlayerProfile
    let onEditProfile: () -> Void
    @State private var wave = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ForEach(Array(["dice.fill", "suit.club.fill", "moon.stars.fill", "flag.checkered", "square.grid.3x3.fill"]
                    .enumerated()), id: \.offset) { i, name in
                    Image(systemName: name)
                        .foregroundStyle(Color(paletteIndex: i).gradient)
                }
            }
            .font(.system(size: 28, weight: .semibold))
            .accessibilityHidden(true)
            Text("Let's play!")
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
            Text("Play with friends and family over FaceTime, with phones nearby, or against the computer anywhere.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                wave += 1
                onEditProfile()
            } label: {
                HStack(spacing: 10) {
                    PlayerAvatarView(player: profile.playerInfo, size: 36)
                    Text(profile.name)
                        .font(.headline)
                        .fontDesign(.rounded)
                    Image(systemName: "pencil.circle.fill")
                        .symbolEffect(.bounce, value: wave)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 4)
                .padding(.trailing, 12)
                .padding(.vertical, 4)
                // A plain button only hit-tests drawn content; without this, taps on the glass padding
                // make the chip shimmer but never run the action.
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(Text("Playing as \(profile.name). Edit profile"))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [Color(paletteIndex: 1).opacity(0.45), Color(paletteIndex: 7).opacity(0.35),
                                    Color(paletteIndex: 3).opacity(0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .backgroundExtensionEffect()
        }
    }
}

/// "All", "vs Computer" (games with computer opponents) and one chip per category; the selected chip is tinted
/// glass. Exactly one chip is selected at a time.
private struct CategoryChips: View {
    let categories: [GameCategory]
    let showsComputerChip: Bool
    @Binding var filter: CatalogFilter

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    chip(title: "All", symbol: "square.grid.2x2.fill", isOn: filter.category == nil && !filter.computerOpponents,
                         colorIndex: 1) {
                        filter.category = nil
                        filter.computerOpponents = false
                    }
                    if showsComputerChip {
                        chip(title: "vs Computer", symbol: "cpu", isOn: filter.computerOpponents, colorIndex: 0) {
                            filter.category = nil
                            filter.computerOpponents = true
                        }
                    }
                    ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                        chip(title: category.title, symbol: category.symbol,
                             isOn: filter.category == category && !filter.computerOpponents, colorIndex: index + 2) {
                            filter.category = category
                            filter.computerOpponents = false
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: filter.category)
        .sensoryFeedback(.selection, trigger: filter.computerOpponents)
    }

    private func chip(title: String, symbol: String, isOn: Bool, colorIndex: Int, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(.capsule) // the whole glass chip is tappable, not just the glyphs
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? Glass.regular.tint(Color(paletteIndex: colorIndex)).interactive() : Glass.regular.interactive(),
                     in: .capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
#endif
