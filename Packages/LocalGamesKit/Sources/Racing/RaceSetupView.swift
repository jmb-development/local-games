#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Before the first race: "what are we racing" (everyone votes for a cup of four races, or a single race on one
/// circuit or Random) and "my kart" (each player builds theirs in the garage while they wait). Tapping a card is a
/// vote; tap another to change it. Each card shows who voted for it, the header shows the countdown and what we are
/// waiting for, and the race starts as soon as everyone has picked.
///
/// The layout follows the size the view is actually given, not the orientation it was asked for: side by side when
/// it is wider than tall (vote column on the left, garage on the right), stacked when it is taller than wide (vote
/// list, then the garage, in one scroll), so the moment before the phone turns sideways shows a proper portrait
/// screen instead of the landscape one squeezed.
///
/// Budget (points). Phones: 852 x 393 landscape with 59 each side and 21 at the bottom (safe 734 x 372); 667 x 375
/// with no insets; 393 x 852 portrait with 59 top and 34 bottom (safe 393 x 759); 375 x 667 with 20 top.
/// - Both layouts run down to the screen's bottom edge (the safe area's bottom inset is added back), so lists scroll
///   on under the home indicator instead of stopping on a blank strip; each list's bottom margin is that inset plus
///   its fade plus 8, so its last card always scrolls fully clear of the fade.
/// - Header. 6 top + a 48 row + 8 + 32 to 36 (mode switch) = 94 to 98, then 8: lists start 106 down at most.
///   The row clears the Leave and menu circles by 12 (it starts at `GameChrome.landscapeCorner.width` (92) + 12 =
///   104 from the safe area's leading edge; the visible circles end at 84, so 20 of air). Its centre is 30 down, the
///   circles' 24: the 6 pt shift is what gives the ring room above it.
/// - Ring. 36 across, stroke max(4, 36 / 9) = 4, so it reaches 20 from its centre at rest and 21.2 at the urgent
///   1.06 pulse, inside its 48 frame (24) with 2.8 to spare; 4 trailing padding puts it 6.8 to 8 from the column's
///   edge. Top: 6 + 24 - 21.2 = 8.8 from the safe top at the pulse peak, 10 at rest (in landscape the safe top is
///   the screen's top; in portrait it is below the Dynamic Island). Bottom: 6 + 24 + 20 = 50, then 4 + 8 to the
///   switch. The Dynamic Island sits in the side inset in landscape, which neither column enters.
/// - Widths, side by side. Inside the 16 pt side margins: 852 702, 667 635. Garage (702 - 20) x 0.47 = 320 (852),
///   clamped to 290 on 667; vote column 702 - 320 - 20 = 362 (852), 635 - 290 - 20 = 325 (667). Title and status get
///   362 - 88 - 8 - 48 - 4 = 214 (852) and 177 (667): "Vote for a race" is about 130, the status line about 170 and
///   may take its second line on the 667 phone.
/// - Heights, side by side. Vote list: 852 393 - 106 = 287, 667 375 - 106 = 269. Cups: 4 + 18 caption + 8 + 112 +
///   8 + 112 = 262, so two whole cups always show and on the 852 phone the third peeks into the 16 pt fade.
///   Garage card: 8 from the top to 8 above the screen's bottom (852 377 tall, 667 359): pinned summary 107 (12 +
///   82 + 12 + hairline), options 270 / 252: Body, Wheels and Topping (12 + 3 x 64 + 2 x 12 = 228) always show and
///   the Steering heading rises into the 24 pt fade, which says the panel scrolls.
/// - Widths, stacked. 375 - 32 = 343 and 393 - 32 = 361 for everything; the garage's chips wrap onto rows there
///   (the card's inside is 319 / 337, so two or three chips a row).
/// - Larger Dynamic Type: at accessibility sizes the header and the kart summary move into their scroll views, so
///   nothing is pinned that could fill a column; below that every text can wrap and each column scrolls.
struct RaceSetupView: View {
    let context: GameViewContext<Racing>
    /// Which list this phone is showing (each player browses on their own).
    @State private var showCups = true
    /// This phone's kart (see `RaceGarage`).
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The faded strip at the bottom of the garage panel, telling the player there is more below.
    private static let garageFade: CGFloat = 24
    /// The faded strip at the bottom of the vote list (shallower, so it never dims a whole row of track outlines).
    private static let listFade: CGFloat = 16
    /// The header's drop from the safe top, which gives the countdown ring clearance above it.
    private static let headerTop: CGFloat = 6
    /// The countdown ring's diameter and its square frame (see the budget above).
    private static let ringSize: CGFloat = 36
    private static let ringFrame: CGFloat = 48

