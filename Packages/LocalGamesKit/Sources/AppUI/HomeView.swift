#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Home: the header (what KTG is, the profile chip), on a FaceTime call a "You're on FaceTime" card, category chips,
/// the Featured row (the front door), the sectioned game grid, the Labs switch, and a floating Host / Join bar (each
/// with a line saying what it does) that content scrolls under. The first launch opens the intro (`IntroSheet`),
/// then the name sheet; the "?" in the top bar opens the intro again.
struct HomeView: View {
    @Bindable var model: AppModel
    @State private var detailGame: AnyGame?
    /// The game whose "vs Computer" setup sheet is open.
    @State private var computerGame: AnyGame?
    /// The game whose Learn walk-through is open (`LessonDemoGame`).
    @State private var lessonDemoGame: AnyGame?
    /// What to do once a sheet has finished dismissing (presenting a cover mid-dismissal can fail).
    @State private var afterDetail: (() -> Void)?
    @State private var editingProfile = false
    /// DEBUG only (`-LGDebugScreen lineup`): the generated characters side by side, for judging them.
    @State private var debugLineup = false
    #if DEBUG
    /// DEBUG only (`-LGDebugScreen tiny-people` and its other pages): the tiny people by themselves.
    @State private var debugTinyPeople: TinyPeopleSheet.Page?
    #endif
    @State private var welcoming = false
    @State private var showingIntro = false
    /// The name sheet is waiting for the intro to close (first launch, or a friend's invite arrived meanwhile).
    @State private var welcomeAfterIntro = false
    @State private var tapTick = 0
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Home's measured width. On an iPad it is wider than the readable column, and `sideInset` centres the content.
    @State private var screenWidth: CGFloat = 0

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
                    // FaceTime shows up only while on a call. How playing together works is the intro ("?").
                    if let sharePlay, sharePlay.isInCall {
                        SharePlayCard(controller: sharePlay)
                            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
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
                    // KTG can always be shared from the end of the games (both phones need it).
                    InviteShareButton()
                        .frame(maxWidth: .infinity)
                        .padding(.top, AppTheme.Spacing.s)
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
                            onComputer: { close(then: { computerGame = game }) },
                            onLearn: model.hasLesson(game) ? { learn(game) } : nil)
        }
        // A game without computer players learns in a walk-through of its own.
        .fullScreenCover(item: $lessonDemoGame) { game in LessonDemoScreen(game: game, me: model.me) }
        .sheet(item: $computerGame, onDismiss: runAfterDetail) { game in
            ComputerSetupSheet(model: model, game: game) { opponents, difficulty in
                launch(game) { _ = model.playVsComputer(game, opponents: opponents, difficulty: difficulty) }
                computerGame = nil
            }
        }
        .sheet(isPresented: $editingProfile) { ProfileEditorSheet(model: model) }
        #if DEBUG
        .fullScreenCover(isPresented: $debugLineup) { AvatarLineupSheet(own: model.profile.look) }
        .fullScreenCover(item: $debugTinyPeople) { TinyPeopleSheet(page: $0) }
        #endif
        // Skip, Done, Let's play or a swipe down all count as seen; the name sheet follows when it's waiting.
        .sheet(isPresented: $showingIntro, onDismiss: introClosed) {
            IntroSheet(games: featuredGames?.map(\.info) ?? Array(model.visibleGames.prefix(3).map(\.info)))
        }
        // Closing the welcome (Done or Skip for now) joins a friend's invite that was waiting for a name.
        .sheet(isPresented: $welcoming, onDismiss: { sharePlay?.resumePending() }) {
            ProfileEditorSheet(model: model, isWelcome: true)
        }
        .onChange(of: sharePlay?.needsWelcome == true) { _, needs in
            guard needs else { return }
            // A friend's invite is waiting for a name: close the intro first (one sheet at a time).
            if showingIntro {
                welcomeAfterIntro = true
                showingIntro = false
            } else {
                welcoming = true
            }
        }
        .task {
            // First launch: the intro once, then the name once (Done and Skip for now both confirm it).
            // A DEBUG screenshot launch (`-LGDebugScreen`) skips both, so a fresh simulator goes straight in.
            switch Onboarding.launchStep(introSeen: Onboarding.hasSeenIntro(),
                                         profileConfirmed: ProfileConfirmation.isConfirmed(),
                                         inSession: model.activeSession != nil,
                                         isScreenshotLaunch: Self.isDebugScreenLaunch) {
            case .intro:
                welcomeAfterIntro = !ProfileConfirmation.isConfirmed()
                showingIntro = true
            case .welcome: welcoming = true
            case .none: break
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
    /// DEBUG only, for screenshots: `-LGDebugScreen <screen>` opens that screen at launch (docs/SCREENSHOTS.md). Home's
    /// own are `home`, `host`, `join`, `detail`, `computer` (both with `:<game>`, or the first game that offers it), `profile`,
    /// `welcome`, `intro`, `lineup` and `tiny-people`, `tiny-hair`, `tiny-poses` and `tiny-tones`; `DebugScreens` has the ones that start a session. A screen or game it can't
    /// open is a crash, so CI's pictures fail instead of showing Home.
    private func openDebugScreen() {
        guard let screen = DebugScreens.requested else { return }
        let parts = screen.split(separator: ":").map(String.init)
        let game = parts.count > 1 ? model.games.first { $0.id == parts[1] } : nil
        if parts.count > 1 && game == nil { fatalError("-LGDebugScreen: no game \(parts[1])") }
        switch parts.first {
        case "home": break
        case "host": model.path = [.hostSetup(gameID: nil)]
        case "join": model.path = [.join]
        case "detail": detailGame = game ?? model.games.first { $0.info.supportsMultiplayer && $0.supportsBots }
        case "computer": computerGame = game ?? model.botGames.first
        case "profile": editingProfile = true
        case "welcome": welcoming = true
        case "intro": showingIntro = true
        case "lineup": debugLineup = true
        case "tiny-people", "tiny-hair", "tiny-poses", "tiny-tones": debugTinyPeople = TinyPeopleSheet.Page(rawValue: screen)
        default:
            if !DebugScreens.open(screen, in: model, ready: { if DebugScreens.variant == nil { DebugScreens.markReady() } }) {
                fatalError("-LGDebugScreen can't open \(screen)")
            }
            return
        }
        DebugScreens.markReady()
    }
    #endif

    /// Learn: a lesson match against held-back computer players, or the game's own walk-through.
    /// Called from the game's page, which closes first.
    private func learn(_ game: AnyGame) {
        if game.hasLessonDemo {
            close(then: { lessonDemoGame = game })
        } else {
            launch(game) { _ = model.playLesson(game) }
            detailGame = nil
        }
    }

    private func introClosed() {
        Onboarding.markIntroSeen()
        if welcomeAfterIntro {
            welcomeAfterIntro = false
            welcoming = true
        }
    }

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

    /// The shelf: one column of box spines on a phone, two in an iPad's column (`ScreenLayout.shelfColumns`).
    private var columns: [GridItem] {
        let count = ScreenLayout.shelfColumns(contentWidth: columnWidth,
                                              accessibilityText: dynamicTypeSize.isAccessibilitySize)
        return Array(repeating: GridItem(.flexible(), spacing: AppTheme.Spacing.s, alignment: .top), count: count)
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

    /// The unfiltered rest of Home: each section after Featured as a shelf of box spines, then the Labs switch.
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
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? 320 : 290)
                        .setDownEntrance(index: index, delay: 0.05)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, AppTheme.Spacing.gutter + sideInset)
            // Room for the lids' hard shadows, which the scroll view would otherwise cut off.
            .padding(.vertical, AppTheme.Spacing.xs)
            .padding(.trailing, AppTheme.Spacing.xs)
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
        // Printed paper squares of their own, so the bar's glass is hidden behind them.
        ToolbarItem(placement: .topBarLeading) {
            IntroHelpButton { showingIntro = true }
        }
        .sharedBackgroundVisibility(.hidden)
        // On an iPad the Players filter sits beside the chips instead (`isWide`).
        if !isWide {
            ToolbarItem(placement: .topBarTrailing) { playersMenu() }
                .sharedBackgroundVisibility(.hidden)
        }
    }

    /// The player-count filter: a menu of "Any number", "Just me" and 2 to 8 players, on a printed paper tab
    /// (44 pt target), in the toolbar on a phone and beside the chips on an iPad (`inColumn`).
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
            .font(.ktg(.subheadline, weight: .bold))
            .foregroundStyle(AppTheme.Ink.primary)
            .fixedSize()
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: 36)
            .printedChrome()
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .accessibilityLabel(Text("How many players"))
        .accessibilityValue(Text(model.filter.playerCount.map(Self.playersText) ?? "Any number"))
    }

    private static func playersText(_ n: Int) -> String { n == 1 ? "Just me" : "\(n) players" }

    /// Host (the one tinted action) and Join, on glass, floating over the games. On an iPad the pair is centred and
    /// at most `homeBarWidth` wide, rather than two very long buttons across the column.
    private var actionBar: some View {
        GlassEffectContainer(spacing: AppTheme.Spacing.s) {
            // Side by side, each line wrapping under its button (a wrapping line never "fits" a ViewThatFits test,
            // so pick by text size); stacked at accessibility sizes.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: AppTheme.Spacing.xs))
                : AnyLayout(HStackLayout(alignment: .top, spacing: AppTheme.Spacing.s))
            layout { actionButtons }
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
            ActionButtonLabel(title: "Host", line: Onboarding.hostLine, systemImage: "antenna.radiowaves.left.and.right")
        }
        .buttonStyle(.bigPrimary)
        .accessibilityLabel(Text("Host a game"))
        .accessibilityHint(Text(Onboarding.hostLine))
        Button {
            model.path.append(.join)
        } label: {
            ActionButtonLabel(title: "Join", line: Onboarding.joinLine, systemImage: "person.badge.plus")
        }
        .buttonStyle(.bigSecondary)
        .accessibilityLabel(Text("Join a game"))
        .accessibilityHint(Text(Onboarding.joinLine))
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
                        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.tiny,
                                                                     style: .continuous))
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

