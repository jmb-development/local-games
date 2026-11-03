#if os(iOS)
import SwiftUI
import GameCore

/// Home: on a FaceTime call a "You're on FaceTime" card first; otherwise, until dismissed, a short "how playing
/// together works" card. Then the header (what KTG is, the profile chip), category chips, the Featured row (the
/// front door), the sectioned game grid, the Labs switch, and a floating Host / Join bar that content scrolls under.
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
    /// The "how playing together works" card was closed with Got it.
    @AppStorage(HomeView.introDismissedKey) private var introDismissed = false
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `UserDefaults` key for the dismissed intro card.
    static let introDismissedKey = "home.togetherIntroDismissed"

    private var isInCall: Bool { sharePlay?.isInCall == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xl) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
                    HomeHeader(profile: model.profile, isInCall: isInCall) { editingProfile = true }
                    // FaceTime shows up only while on a call; off a call, the intro explains how to play together.
                    if let sharePlay, sharePlay.isInCall {
                        SharePlayCard(controller: sharePlay)
                            .padding(.horizontal, AppTheme.Spacing.gutter)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if !introDismissed {
                        TogetherIntroCard(hasComputerGames: !model.botGames.isEmpty) {
                            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion)) {
                                introDismissed = true
                            }
                        }
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                }
                // Reaches up under the toolbar, so there's no edge where the safe area starts.
                .background(alignment: .bottom) { HeroBackdrop().padding(.top, -240) }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.l) {
                    CategoryChips(categories: model.categories, showsComputerChip: !model.botGames.isEmpty,
                                  filter: $model.filter)
                    gameGrid
                }
            }
            .padding(.bottom, AppTheme.Spacing.xl)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isInCall)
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
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: model.filter)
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
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxl) {
            ForEach(model.homeSections) { entry in
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    SectionHeading(section: entry.section, count: entry.games.count)
                        .padding(.horizontal, AppTheme.Spacing.l)
                    if entry.section == .featured {
                        featuredRow(entry.games)
                    } else {
                        LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
                            ForEach(entry.games) { game in card(for: game, featured: false) }
                        }
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                    }
                }
            }
            ExperimentalToggle(isOn: $model.showsExperimentalGames)
                .padding(.horizontal, AppTheme.Spacing.gutter)
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion),
                   value: model.showsExperimentalGames)
    }

    /// The front door: big cards in a paged row, peeking the next one so it reads as scrollable.
    private func featuredRow(_ games: [AnyGame]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: AppTheme.Spacing.s) {
                ForEach(games) { game in
                    card(for: game, featured: true)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 320 : 260)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, AppTheme.Spacing.gutter)
            // Room for the cards' shadows, which the scroll view would otherwise cut off.
            .padding(.vertical, AppTheme.Spacing.xs)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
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
                    .buttonStyle(.capsuleSecondary)
            }
            .foregroundStyle(AppTheme.Ink.primary)
        } else {
            LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
                ForEach(games) { game in card(for: game, featured: false) }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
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
        .buttonStyle(.pressable)
        .contextMenu {
            if game.supportsBots {
                Button("Play vs Computer", systemImage: "cpu") { computerGame = game }
            }
            Button("Details", systemImage: "info.circle") { detailGame = game }
        }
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
                        .contentTransition(.symbolEffect(.replace.downUp))
                    Text(model.filter.playerCount.map(Self.playersText) ?? "Players")
                        .lineLimit(1)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize()
                .padding(.horizontal, 4)
            }
            .accessibilityLabel(Text("How many players"))
            .accessibilityValue(Text(model.filter.playerCount.map(Self.playersText) ?? "Any number"))
        }
    }

    private static func playersText(_ n: Int) -> String { n == 1 ? "Just me" : "\(n) players" }

    /// Host (the one tinted action) and Join, on glass, floating over the games.
    private var actionBar: some View {
        GlassEffectContainer(spacing: AppTheme.Spacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.s) { actionButtons }
                VStack(spacing: AppTheme.Spacing.xs) { actionButtons }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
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
        .accessibilityHint(Text("Start a game that friends can join"))
        Button {
            model.path.append(.join)
        } label: {
            Label("Join", systemImage: "person.badge.plus")
        }
        .buttonStyle(.bigSecondary)
        .accessibilityLabel(Text("Join a game"))
        .accessibilityHint(Text("Find a game a friend is hosting nearby"))
    }
}

/// A Home section heading: serif title, an eyebrow for Featured, and a one-line subtitle where the section has one.
private struct SectionHeading: View {
    let section: HomeSection
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            SectionHeader(section.title, eyebrow: section == .featured ? "Start here" : nil) {
                if section != .featured {
                    Text("\(count)")
                        .textRole(.badge)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(AppTheme.Surface.oat, in: .capsule)
                        .accessibilityLabel(Text("\(count) games"))
                }
            }
            if let subtitle = section.subtitle {
                Text(subtitle)
                    .textRole(.secondary)
            }
        }
    }
}

