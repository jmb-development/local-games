#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Before the first race, held sideways: on the left "what are we racing" (everyone votes for a cup of four races,
/// or a single race on one circuit or Random), on the right "my kart" (each player builds theirs in the garage while
/// they wait). Tapping a card is a vote; tap another to change it. Each card shows who voted for it, the header shows
/// the countdown and what we are waiting for, and the race starts as soon as everyone has picked.
///
/// Layout budget (landscape, points). Safe area: 852 x 393 phone, 59 each side and 21 at the bottom, so 734 x 372;
/// 667 x 375 phone, no insets, so 667 x 375. Both columns are inset by `m` (16) at the sides and `xs` (8) at the
/// bottom, with `l` (20) between them.
/// - Widths. 852: 734 - 32 = 702 inside; garage 702 x 0.44 = 309; vote column 702 - 309 - 20 = 373.
///   667: 667 - 32 = 635 inside; garage max(290, 279) = 290; vote column 635 - 290 - 20 = 325.
///   Header row: Leave/menu corner 92 from the safe edge, so the title starts 92 - 16 = 76 into the column; the ring
///   sits in a 48 x 48 frame at the trailing end, so the title and status line get 373 - 76 - 48 - 16 = 233 (852)
///   and 325 - 76 - 48 - 16 = 185 (667). "Vote for a race" in title3 serif is about 150, the status line about 165.
///   The ring is 40 across; its 4.4 pt stroke and the 1.06 urgent pulse reach 23.6 from the centre, inside the
///   24 half-width of its frame, and the header is outside the scroll view, so nothing clips it.
///   Cup card track row: 325 - 24 padding - 3 x 8 gaps = 277, so four 69 pt cells of "n" + a 40 pt outline.
///   Garage: 290 - 24 padding = 266 inside; kart picture up to 112 + 12 + stat bars 142 (16 + 6 + 44 + 6 + 70) = 266.
/// - Heights, vote column. Header 48 (row with the corner chrome) + 8 + 36 (mode switch) = 92, then 8. The list gets
///   372 - 8 - 100 = 264 (852) and 375 - 8 - 100 = 267 (667). Cups: 4 margin + 18 caption + 8 + 112 card + 8 + 112
///   card = 262, so two whole cups always show (the third peeks on taller phones), and the list scrolls for more.
///   Card: 12 + 40 (40 pt saucer beside title and blurb) + 8 + 40 (track outlines) + 12 = 112.
/// - Heights, garage. Card from 8 to the bottom inset: 364 - 8 = 356 (852), 367 - 8 = 359 (667). Pinned top:
///   12 + 82 (title 22 + 4 + kart picture 56, beside the 64 tall stat bars) + 12 + 1 hairline = 107, leaving 249 /
///   252 for the options. Options: 12 margin + 3 slots x 64 (16 caption + 4 + 44 chip row) + 2 x 12 = 228, so Body,
///   Wheels and Topping always show (the last chip ends at 224, where the 24 pt bottom fade starts at 225 on the
///   852 phone) and the Steering heading rises out of the fade below them, which says the panel scrolls.
/// - Larger Dynamic Type: at accessibility sizes the header and the kart summary move into their scroll views, so
///   nothing is pinned that could fill a column; below that every text can wrap and each column scrolls.
struct RaceSetupView: View {
    let context: GameViewContext<Racing>
    /// Which list this phone is showing (each player browses on their own).
    @State private var showCups = true
    /// This phone's kart (see `RaceGarage`).
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The faded strip at the bottom of a scrolling panel, telling the player there is more below.
    private static let bottomFade: CGFloat = 24

    var body: some View {
        let view = context.publicView
        let myVote = view.vote(of: context.me)
        // At accessibility sizes nothing stays pinned: the header and the kart summary scroll with the rest.
        let pins = !dynamicTypeSize.isAccessibilitySize
        GeometryReader { geo in
            // The garage takes a bit under half the width (290 on a small phone, so the vote list keeps 325).
            let garageWidth = min(320, max(290, geo.size.width * 0.44))
            HStack(alignment: .top, spacing: AppTheme.Spacing.l) {
                VStack(spacing: AppTheme.Spacing.xs) {
                    if pins { header(view, myVote: myVote) }
                    ScrollView {
                        VStack(spacing: AppTheme.Spacing.xs) {
                            if !pins { header(view, myVote: myVote) }
                            choices(view, myVote: myVote)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    // The scroll view reaches 8 pt past the column on each side, so the cards' shadows and my
                    // pick's 2 pt outline are never cut by its edge; the cards still line up with the header.
                    .contentMargins(.horizontal, AppTheme.Spacing.xs, for: .scrollContent)
                    .contentMargins(.vertical, AppTheme.Spacing.xxs, for: .scrollContent)
                    .padding(.horizontal, -AppTheme.Spacing.xs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                garage(pinsSummary: pins)
                    .frame(width: garageWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.bottom, AppTheme.Spacing.xs)
        .fontDesign(.rounded)
        .background(AppTheme.Surface.base.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: myVote)
        .onAppear {
            // Open on the list that holds my vote (a screen rebuilt mid-vote).
            if let myVote { showCups = myVote.isCup }
        }
    }

    // MARK: Vote column

    /// Title, status line and countdown ring in one row beside the Leave and menu circles, the mode switch under it.
    private func header(_ view: Racing.PublicView, myVote: RaceChoice?) -> some View {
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
                CountdownRing(remaining: view.countdown, total: timerTotal(view), size: 40, tint: myTint)
                    .frame(width: 48, height: 48)
            }
            // Clear of the Leave and menu circles in the top-leading corner (measured from the safe area's edge,
            // and this column already starts `m` in from it).
            .padding(.leading, GameChrome.landscapeCorner.width - AppTheme.Spacing.m)
            .frame(minHeight: GameChrome.landscapeCorner.height)
            Picker("Race type", selection: $showCups) {
                Text("Cup").tag(true)
                Text("Single race").tag(false)
            }
            .pickerStyle(.segmented)
        }
    }

    /// One line under the title: what to do, who we are waiting for (people only), or that the race is starting.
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

    // MARK: Garage column

    /// My kart: the picture and stat bars stay put at the top while the part rows and steering scroll under them.
    private func garage(pinsSummary: Bool) -> some View {
        let build = KartBuild(code: savedBuild) ?? .standard
        return VStack(alignment: .leading, spacing: 0) {
            if pinsSummary {
                KartGarageSummary(build: build, colorIndex: colorIndex, showsTitle: true)
                    .padding(AppTheme.Spacing.s)
                Rectangle()
                    .fill(AppTheme.Line.hairline)
                    .frame(height: AppTheme.Stroke.hairline)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    if !pinsSummary {
                        KartGarageSummary(build: build, colorIndex: colorIndex, showsTitle: true)
                    }
                    KartGarageOptions(context: context, savedBuild: $savedBuild, edgeInset: AppTheme.Spacing.s)
                }
                .padding(.horizontal, AppTheme.Spacing.s)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, AppTheme.Spacing.s, for: .scrollContent)
            // Room to scroll the last row clear of the fade.
            .contentMargins(.bottom, Self.bottomFade, for: .scrollContent)
            .mask {
                VStack(spacing: 0) {
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.bottomFade)
                }
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .cardSurface()
        .padding(.top, AppTheme.Spacing.xs)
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
                              tint: AppTheme.Accent.terracotta)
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
                        KartPreview(build: KartBuild(code: savedBuild) ?? .standard, colorIndex: colorIndex)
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
            .presentationDetents([.large])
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
