#if os(iOS)
import SwiftUI
import GameCore

/// Home: a bright hero header with the profile chip, category chips, the 2-column game grid and a glass
/// Host / Join bar that content scrolls under.
struct HomeView: View {
    @Bindable var model: AppModel
    @State private var detailGame: AnyGame?
    /// What to do once the detail sheet has finished dismissing (presenting a cover mid-dismissal can fail).
    @State private var afterDetail: (() -> Void)?
    @State private var editingProfile = false
    @State private var tapTick = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HomeHeader(profile: model.profile) { editingProfile = true }
                CategoryChips(categories: model.categories, selection: $model.filter.category)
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
                            onSolo: { close(then: { _ = model.playSolo(game) }) })
        }
        .sheet(isPresented: $editingProfile) { ProfileEditorSheet(model: model) }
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
                        detailGame = game
                    } label: {
                        GameCardView(info: game.info)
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
            Text("Phones nearby connect to each other. No internet needed.")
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

/// "All" plus one chip per category; the selected chip is tinted glass.
private struct CategoryChips: View {
    let categories: [GameCategory]
    @Binding var selection: GameCategory?

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    chip(title: "All", symbol: "square.grid.2x2.fill", value: nil, colorIndex: 1)
                    ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                        chip(title: category.title, symbol: category.symbol, value: category, colorIndex: index + 2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func chip(title: String, symbol: String, value: GameCategory?, colorIndex: Int) -> some View {
        let isOn = selection == value
        return Button {
            selection = value
        } label: {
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