/// The switch at the bottom of Home that shows or hides the Labs section.
private struct ExperimentalToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: AppTheme.Spacing.s) {
                Image(systemName: isOn ? "flask.fill" : "flask")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .frame(width: 40, height: 40)
                    .background(AppTheme.Surface.oat, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show experimental games")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text("Games still being tested appear in Labs.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
        }
        .tint(AppTheme.Accent.sage)
        .padding(AppTheme.Spacing.s)
        .padding(.trailing, AppTheme.Spacing.xxs)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

/// What KTG is in one look, and who you are: an eyebrow, the serif greeting, a plain line, and the profile chip.
private struct HomeHeader: View {
    let profile: PlayerProfile
    let isInCall: Bool
    let onEditProfile: () -> Void
    @State private var wave = 0

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.xs) {
                Text("Kitchen Table Games").textRole(.eyebrow)
                TeaTowelRule(width: 24)
            }
            .accessibilityElement(children: .combine)
            Text("Games to play together")
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .accessibilityAddTraits(.isHeader)
            Text(isInCall ? "You're on a call. Start a game and everyone on it can join."
                          : "In the same room, or with anyone on a FaceTime call.")
                .font(.body)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            profileChip
                .padding(.top, AppTheme.Spacing.xxs)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.top, AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var profileChip: some View {
        Button {
            wave += 1
            onEditProfile()
        } label: {
            HStack(spacing: AppTheme.Spacing.xs) {
                PlayerAvatarView(player: profile.playerInfo, size: 36)
                    .playerMark(colorIndex: profile.playerInfo.colorIndex, avatarSize: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Playing as").textRole(.eyebrow)
                    Text(profile.name)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                }
                Image(systemName: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .symbolEffect(.bounce, value: wave)
                    .padding(.leading, AppTheme.Spacing.xxs)
            }
            .padding(.leading, AppTheme.Spacing.xxs)
            .padding(.trailing, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xxs)
            .background(AppTheme.Surface.card, in: .capsule)
            .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
            .elevation(.contact)
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Playing as \(profile.name). Edit profile"))
    }
}

/// First-run help on Home (until Got it): how playing together works, in three plain steps, so someone opening KTG
/// alone sees at once that it's for playing with people and how to bring them in.
private struct TogetherIntroCard: View {
    let hasComputerGames: Bool
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("How playing together works")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AppTheme.Spacing.xs)
                Button(action: onDismiss) {
                    Text("Got it")
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Accent.terracotta)
                .padding(.vertical, -AppTheme.Spacing.s)
                .padding(.trailing, -AppTheme.Spacing.xs)
                    .accessibilityHint(Text("Hides this card"))
            }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                StepRow(number: 1, text: "Sit together, or start a FaceTime call with friends.",
                        systemImage: "person.2.fill")
                StepRow(number: 2, text: "One person taps Host and picks a game.",
                        systemImage: "antenna.radiowaves.left.and.right")
                StepRow(number: 3, text: "Everyone else opens KTG and taps Join. On a call, they join from the call instead.",
                        systemImage: "person.badge.plus")
            }
            if hasComputerGames {
                Label("On your own? Tap vs Computer below to play against the computer.",
                      systemImage: "cpu")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, AppTheme.Spacing.xxs)
            }
        }
        .padding(AppTheme.Spacing.m)
        .cardSurface()
    }
}

/// "All", "vs Computer" (games with computer opponents) and one chip per category: oat capsules, the selected one
/// filled terracotta. Exactly one chip is selected at a time.
private struct CategoryChips: View {
    let categories: [GameCategory]
    let showsComputerChip: Bool
    @Binding var filter: CatalogFilter

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: AppTheme.Spacing.xs) {
                ChipButton("All", systemImage: "square.grid.2x2.fill",
                           isSelected: filter.category == nil && !filter.computerOpponents) {
                    filter.category = nil
                    filter.computerOpponents = false
                }
                if showsComputerChip {
                    ChipButton("vs Computer", systemImage: "cpu", isSelected: filter.computerOpponents) {
                        filter.category = nil
                        filter.computerOpponents = true
                    }
                }
                ForEach(categories, id: \.self) { category in
                    ChipButton(category.title, systemImage: category.symbol,
                               isSelected: filter.category == category && !filter.computerOpponents) {
                        filter.category = category
                        filter.computerOpponents = false
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
        }
        .scrollIndicators(.hidden)
        // No edge effect or clipping strip: they drew a lighter band across Home behind the chips.
        .scrollEdgeEffectHidden(true, for: .all)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: filter.category)
        .sensoryFeedback(.selection, trigger: filter.computerOpponents)
    }
}
#endif
