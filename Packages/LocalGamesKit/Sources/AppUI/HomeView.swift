#if os(iOS)
import SwiftUI
import GameCore

/// Home: on a FaceTime call a "You're on FaceTime" card first, then a bright hero header with the profile chip,
/// category chips, the 2-column game grid and a glass Host / Join bar that content scrolls under.
struct HomeView: View {
    @Bindable var model: AppModel
    @State private var detailGame: AnyGame?
    /// The game whose "vs Computer" setup sheet is open.
    @State private var computerGame: AnyGame?
    /// What to do once a sheet has finished dismissing (presenting a cover mid-dismissal can fail).
    @State private var afterDetail: (() -> Void)?
    @State private var editingProfile = false
    @State private var welcoming = false
    @State private var tapTick = 0
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // FaceTime shows up only while on a call; off a call Home is just the games.
                // One hero backdrop behind both, so the call card doesn't leave a seam above the header.
                VStack(alignment: .leading, spacing: 0) {
                    if let sharePlay, sharePlay.isInCall {
                        SharePlayCard(controller: sharePlay)
                            .padding(.top, AppTheme.Spacing.xs)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    HomeHeader(profile: model.profile) { editingProfile = true }
                }
                // Reaches up under the toolbar, so there's no edge where the safe area starts.
                .background(alignment: .bottom) { HeroBackdrop().padding(.top, -240) }
                CategoryChips(categories: model.categories, showsComputerChip: !model.botGames.isEmpty,
                              filter: $model.filter)
                gameGrid
            }
            .padding(.bottom, 24)
            .animation(.snappy, value: sharePlay?.isInCall)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background { AppBackground() }
        // Titled so the back button on Host and Join reads "KTG", but the title itself stays hidden:
        // the header already says where you are.
        .navigationTitle("KTG")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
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
        // Closing the welcome (Done or Skip for now) joins a friend's invite that was waiting for a name.
        .sheet(isPresented: $welcoming, onDismiss: { sharePlay?.resumePending() }) {
            ProfileEditorSheet(model: model, isWelcome: true)
        }
        .onChange(of: sharePlay?.needsWelcome == true) { _, needs in
            if needs { welcoming = true }
        }
        .task {
            // First launch: ask for a name once. Done and Skip for now both mark it as confirmed.
            if !ProfileConfirmation.isConfirmed() && model.activeSession == nil { welcoming = true }
            #if DEBUG
            openDebugScreen()
            #endif
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tapTick)
        .animation(.snappy, value: model.filter)
    }

    #if DEBUG
    /// DEBUG only, for screenshots: `-LGDebugScreen host|join|detail|computer|profile|welcome` opens that screen
    /// at launch (detail and computer use the first game that offers it).
    private func openDebugScreen() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-LGDebugScreen"), i + 1 < args.count else { return }
        switch args[i + 1] {
        case "host": model.path = [.hostSetup(gameID: nil)]
        case "join": model.path = [.join]
        case "detail": detailGame = model.games.first { $0.info.supportsMultiplayer && $0.supportsBots }
        case "computer": computerGame = model.botGames.first
        case "profile": editingProfile = true
        case "welcome": welcoming = true
        default: break
        }
    }
    #endif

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
        return Array(repeating: GridItem(.flexible(), spacing: AppTheme.Spacing.s), count: count)
    }

    @ViewBuilder
    private var gameGrid: some View {
        if model.filter.isEmpty {
            sectionedGames
        } else {
            filteredGrid
        }
    }

    /// The unfiltered Home: Featured as a row of big cards, then each section as a grid, then the Labs switch.
    private var sectionedGames: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(model.homeSections) { entry in
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    SectionHeading(section: entry.section)
                        .padding(.horizontal, 20)
                    if entry.section == .featured {
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: AppTheme.Spacing.s) {
                                ForEach(entry.games) { game in
                                    card(for: game, featured: true)
                                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 320 : 260)
                                }
                            }
                            .scrollTargetLayout()
                            .padding(.horizontal, 16)
                        }
                        .scrollIndicators(.hidden)
                        .scrollTargetBehavior(.viewAligned)
                        .scrollClipDisabled()
                    } else {
                        LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
                            ForEach(entry.games) { game in card(for: game, featured: false) }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            ExperimentalToggle(isOn: $model.showsExperimentalGames)
                .padding(.horizontal, 16)
        }
        .animation(.snappy, value: model.showsExperimentalGames)
    }

    @ViewBuilder
    private var filteredGrid: some View {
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
            LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
                ForEach(games) { game in card(for: game, featured: false) }
            }
            .padding(.horizontal, 16)
        }
    }

    private func card(for game: AnyGame, featured: Bool) -> some View {
        Button {
            tapTick += 1
            // Browsing for something to play alone: go straight to the computer setup.
            if model.filter.wantsComputer(for: game.info) { computerGame = game } else { detailGame = game }
        } label: {
            GameCardView(info: game.info, featured: featured)
        }
        .contextMenu {
            if game.supportsBots {
                Button("Play vs Computer", systemImage: "cpu") { computerGame = game }
            }
            Button("Details", systemImage: "info.circle") { detailGame = game }
        }
        .buttonStyle(.plain)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Players", selection: $model.filter.playerCount) {
                    Text("Any number").tag(Int?.none)
                    ForEach(1...8, id: \.self) { n in
                        Text(Self.playersText(n)).tag(Int?.some(n))
                    }
                }
            } label: {
                // Icon and words: a bare people icon didn't say what it filtered.
                HStack(spacing: 6) {
                    Image(systemName: model.filter.playerCount == nil ? "line.3.horizontal.decrease.circle"
                                                                      : "line.3.horizontal.decrease.circle.fill")
                    Text(model.filter.playerCount.map(Self.playersText) ?? "Players")
                        .lineLimit(1)
                }
                .fixedSize()
                .padding(.horizontal, 4)
            }
            .accessibilityLabel(Text("How many players"))
            .accessibilityValue(Text(model.filter.playerCount.map(Self.playersText) ?? "Any number"))
        }
    }

    private static func playersText(_ n: Int) -> String { n == 1 ? "Just me" : "\(n) players" }

    private var actionBar: some View {
        GlassEffectContainer(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actionButtons }
                VStack(spacing: 10) { actionButtons }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button {
            model.path.append(.hostSetup(gameID: nil))
        } label: {
            Label("Host", systemImage: "antenna.radiowaves.left.and.right")
        }
        .buttonStyle(.bigPrimary)
        .accessibilityLabel(Text("Host a game"))
        Button {
            model.path.append(.join)
        } label: {
            Label("Join", systemImage: "person.badge.plus")
        }
        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
        .accessibilityLabel(Text("Join a game"))
    }
}