    /// Stacked (portrait) when the space given is taller than it is wide.
    static func stacks(_ size: CGSize) -> Bool { size.width < size.height }

    /// The garage column's width beside the vote column, from the width inside the side margins.
    static func garageWidth(inside width: CGFloat, big: Bool) -> CGFloat {
        CGFloat(RaceSetupLayout.garageWidth(inside: Double(width), big: big))
    }

    /// The header row's leading inset that clears the Leave and menu circles (measured from the safe area's edge,
    /// and the column already starts `m` in from it), less however far a centred iPad column sits in from that edge.
    /// On a phone the offset is 0, so this is always 92 - 16 + 12 = 88.
    static func headerLeading(offset: Double) -> CGFloat {
        let clearance = GameChrome.landscapeCorner.width - AppTheme.Spacing.m + AppTheme.Spacing.s
        return CGFloat(RaceSetupLayout.headerLeading(clearance: Double(clearance), offset: offset))
    }

    var body: some View {
        let view = context.publicView
        let myVote = view.vote(of: context.me)
        // At accessibility sizes nothing stays pinned: the header and the kart summary scroll with the rest.
        let pins = !dynamicTypeSize.isAccessibilitySize
        GeometryReader { geo in
            let bottomInset = geo.safeAreaInsets.bottom
            let inside = geo.size.width - 2 * AppTheme.Spacing.m
            // An iPad (never a phone): a wider garage with its chips wrapped, and both columns at their content's
            // height (top-aligned, so the header stays put when the Cup / Single race switch changes the list),
            // instead of a phone's two full-height scrolling panels.
            let big = ScreenLayout.isBig(width: Double(geo.size.width), height: Double(geo.size.height))
            Group {
                if Self.stacks(geo.size) {
                    stacked(view, myVote: myVote, pins: pins, bottomInset: bottomInset,
                            headerLeading: Self.headerLeading(offset: RaceSetupLayout.stackedOffset(
                                inside: Double(inside))))
                } else {
                    sideBySide(view, myVote: myVote, pins: pins, bottomInset: bottomInset,
                               garageWidth: Self.garageWidth(inside: inside, big: big), big: big,
                               headerLeading: Self.headerLeading(offset: RaceSetupLayout.sideBySideOffset(
                                   inside: Double(inside), big: big)))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.m)
            // Down to the screen's bottom edge, under the home indicator: the lists' bottom margins add the inset
            // back, so nothing that matters ends up under it.
            .frame(width: geo.size.width, height: geo.size.height + bottomInset, alignment: .top)
        }
        .fontDesign(.rounded)
        .background(AppTheme.Surface.base.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: myVote)
        .onAppear {
            // Open on the list that holds my vote (a screen rebuilt mid-vote).
            if let myVote { showCups = myVote.isCup }
        }
    }

    // MARK: Layouts

    /// Held sideways: the vote column on the left, the garage panel on the right. On an iPad the vote column stops
    /// at a readable width and the pair sits centred (the frame below it centres it; see `RaceSetupLayout`); a
    /// phone's vote column is always narrower than that cap, so it still takes all the width the garage leaves.
    private func sideBySide(_ view: Racing.PublicView, myVote: RaceChoice?, pins: Bool, bottomInset: CGFloat,
                            garageWidth: CGFloat, big: Bool, headerLeading: CGFloat) -> some View {
        let scrollingVote = VStack(spacing: AppTheme.Spacing.xs) {
            if pins { header(view, myVote: myVote, leading: headerLeading) }
            voteList(bottomInset: bottomInset) {
                if !pins { header(view, myVote: myVote, leading: headerLeading) }
                choices(view, myVote: myVote)
            }
        }
        return HStack(alignment: .top, spacing: AppTheme.Spacing.l) {
            Group {
                if big {
                    // Everything at its own height when it fits (the usual case on an iPad), the scrolling list
                    // otherwise (a long track list, big text, a short window).
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: AppTheme.Spacing.xs) {
                            header(view, myVote: myVote, leading: headerLeading)
                            VStack(spacing: AppTheme.Spacing.xs) { choices(view, myVote: myVote) }
                                .padding(.top, AppTheme.Spacing.xxs)
                        }
                        .padding(.bottom, AppTheme.Spacing.m)
                        scrollingVote
                    }
                } else {
                    scrollingVote
                }
            }
            .frame(maxWidth: CGFloat(RaceSetupLayout.maxVoteWidth), maxHeight: .infinity, alignment: .top)

            Group {
                if big {
                    ViewThatFits(in: .vertical) {
                        garageCard
                            .padding(.vertical, AppTheme.Spacing.xs)
                        garagePanel(pinsSummary: pins, bottomInset: bottomInset, wrapsChips: true)
                    }
                } else {
                    garagePanel(pinsSummary: pins, bottomInset: bottomInset, wrapsChips: false)
                }
            }
            .frame(width: garageWidth)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Upright (the moment before the phone turns, or a phone that will not rotate): the header pinned, then one
    /// scroll with the vote list and the whole garage under it.
    /// Kept to the same readable width as the vote column (wider than any phone, so phones are unchanged).
    private func stacked(_ view: Racing.PublicView, myVote: RaceChoice?, pins: Bool, bottomInset: CGFloat,
                         headerLeading: CGFloat) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            if pins { header(view, myVote: myVote, leading: headerLeading) }
            voteList(bottomInset: bottomInset) {
                if !pins { header(view, myVote: myVote, leading: headerLeading) }
                choices(view, myVote: myVote)
                garageCard
                    .padding(.top, AppTheme.Spacing.s)
            }
        }
        .frame(maxWidth: CGFloat(RaceSetupLayout.maxVoteWidth), maxHeight: .infinity, alignment: .top)
    }

    /// The vote column's scroll: it reaches 8 pt past the column on each side, so the cards' shadows and my pick's
    /// 2 pt outline are never cut by its edge (the cards still line up with the header), runs to the screen's bottom
    /// and fades there, and lets its last card scroll clear of the fade and the home indicator.
    private func voteList<Content: View>(bottomInset: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.xs) {
                content()
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.horizontal, AppTheme.Spacing.xs, for: .scrollContent)
        .contentMargins(.top, AppTheme.Spacing.xxs, for: .scrollContent)
        .contentMargins(.bottom, bottomInset + Self.listFade + AppTheme.Spacing.xs, for: .scrollContent)
        // The margins above already allow for the home indicator; this stops the scroll view adding it again.
        .ignoresSafeArea(.container, edges: .bottom)
        .mask { Self.bottomFadeMask(Self.listFade) }
        .padding(.horizontal, -AppTheme.Spacing.xs)
    }

    private static func bottomFadeMask(_ fade: CGFloat) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fade)
        }
    }

    // MARK: Vote column

    /// Title, status line and countdown ring in one row beside the Leave and menu circles, the mode switch under it.
    /// `leading` is the row's inset that keeps it clear of those circles (`headerLeading(offset:)`).
    private func header(_ view: Racing.PublicView, myVote: RaceChoice?, leading: CGFloat) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.isSolo ? "Pick your race" : "Vote for a race")
                        .textRole(.displaySmall)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    status(view, myVote: myVote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CountdownRing(remaining: view.countdown, total: timerTotal(view), size: Self.ringSize, tint: myTint)
                    .frame(width: Self.ringFrame, height: Self.ringFrame)
                    .padding(.trailing, AppTheme.Spacing.xxs)
            }
            // 12 clear of the Leave and menu circles in the top-leading corner (measured from the safe area's edge,
            // and this column already starts `m` in from it; less when a centred iPad column already clears them).
            .padding(.leading, leading)
            .frame(minHeight: max(GameChrome.landscapeCorner.height, Self.ringFrame))
            .padding(.top, Self.headerTop)
            Picker("Race type", selection: $showCups) {
                Text("Cup").tag(true)
                Text("Single race").tag(false)
            }
            .pickerStyle(.segmented)
        }
    }

    /// One line under the title: what to do, who we are waiting for (people only), or that the race is starting.
    /// This is the only hint on the screen; nothing floats over the cards.
    private func status(_ view: Racing.PublicView, myVote: RaceChoice?) -> some View {
        let here = Set(view.cars.map(\.id))
        let waiting = context.players.filter { here.contains($0.id) && !$0.isBot && view.vote(of: $0.id) == nil }
        return HStack(spacing: AppTheme.Spacing.xxs + 2) {
            if myVote == nil {
                Image(systemName: "hand.tap.fill")
                    .foregroundStyle(myTint)
                Text(context.isSolo ? "Pick a cup or a track" : "Pick one. Most votes wins.")
            } else if waiting.isEmpty {
                Image(systemName: "flag.checkered")
                Text("Starting…")
            } else {
                Text("Waiting for")
                    .foregroundStyle(AppTheme.Ink.secondary)
                HStack(spacing: -6) {
                    ForEach(waiting.prefix(4)) { player in
                        PlayerAvatarView(player: player, size: 20)
                    }
                }
                Text(waiting.count == 1 ? waiting[0].name : "\(waiting.count) players")
                    .lineLimit(1)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(AppTheme.Ink.primary)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// The cards for the list this phone is showing.
    @ViewBuilder
    private func choices(_ view: Racing.PublicView, myVote: RaceChoice?) -> some View {
        if showCups {
            Text("Four races in a row. Most points wins the cup.")
                .font(.footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: AppTheme.Spacing.s)],
                      spacing: AppTheme.Spacing.xs) {
                ForEach(RaceCups.all) { cup in
                    CupChoiceCard(cup: cup, voters: voters(for: .cup(cup.id), in: view),
                                  isMine: myVote == .cup(cup.id), tint: myTint) {
                        context.send(.choose(.cup(cup.id)))
                    }
                }
            }
        } else {
            singleRaceList(view, myVote: myVote)
        }
    }

    @ViewBuilder
    private func singleRaceList(_ view: Racing.PublicView, myVote: RaceChoice?) -> some View {
        RandomChoiceCard(voters: voters(for: .random, in: view), isMine: myVote == .random, tint: myTint) {
            context.send(.choose(.random))
        }
        ForEach(RaceCups.all) { cup in
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Label(cup.name, systemImage: cup.symbol)
                    .textRole(.eyebrow)
                    .padding(.top, AppTheme.Spacing.xs)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: AppTheme.Spacing.s)],
                          spacing: AppTheme.Spacing.s) {
                    ForEach(cup.tracks, id: \.self) { id in
                        TrackChoiceCard(preview: RaceCups.preview(id), voters: voters(for: .track(id), in: view),
                                        isMine: myVote == .track(id), tint: myTint) {
                            context.send(.choose(.track(id)))
                        }
                    }
                }
            }
        }
    }

    // MARK: Garage

    /// Beside the vote column: my kart, its picture and stat bars pinned at the top while the part rows (one
    /// sideways row per slot) and steering scroll under them. The card runs to 8 above the screen's bottom edge.
    private func garagePanel(pinsSummary: Bool, bottomInset: CGFloat, wrapsChips: Bool) -> some View {
        let build = KartBuild(code: savedBuild) ?? .standard
        return VStack(alignment: .leading, spacing: 0) {
            if pinsSummary {
                KartGarageSummary(build: build, driver: context.player(context.me), showsTitle: true)
                    .padding(AppTheme.Spacing.s)
                Rectangle()
                    .fill(AppTheme.Line.hairline)
                    .frame(height: AppTheme.Stroke.hairline)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    if !pinsSummary {
                        KartGarageSummary(build: build, driver: context.player(context.me), showsTitle: true)
                    }
                    KartGarageOptions(context: context, savedBuild: $savedBuild, wrapsChips: wrapsChips,
                                      edgeInset: AppTheme.Spacing.s)
                }
                .padding(.horizontal, AppTheme.Spacing.s)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, AppTheme.Spacing.s, for: .scrollContent)
            // Room to scroll the last row (the Steering choice, or the karts on the grid under it) fully clear of
            // the fade, and of the home indicator where the card reaches it, with 16 of air under it
            // (852: 24 + (21 - 8) + 16 = 53; 667: 40). Even if the scroll's frame ran on the 8 past the card's
            // bottom edge, the last row would end 53 - 8 = 45 above that edge and the fade start 24 - 8 = 16 above it.
            .contentMargins(.bottom, Self.garageFade + max(0, bottomInset - AppTheme.Spacing.xs) + AppTheme.Spacing.m,
                            for: .scrollContent)
            .ignoresSafeArea(.container, edges: .bottom)
            .mask { Self.bottomFadeMask(Self.garageFade) }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .cardSurface()
        .padding(.vertical, AppTheme.Spacing.xs)
    }

    /// Under the vote list when stacked, and beside it on an iPad when it fits: the whole garage in one card, the
    /// chips wrapped onto rows.
    private var garageCard: some View {
        let build = KartBuild(code: savedBuild) ?? .standard
        return VStack(alignment: .leading, spacing: 0) {
            KartGarageSummary(build: build, driver: context.player(context.me), showsTitle: true)
                .padding(AppTheme.Spacing.s)
            Rectangle()
                .fill(AppTheme.Line.hairline)
                .frame(height: AppTheme.Stroke.hairline)
            KartGarageOptions(context: context, savedBuild: $savedBuild, wrapsChips: true,
                              edgeInset: AppTheme.Spacing.s)
                .padding(AppTheme.Spacing.s)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    // MARK: Helpers

    private func voters(for choice: RaceChoice, in view: Racing.PublicView) -> [PlayerInfo] {
        let ids = (view.votes ?? []).filter { $0.choice == choice }.map(\.player)
        return ids.compactMap { id in context.players.first { $0.id == id } }
    }

    /// The timer's full length: 30 s, or 12 s once anyone has voted.
    private func timerTotal(_ view: Racing.PublicView) -> Double {
        let steps = (view.votes ?? []).isEmpty ? Racing.setupSteps : Racing.setupAfterVoteSteps
        return max(Double(steps) * Racing.dt, view.countdown)
    }

    private var colorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }

    private var myTint: Color {
        Color(buttonPaletteIndex: colorIndex)
    }
}


