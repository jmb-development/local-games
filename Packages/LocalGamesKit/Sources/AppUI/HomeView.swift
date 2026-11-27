#if os(iOS)
import SwiftUI
import GameCore
import Networking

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
    /// DEBUG only (`-LGDebugScreen lineup`): the generated characters side by side, for judging them.
    @State private var debugLineup = false
    @State private var welcoming = false
    @State private var tapTick = 0
    /// The "how playing together works" card was closed with Got it.
    @AppStorage(HomeView.introDismissedKey) private var introDismissed = false
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Home's measured width. On an iPad it is wider than the readable column, and `sideInset` centres the content.
    @State private var screenWidth: CGFloat = 0

    /// `UserDefaults` key for the dismissed intro card.
    static let introDismissedKey = "home.togetherIntroDismissed"

    private var isInCall: Bool { sharePlay?.isInCall == true }

    /// Extra side margin added to every gutter on Home, so the header, cards and grid sit in a readable centred column
    /// on an iPad while the hero wash and the sideways rows (Featured, chips) still reach the window's edges. Zero on
    /// a phone, which is narrower than the column.
    private var sideInset: CGFloat {
        CGFloat(ScreenLayout.columnInset(width: Double(screenWidth), maxWidth: ScreenLayout.homeWidth))
    }

    /// Home's column width (the whole width on a phone, at most `ScreenLayout.homeWidth`).
    private var columnWidth: Double {
        ScreenLayout.columnWidth(width: Double(screenWidth), maxWidth: ScreenLayout.homeWidth)
    }

    /// A big screen (an iPad): Featured is a grid in the column and the Players filter sits beside the chips.
    private var isWide: Bool { ScreenLayout.homeIsWide(width: Double(screenWidth)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xl) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
                    HomeHeader(profile: model.profile, isInCall: isInCall) { editingProfile = true }
                        .padding(.horizontal, sideInset)
                    // A game this phone was in a moment ago (the app was closed or lost the host): one tap back in.
                    if let offer = model.rejoinOffer {
                        RejoinCard(record: offer,
                                   onRejoin: { model.path = [.rejoin] },
                                   onDismiss: {
                                       withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.screen,
                                                                              reduceMotion: reduceMotion)) {
                                           model.dismissRejoinOffer()
                                       }
                                   })
                            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                            .transition(.opacity)
                    }
                    // FaceTime shows up only while on a call; off a call, the intro explains how to play together.
                    if let sharePlay, sharePlay.isInCall {
                        SharePlayCard(controller: sharePlay)
                            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if !introDismissed {
                        TogetherIntroCard(hasComputerGames: !model.botGames.isEmpty) {
                            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion)) {
                                introDismissed = true
                            }
                        }
                        .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                }
                // Reaches up under the toolbar, so there's no edge where the safe area starts.
                .background(alignment: .bottom) { HeroBackdrop().padding(.top, -240) }
                // The featured games are the main event: always first, never moved by a filter, so the row stays
                // where the thumb left it. Everything else sits under the chips.
                if let featured = featuredGames, !featured.isEmpty {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                        SectionHeading(section: .featured, count: featured.count)
                            .padding(.horizontal, AppTheme.Spacing.l + sideInset)
                        featuredRow(featured)
                    }
                }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.l) {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
                            Text("All games")
                                .textRole(.eyebrow)
                                .accessibilityAddTraits(.isHeader)
                            if isWide {
                                // On an iPad the filter sits with the chips it works with, in the column, rather
                                // than alone in the far corner of a wide toolbar.
                                Spacer(minLength: 0)
                                playersMenu(inColumn: true)
                            }
                        }
                        .padding(.leading, AppTheme.Spacing.l + sideInset)
                        .padding(.trailing, (isWide ? AppTheme.Spacing.gutter : AppTheme.Spacing.l) + sideInset)
                        CategoryChips(categories: model.categories, showsComputerChip: !model.botGames.isEmpty,
                                      filter: $model.filter, sideInset: sideInset)
                    }
                    gameGrid
                    // Once the intro card (which carries the invite) is closed, the invite still has a home at the
                    // end of the games, so KTG can always be shared.
                    if introDismissed {
                        InviteShareButton()
                            .frame(maxWidth: .infinity)
                            .padding(.top, AppTheme.Spacing.s)
                    }
                }
            }
            .padding(.bottom, AppTheme.Spacing.xl)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isInCall)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion),
                       value: model.rejoinOffer)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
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
                            onSolo: {
                                launch(game) { _ = model.playSolo(game) }
                                detailGame = nil
                            },
                            onComputer: { close(then: { computerGame = game }) })
        }
        .sheet(item: $computerGame, onDismiss: runAfterDetail) { game in
            ComputerSetupSheet(model: model, game: game) { opponents, difficulty in
                launch(game) { _ = model.playVsComputer(game, opponents: opponents, difficulty: difficulty) }
                computerGame = nil
            }
        }
        .sheet(isPresented: $editingProfile) { ProfileEditorSheet(model: model) }
        #if DEBUG
        .fullScreenCover(isPresented: $debugLineup) { AvatarLineupSheet(own: model.profile.look) }
        #endif
        // Closing the welcome (Done or Skip for now) joins a friend's invite that was waiting for a name.
        .sheet(isPresented: $welcoming, onDismiss: { sharePlay?.resumePending() }) {
            ProfileEditorSheet(model: model, isWelcome: true)
        }
        .onChange(of: sharePlay?.needsWelcome == true) { _, needs in
            if needs { welcoming = true }
        }
        .task {
            // First launch: ask for a name once. Done and Skip for now both mark it as confirmed.
            // A DEBUG screenshot launch (`-LGDebugScreen`) skips it, so a fresh simulator goes straight in.
            if !ProfileConfirmation.isConfirmed() && model.activeSession == nil && !Self.isDebugScreenLaunch {
                welcoming = true
            }
            #if DEBUG
            openDebugScreen()
            #endif
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tapTick)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: model.filter)
    }

    /// True for a DEBUG build launched with `-LGDebugScreen` (never in release).
    private static var isDebugScreenLaunch: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-LGDebugScreen")
        #else
        return false
        #endif
    }

    #if DEBUG
    /// DEBUG only, for screenshots: `-LGDebugScreen host|join|detail|computer|profile|welcome|lobby|lineup` opens that screen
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
        case "lineup": debugLineup = true
        case let screen where screen == "lobby" || screen.hasPrefix("lobby:"):
            // `lobby` or `lobby:<gameID>` starts hosting and shows the lobby (alone, with that game picked).
            let id = screen.hasPrefix("lobby:") ? String(screen.dropFirst("lobby:".count)) : nil
            _ = model.host(sessionName: "", gameID: id)
        case let screen where screen.hasPrefix("play:"):
            // `play:<gameID>` starts a vs-computer match of that game straight away.
            let id = String(screen.dropFirst("play:".count))
            if let game = model.games.first(where: { $0.id == id }) {
                _ = model.playVsComputer(game, difficulty: .medium)
            }
        default: break
        }
    }
    #endif

    private func close(then action: @escaping () -> Void) {
        afterDetail = action
        detailGame = nil
    }

    /// Starts a game from the sheet that is closing, in one movement: the game's curtain ("Starting …") fades in
    /// over Home as the sheet slides away, then the session appears over it at once (no slide-up) showing the same
    /// card, which stays up until the game has its orientation (`GameCurtain`). Call before clearing the sheet's item.
    private func launch(_ game: AnyGame, start: @escaping () -> Void) {
        withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion)) {
            model.launchingGame = game
        }
        afterDetail = { [model] in
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { start() }
            // It could not start: show Home again.
            if model.activeSession == nil { model.launchingGame = nil }
        }
    }

    private func runAfterDetail() {
        let action = afterDetail
        afterDetail = nil
        action?()
    }

    /// Two cards side by side on a phone, three or four in an iPad's column, one at accessibility text sizes.
    private var columns: [GridItem] {
        let count = ScreenLayout.homeColumns(contentWidth: columnWidth,
                                             accessibilityText: dynamicTypeSize.isAccessibilitySize)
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

    /// The Featured section's games (shown above the chips), or nil when there is no such section.
    private var featuredGames: [AnyGame]? {
        model.homeSections.first { $0.section == .featured }?.games
    }

    /// The unfiltered rest of Home: each section after Featured as a grid, then the Labs switch.
    private var sectionedGames: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxl) {
            ForEach(model.homeSections.filter { $0.section != .featured }) { entry in
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    SectionHeading(section: entry.section, count: entry.games.count)
                        .padding(.horizontal, AppTheme.Spacing.l + sideInset)
                    LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
                        ForEach(entry.games) { game in card(for: game, featured: false) }
                    }
                    .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                }
            }
            if model.labsAvailable {
                ExperimentalToggle(isOn: $model.showsExperimentalGames)
                    .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
            }
            if model.showsExperimentalGames {
                SimulatedLagPicker(lag: $model.simulatedLag)
                    .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                NearbyLinkPicker(link: $model.nearbyLink)
                    .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion),
                   value: model.showsExperimentalGames)
    }

    /// The front door: big cards in a paged row on a phone, peeking the next one so it reads as scrollable. On an
    /// iPad, a grid that fills the column edge to edge (three across, two rows), lined up with the grid below.
    @ViewBuilder
    private func featuredRow(_ games: [AnyGame]) -> some View {
        let count = ScreenLayout.featuredColumns(contentWidth: columnWidth,
                                                 accessibilityText: dynamicTypeSize.isAccessibilitySize)
        if count > 0 {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppTheme.Spacing.s, alignment: .top),
                                     count: count),
                      spacing: AppTheme.Spacing.s) {
                ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                    card(for: game, featured: true)
                        .setDownEntrance(index: index, delay: 0.05)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
        } else {
            featuredScrollRow(games)
        }
    }

    /// The phone's Featured row: sideways, paged by card.
    private func featuredScrollRow(_ games: [AnyGame]) -> some View {
        ScrollView(.horizontal) {
            // A plain HStack (six cards): a lazy stack could rebuild a card scrolled far away and replay its entrance.
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                    card(for: game, featured: true)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 320 : 280)
                        .setDownEntrance(index: index, delay: 0.05)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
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
            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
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
        // On an iPad the Players filter sits beside the chips instead (`isWide`).
        if !isWide {
            ToolbarItem(placement: .topBarTrailing) { playersMenu() }
        }
    }

    /// The player-count filter: a menu of "Any number", "Just me" and 2 to 8 players.
    /// `inColumn` (iPad): an oat capsule with a 44 pt target beside the chips; otherwise the bare toolbar label.
    private func playersMenu(inColumn: Bool = false) -> some View {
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
            .padding(.horizontal, inColumn ? AppTheme.Spacing.s : 4)
            .frame(minHeight: inColumn ? 44 : nil)
            .background(inColumn ? AppTheme.Surface.oat : .clear, in: .capsule)
            .contentShape(.capsule)
        }
        .accessibilityLabel(Text("How many players"))
        .accessibilityValue(Text(model.filter.playerCount.map(Self.playersText) ?? "Any number"))
    }

    private static func playersText(_ n: Int) -> String { n == 1 ? "Just me" : "\(n) players" }

    /// Host (the one tinted action) and Join, on glass, floating over the games. On an iPad the pair is centred and
    /// at most `homeBarWidth` wide, rather than two very long buttons across the column.
    private var actionBar: some View {
        GlassEffectContainer(spacing: AppTheme.Spacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.s) { actionButtons }
                VStack(spacing: AppTheme.Spacing.xs) { actionButtons }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
        .readableColumn(maxWidth: ScreenLayout.homeBarWidth)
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

/// Test builds only, under the Labs switch: which radio nearby games use (`NearbyLink`). Classic is
/// MultipeerConnectivity; Direct is the Network.framework peer-to-peer link being tried for issue 75.
private struct NearbyLinkPicker: View {
    @Binding var link: NearbyLink

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 40, height: 40)
                .background(AppTheme.Surface.oat, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nearby connection")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("Pick the same one on every device. They can't see each other's games.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            Spacer(minLength: 0)
            Picker("Nearby connection", selection: $link) {
                ForEach(NearbyLink.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .tint(AppTheme.Ink.secondary)
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
    }
}

/// Test builds only (it sits under the Labs switch, which only they have): made-up lag on nearby games, to feel a FaceTime game in one room.
private struct SimulatedLagPicker: View {
    @Binding var lag: SimulatedLag

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "tortoise")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 40, height: 40)
                .background(AppTheme.Surface.oat, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Fake FaceTime lag")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("Nearby games only. Turn it on for every device.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            Spacer(minLength: 0)
            Picker("Fake FaceTime lag", selection: $lag) {
                ForEach(SimulatedLag.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .tint(AppTheme.Ink.secondary)
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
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
                          : "With anyone on a phone or FaceTime call, or in the same room.")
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

/// First-run help on Home (until Got it), off a call. Call first: the far-away path is the headline (start a
/// FaceTime call, open KTG, everyone joins from the call), with "send them KTG" right there because both phones need
/// the app; sitting together is one short line (the Host and Join bar below covers it). Two short ways in, side by
/// side when they fit, instead of a numbered list that pushed the games below the fold.
private struct TogetherIntroCard: View {
    let hasComputerGames: Bool
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Two ways to play together")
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
            // Side by side up to the largest standard text size (wrapping text never "fits" a ViewThatFits test,
            // so pick by size); stacked beyond it.
            let layout = dynamicTypeSize > .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppTheme.Spacing.xs))
                : AnyLayout(HStackLayout(alignment: .top, spacing: AppTheme.Spacing.xs))
            layout { ways }
            InviteShareButton(title: "Send KTG to someone", fullWidth: true)
            if hasComputerGames {
                Label("On your own? The vs Computer chip lists games you can play alone.", systemImage: "cpu")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(AppTheme.Spacing.m)
        .cardSurface()
    }

    @ViewBuilder
    private var ways: some View {
        WayTile(systemImage: "video.fill", tint: AppTheme.Accent.sage, title: "Far apart",
                text: "Start a phone or FaceTime call and open KTG. Everyone on the call joins with one tap.")
        WayTile(systemImage: "person.2.fill", tint: AppTheme.Accent.terracotta, title: "Same room",
                text: "One person taps Host. Everyone else taps Join.")
    }
}

/// One way in on the intro card: a small saucer, a bold title and one plain line, on an oat well.
private struct WayTile: View {
    let systemImage: String
    let tint: Color
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            HStack(spacing: AppTheme.Spacing.xs) {
                SaucerTile(systemImage: systemImage, tint: tint, size: 32)
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// "All", "vs Computer" (games with computer opponents) and one chip per category: oat capsules, the selected one
/// filled terracotta. Exactly one chip is selected at a time.
private struct CategoryChips: View {
    let categories: [GameCategory]
    let showsComputerChip: Bool
    @Binding var filter: CatalogFilter
    /// Extra side margin (Home's readable column on an iPad; zero on a phone): the chips start in line with the
    /// column but still scroll across the whole window.
    var sideInset: CGFloat = 0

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
            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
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
