#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Before the first race, held sideways: on the left everyone picks a cup (four races, points, a podium) or a
/// single race (one circuit, or Random); on the right each player builds their kart in the garage while they wait.
/// Tapping a card is a vote; tap another to change it. Each card shows who voted for it, the timer counts down in
/// the corner, and the race starts as soon as everyone has picked.
struct RaceSetupView: View {
    let context: GameViewContext<Racing>
    /// Which list this phone is showing (each player browses on their own).
    @State private var showCups = true
    /// This phone's kart (see `RaceGarage`).
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0

    var body: some View {
        let view = context.publicView
        let myVote = view.vote(of: context.me)
        GeometryReader { geo in
            // The garage takes a bit under half the width (narrower on a small phone, so the vote list keeps room).
            let garageWidth = min(330, max(300, geo.size.width * 0.46))
            HStack(alignment: .top, spacing: AppTheme.Spacing.m) {
                ScrollView {
                    VStack(spacing: AppTheme.Spacing.m) {
                        header(view)
                        Picker("Race type", selection: $showCups) {
                            Text("Cup").tag(true)
                            Text("Single race").tag(false)
                        }
                        .pickerStyle(.segmented)
                        if showCups {
                            Text("Four races in a row. Points for every finish, most points wins the cup.")
                                .textRole(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: AppTheme.Spacing.s)],
                                      spacing: AppTheme.Spacing.s) {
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
                    .padding(.bottom, AppTheme.Spacing.l)
                }
                .scrollIndicators(.hidden)
                .safeAreaInset(edge: .bottom) { waitingBar(view, myVote: myVote) }

                ScrollView {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                        Label("Garage", systemImage: "wrench.and.screwdriver.fill")
                            .textRole(.cardTitle)
                        KartGarage(context: context, savedBuild: $savedBuild)
                    }
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(AppTheme.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface()
                    .padding(.vertical, AppTheme.Spacing.xs)
                }
                .scrollIndicators(.hidden)
                .frame(width: garageWidth)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .fontDesign(.rounded)
        .background(AppTheme.Surface.base.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: myVote)
        .onAppear {
            // Open on the list that holds my vote (a screen rebuilt mid-vote).
            if let myVote { showCups = myVote.isCup }
        }
    }

    // MARK: Pieces

    private func header(_ view: Racing.PublicView) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
                Text(context.isSolo ? "Pick your race" : "Vote for a race")
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                CountdownRing(remaining: view.countdown, total: timerTotal(view), size: 44, tint: myTint)
            }
            // Clear of the Leave capsule in the top-leading corner; the line under it has the full width.
            .padding(.leading, GameChrome.landscapeCorner.width)
            .frame(minHeight: GameChrome.landscapeCorner.height)
            Text(context.isSolo ? "Tap a cup or a track to start" : "Most votes wins. Tap again to change your mind.")
                .textRole(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, AppTheme.Spacing.xs)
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

    /// Who we are still waiting for (people only), above the home indicator.
    private func waitingBar(_ view: Racing.PublicView, myVote: RaceChoice?) -> some View {
        let here = Set(view.cars.map(\.id))
        let waiting = context.players.filter { here.contains($0.id) && !$0.isBot && view.vote(of: $0.id) == nil }
        return HStack(spacing: AppTheme.Spacing.xs) {
            if myVote == nil {
                Image(systemName: "hand.tap.fill")
                Text("Tap a cup or a track")
                    .font(.subheadline.weight(.semibold))
            } else if waiting.isEmpty {
                Image(systemName: "flag.checkered")
                Text("Starting…")
                    .font(.subheadline.weight(.semibold))
            } else {
                Text("Waiting for")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: -6) {
                    ForEach(waiting.prefix(5)) { player in
                        PlayerAvatarView(player: player, size: 26)
                    }
                }
                Text(waiting.count == 1 ? waiting[0].name : "\(waiting.count) players")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .hudGlass()
        .padding(.bottom, AppTheme.Spacing.xs)
        .accessibilityElement(children: .combine)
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

    private var myTint: Color {
        Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }
}

// MARK: - Cards

/// The small round avatars of everyone who picked a card.
private struct VoterStack: View {
    let voters: [PlayerInfo]

    var body: some View {
        HStack(spacing: -6) {
            ForEach(voters) { player in
                PlayerAvatarView(player: player, size: 24)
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
            VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                HStack(spacing: AppTheme.Spacing.s) {
                    SaucerTile(systemImage: cup.symbol, tint: AppTheme.accent, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cup.name)
                            .textRole(.cardTitle)
                        Text(cup.blurb)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 28)
                }
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(Array(cup.tracks.enumerated()), id: \.offset) { index, id in
                        let preview = RaceCups.preview(id)
                        VStack(spacing: 2) {
                            TrackOutline(preview: preview)
                                .frame(height: 52)
                            Text("\(index + 1)")
                                .textRole(.badge)
                                .foregroundStyle(AppTheme.Ink.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    }
                }
                if !voters.isEmpty { VoterStack(voters: voters) }
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(AppTheme.Spacing.m)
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
                    .frame(height: 76)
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