// MARK: - Cards

/// The small round avatars of everyone who picked a card: up to four, then "+n", so a full table never squeezes
/// the card's title.
private struct VoterStack: View {
    let voters: [PlayerInfo]

    var body: some View {
        HStack(spacing: -6) {
            ForEach(voters.prefix(4)) { player in
                PlayerAvatarView(player: player, size: 24)
            }
            if voters.count > 4 {
                Text("+\(voters.count - 4)")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .padding(.leading, AppTheme.Spacing.xs + 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(voters.isEmpty ? "No votes" : "Voted: " + voters.map(\.name).joined(separator: ", ")))
    }
}

/// The card background: an opaque cream card (raised and outlined in my deep colour when it is my pick).
private struct ChoiceCardStyle: ViewModifier {
    let isMine: Bool
    let tint: Color

    func body(content: Content) -> some View {
        content
            .contentShape(.rect(cornerRadius: AppTheme.Radius.card, style: .continuous))
            .cardSurface(raised: isMine)
            .selectionOutline(isMine ? tint : nil)
            .overlay(alignment: .topTrailing) {
                if isMine {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, tint)
                        .padding(10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(AppTheme.Motion.state, value: isMine)
    }
}

private struct CupChoiceCard: View {
    let cup: RaceCup
    let voters: [PlayerInfo]
    let isMine: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Compact, so two cups always fit on a landscape phone (112 pt tall; see `RaceSetupView`'s budget):
            // saucer, name and blurb on one row with the voters at its end, the four circuits in order below.
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                HStack(spacing: AppTheme.Spacing.s) {
                    SaucerTile(systemImage: cup.symbol, tint: AppTheme.accent, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cup.name)
                            .textRole(.cardTitle)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        Text(cup.blurb)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .lineLimit(2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AppTheme.Spacing.xs)
                    if !voters.isEmpty { VoterStack(voters: voters) }
                }
                // Clear of the check mark in the top-trailing corner when this is my pick.
                .padding(.trailing, isMine ? 28 : 0)
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(Array(cup.tracks.enumerated()), id: \.offset) { index, id in
                        HStack(spacing: AppTheme.Spacing.xxs) {
                            Text("\(index + 1)")
                                .textRole(.badge)
                                .foregroundStyle(AppTheme.Ink.secondary)
                            TrackOutline(preview: RaceCups.preview(id))
                                .frame(height: 40)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    }
                }
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(ChoiceCardStyle(isMine: isMine, tint: tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(cup.name). \(cup.blurb). Tracks: "
                                 + cup.tracks.map { RaceCups.preview($0).name }.joined(separator: ", ")))
        .accessibilityValue(Text(voteSummary))
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }

    private var voteSummary: String {
        voters.isEmpty ? "No votes" : "\(voters.count) \(voters.count == 1 ? "vote" : "votes")"
    }
}

private struct TrackChoiceCard: View {
    let preview: RaceCups.Preview
    let voters: [PlayerInfo]
    let isMine: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                TrackOutline(preview: preview)
                    .frame(height: 64)
                    .frame(maxWidth: .infinity)
                Text(preview.name)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(preview.difficultyLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    Spacer(minLength: 0)
                    VoterStack(voters: voters)
                }
                .frame(minHeight: 24)
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(ChoiceCardStyle(isMine: isMine, tint: tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(preview.name), \(preview.difficultyLabel.lowercased()) track"))
        .accessibilityValue(Text(voters.isEmpty ? "No votes" : "\(voters.count) \(voters.count == 1 ? "vote" : "votes")"))
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }
}

private struct RandomChoiceCard: View {
    let voters: [PlayerInfo]
    let isMine: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "dice.fill", tint: AppTheme.accent, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Surprise me")
                        .textRole(.cardTitle)
                    Text("One race on any track, maybe a brand-new one")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VoterStack(voters: voters)
                    .padding(.trailing, isMine ? 28 : 0)
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(AppTheme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(ChoiceCardStyle(isMine: isMine, tint: tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Surprise me: one race on a random track"))
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }
}

/// A circuit's outline in its own road colour, start line marked: the same look as the race minimap.
struct TrackOutline: View {
    let preview: RaceCups.Preview

    var body: some View {
        Canvas { ctx, size in
            let pts = preview.outline
            guard pts.count >= 3 else { return }
            let side = Double(min(size.width, size.height))
            let pad = 6.0
            let usable = max(1, side - pad * 2)
            let ox = (Double(size.width) - usable) / 2, oy = (Double(size.height) - usable) / 2
            func map(_ p: Vec2) -> CGPoint { CGPoint(x: ox + p.x * usable, y: oy + p.y * usable) }
            let road = Path { p in
                p.addLines(pts.map(map))
                p.closeSubpath()
            }
            // A hairline rim and a chalk edge round the road colour, so it reads on a cream card in either mode.
            ctx.stroke(road, with: .color(AppTheme.Line.hairline), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
            ctx.stroke(road, with: .color(KitchenPalette.chalk.color), style: StrokeStyle(lineWidth: 5.5, lineJoin: .round))
            ctx.stroke(road, with: .color(Color(race: preview.road)), style: StrokeStyle(lineWidth: 3.5, lineJoin: .round))
            let start = map(pts[0])
            let dot = Path(ellipseIn: CGRect(x: start.x - 3.5, y: start.y - 3.5, width: 7, height: 7))
            ctx.fill(dot, with: .color(KitchenPalette.chalk.color))
            ctx.stroke(dot, with: .color(KitchenPalette.rubber.color), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Cup standings

/// Between two cup races, held sideways: what everyone scored and the running totals on the left; the next
/// circuit, a "Swap parts" garage and the "Next race" button on the right. The next race starts when everyone has
/// tapped it, or when the ring runs out.
struct CupStandingsCard: View {
    let context: GameViewContext<Racing>
    let cup: Racing.CupView
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0
    @State private var showGarage = false

    var body: some View {
        let view = context.publicView
        let scores = sortedScores
        let mine = scores.first { $0.id == context.me }
        let solo = context.isSolo
        let info = cup.cup
        let races = info?.tracks.count ?? RaceCups.racesPerCup
        HStack(alignment: .top, spacing: AppTheme.Spacing.l) {
            VStack(spacing: AppTheme.Spacing.s) {
                HStack(spacing: AppTheme.Spacing.s) {
                    SaucerTile(systemImage: info?.symbol ?? "trophy.fill", tint: AppTheme.accent, size: 48)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(info?.name ?? "Cup")
                            .textRole(.displaySmall)
                        Text("Race \(cup.race + 1) of \(races) done")
                            .textRole(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                VStack(spacing: 6) {
                    ForEach(Array(scores.enumerated()), id: \.element.id) { index, score in
                        row(score, rank: index + 1, solo: solo)
                    }
                }
                .animation(.snappy, value: scores.map(\.id))
            }
            .frame(maxWidth: 340)
            VStack(spacing: AppTheme.Spacing.m) {
                CountdownRing(remaining: view.countdown, total: Double(Racing.standingsSteps) * Racing.dt, size: 44,
                              tint: AppTheme.Accent.boxRed)
                if let next = nextTrack {
                    let preview = RaceCups.preview(next)
                    VStack(spacing: 4) {
                        Text("Next up")
                            .textRole(.eyebrow)
                        TrackOutline(preview: preview)
                            .frame(width: 64, height: 64)
                        Text(preview.name)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("\(preview.difficultyLabel) track")
                            .font(.caption)
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Button {
                    showGarage = true
                } label: {
                    HStack(spacing: 6) {
                        KartPreview(build: KartBuild(code: savedBuild) ?? .standard, colorIndex: colorIndex,
                                    look: context.player(context.me)?.displayLook)
                            .frame(width: 40, height: 26)
                        Text("Swap parts")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.capsuleSecondary)
                Button {
                    context.send(.ready)
                } label: {
                    Label(mine?.isReady == true ? "Ready" : "Next race",
                          systemImage: mine?.isReady == true ? "checkmark" : "flag.checkered")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage, fullWidth: true))
                .disabled(mine == nil || mine?.isReady == true)
                .sensoryFeedback(.selection, trigger: mine?.isReady == true)
            }
            .frame(width: 180)
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.l)
        .frame(maxWidth: 600)
        // Standings are content, not chrome: an opaque cream card lifted off the table.
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .sheet(isPresented: $showGarage) {
            NavigationStack {
                ScrollView {
                    KartGarage(context: context, savedBuild: $savedBuild, showsGrid: false)
                        .padding(AppTheme.Spacing.m)
                }
                .navigationTitle("Garage")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showGarage = false }
                    }
                }
            }
            .shellSheetSizing()
        }
    }

    private var colorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }

    /// The circuit of the next race.
    private var nextTrack: RaceTrackID? {
        guard let tracks = cup.cup?.tracks, cup.race + 1 < tracks.count else { return nil }
        return tracks[cup.race + 1]
    }

    /// Most points first (least total time in a time trial), people who left at the bottom.
    private var sortedScores: [Racing.CupScore] {
        let all = cup.scores ?? []
        let solo = context.isSolo
        return all.sorted { a, b in
            if a.hasLeft != b.hasLeft { return !a.hasLeft }
            if solo, let ta = a.time, let tb = b.time, ta != tb { return ta < tb }
            if a.points != b.points { return a.points > b.points }
            return (a.place ?? Int.max) < (b.place ?? Int.max)
        }
    }

    private func row(_ score: Racing.CupScore, rank: Int, solo: Bool) -> some View {
        let player = context.player(score.id)
        let isMe = score.id == context.me
        let name = isMe ? "You" : (player?.name ?? "Player")
        return HStack(spacing: AppTheme.Spacing.xs) {
            Text("\(rank)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 18)
            if let player {
                PlayerAvatarView(player: player, size: 30, isHighlighted: isMe)
                    .opacity(score.hasLeft ? 0.4 : 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.subheadline.weight(isMe ? .bold : .medium))
                    .lineLimit(1)
                if score.hasLeft {
                    Text("Left")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.Ink.secondary)
                } else if let place = score.place {
                    Text("\(RaceFormat.ordinal(place)) last race")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            Spacer(minLength: 4)
            if score.isReady && !score.hasLeft {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.Accent.sage)
                    .symbolEffect(.bounce, value: score.isReady)
                    .accessibilityLabel(Text("Ready"))
            }
            if solo, let time = score.time {
                Text(RaceFormat.time(time))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            } else {
                if let gained = score.gained {
                    Text("+\(gained)")
                        .textRole(.badge)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.Accent.sage.opacity(0.2), in: .capsule)
                }
                Text(RaceFormat.points(score.points))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(minWidth: 52, alignment: .trailing)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