/// A Home section heading: symbol, title and an optional one-line subtitle.
private struct SectionHeading: View {
    let section: HomeSection

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(section.title, systemImage: section.symbol)
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .accessibilityAddTraits(.isHeader)
            if let subtitle = section.subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The switch at the bottom of Home that shows or hides the Labs section.
private struct ExperimentalToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Show experimental games", systemImage: "flask")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                Text("Games that are still being tested appear in Labs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(AppTheme.Spacing.m)
        .background(.background.secondary, in: .rect(cornerRadius: AppTheme.Radius.card))
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

/// Greeting, profile chip and a playful row of game symbols over a gradient that extends under the toolbar.
private struct HomeHeader: View {
    let profile: PlayerProfile
    let onEditProfile: () -> Void
    @State private var wave = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: AppTheme.Spacing.s) {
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
            Text("Pick a game to play nearby, on a FaceTime call, or against the computer.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
                        chip(title: "vs Computer", symbol: "cpu", isOn: filter.computerOpponents, colorIndex: 4) {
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
        // No edge effect or clipping strip: they drew a lighter band across Home behind the chips.
        .scrollEdgeEffectHidden(true, for: .all)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: filter.category)
        .sensoryFeedback(.selection, trigger: filter.computerOpponents)
    }

    private func chip(title: String, symbol: String, isOn: Bool, colorIndex: Int, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.readableLabel(on: isOn ? Color(buttonPaletteIndex: colorIndex) : nil))
                .padding(.horizontal, AppTheme.Spacing.m)
                .padding(.vertical, AppTheme.Spacing.xs)
                .frame(minHeight: 44)
                .contentShape(.capsule) // the whole glass chip is tappable, not just the glyphs
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? Glass.regular.tint(Color(buttonPaletteIndex: colorIndex)).interactive() : Glass.regular.interactive(),
                     in: .capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
#endif