/// Test builds only (it sits under the Labs switch, which only they have): made-up lag on nearby games, to feel a FaceTime game in one room.
private struct SimulatedLagPicker: View {
    @Binding var lag: SimulatedLag

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "tortoise")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 40, height: 40)
                .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Fake FaceTime lag")
                    .font(.ktg(.subheadline, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("Nearby games only. Turn it on for every device.")
                    .font(.ktg(.footnote))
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
                    .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show experimental games")
                        .font(.ktg(.subheadline, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text("Games still being tested appear in Labs.")
                        .font(.ktg(.footnote))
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

/// What KTG is in one look, and who you are: the printed logo (the name in condensed capitals on a box-red label,
/// set down slightly crooked like a sticker on a box), the plain line, and the profile tab.
private struct HomeHeader: View {
    let profile: PlayerProfile
    let isInCall: Bool
    let onEditProfile: () -> Void
    @State private var wave = 0

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
            BoxLogo()
            Text(isInCall ? "You're on a call. Start a game and everyone on it can join."
                          : "Games to play together, with anyone on a phone or FaceTime call, or in the same room.")
                .font(.ktg(.body))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            profileChip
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
                    .font(.ktg(.subheadline, weight: .bold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .symbolEffect(.bounce, value: wave)
                    .padding(.leading, AppTheme.Spacing.xxs)
            }
            .padding(.leading, AppTheme.Spacing.xxs)
            .padding(.trailing, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xxs)
            .cardSurface(radius: AppTheme.Radius.small, elevation: .resting)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Playing as \(profile.name). Edit profile"))
    }
}

/// The KTG logo as a printed label: "Kitchen Table Games" in condensed capitals, knocked out of a box-red block with
/// an ink outline and a hard shadow, turned a degree and a half like a sticker on a box (square at accessibility
/// text sizes, where it wraps).
struct BoxLogo: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
        Text("Kitchen Table Games")
            .textRole(.boxTitle)
            .foregroundStyle(AppTheme.Label.onBoxRed)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xs)
            .background(AppTheme.Accent.boxRed, in: shape)
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.ink) }
            .elevation(.resting)
            .rotationEffect(.degrees(dynamicTypeSize.isAccessibilitySize ? 0 : -1.5), anchor: .bottomLeading)
            .padding(.top, AppTheme.Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A Host or Join label: the icon and word, and under them a short line saying what the button does (a friend
/// couldn't tell what Host was for). The line wraps to two lines rather than truncating.
private struct ActionButtonLabel: View {
    let title: String
    let line: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 2) {
            Label(title, systemImage: systemImage)
            Text(line)
                .font(.ktg(.footnote, weight: .bold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "All", "vs Computer" (games with computer opponents) and one chip per category: printed tabs, the selected one
/// filled box red. Exactly one chip is selected at a time.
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
