#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bake-off: a sealed crumb auction for a Golden Spoon (two at the Grand Bake-off). Pick a bid with the
/// − / + buttons, the quick chips or the slider, seal it, and watch who else has bid. Results reveal every bid.
///
/// Warm Kitchen, like the minigame results: solid cream crockery cards (no glass: this is content, not floating
/// chrome), a serif line only for the moment itself (the stake, then the winner), heavy rounded numerals for the
/// bid, opaque capsule buttons, and rows set down last place first with the winner last.
struct BakeOffScreen: View {
    let context: GameViewContext<PartyBoard>
    @State private var bid = 0
    @State private var sealed = 0

    var body: some View {
        let view = context.publicView
        let bake = view.bake
        ScrollView {
            VStack(spacing: AppTheme.Spacing.m) {
                if let result = bake?.result {
                    BakeResults(result: result, players: context.players, me: context.me)
                } else {
                    BakeHeader(bake: bake)
                    if let mine = context.privateView.myBid {
                        SealedBidCard(bid: mine, trigger: sealed)
                    } else if view.seat(context.me) != nil {
                        bidPicker(max: context.privateView.crumbs)
                    }
                    BiddersCard(view: view, players: context.players, me: context.me)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.s)
            // On an iPad the cards keep to a sheet's width instead of stretching across the screen (no change on
            // a phone).
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.impact(weight: .light), trigger: sealed)
    }

    // MARK: Bid picker

    private func bidPicker(max: Int) -> some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Text("Your secret bid").textRole(.eyebrow)
            HStack(spacing: AppTheme.Spacing.m) {
                stepButton("minus", enabled: bid > 0) { bid = Swift.max(0, bid - 1) }
                VStack(spacing: 0) {
                    Text("\(bid)")
                        .font(.system(size: 56, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(bid)))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(max == 1 ? "of your 1 crumb" : "of your \(max) crumbs")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
                .frame(minWidth: 120)
                .animation(AppTheme.Motion.state, value: bid)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Bid \(bid) of \(max) crumbs"))
                stepButton("plus", enabled: bid < max) { bid = Swift.min(max, bid + 1) }
            }
            if max > 0 {
                Slider(value: Binding(get: { Double(bid) }, set: { bid = Int($0.rounded()) }),
                       in: 0...Double(max), step: 1)
                    .tint(AppTheme.Accent.terracotta)
                    .accessibilityLabel(Text("Bid"))
                HStack(spacing: AppTheme.Spacing.xs) {
                    quickChip("None", value: 0)
                    quickChip("Half", value: max / 2)
                    quickChip("All \(max)", value: max)
                }
            }
            Button {
                sealed += 1
                context.send(.bid(Swift.min(bid, max)))
            } label: {
                Label(bid == 0 ? "Pass (bid 0)" : "Seal my bid", systemImage: "envelope.fill")
                    .font(.title3.weight(.bold))
                    .frame(minHeight: 48)
            }
            .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.terracotta, label: AppTheme.Label.onTerracotta,
                                         fullWidth: true))
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: AppTheme.Radius.card)
        .onAppear { bid = Swift.min(bid, max) }
    }

    /// A round step button on solid crockery, ink symbol; an oat well when it can't go further.
    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .foregroundStyle(enabled ? AppTheme.Ink.primary : AppTheme.Ink.tertiary)
                .frame(width: 56, height: 56)
                .hudSolid(in: Circle(), tint: enabled ? nil : AppTheme.Surface.oat)
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .accessibilityLabel(Text(symbol == "plus" ? "Bid one more crumb" : "Bid one crumb less"))
    }

    /// One-tap bids: none, half, everything.
    private func quickChip(_ title: String, value: Int) -> some View {
        let isOn = bid == value
        return Button {
            bid = value
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(isOn ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(isOn ? AppTheme.Accent.terracotta : AppTheme.Surface.oat, in: .capsule)
                .contentShape(.capsule)
                .frame(minHeight: 44)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .animation(AppTheme.Motion.state, value: isOn)
    }
}

/// The stake: the spoons on a cream saucer, the serif line and the rule in one plain sentence.
private struct BakeHeader: View {
    let bake: PartyBoard.BakePanel?

    var body: some View {
        let stake = bake?.stake ?? 1
        let grand = bake?.isGrand == true
        VStack(spacing: AppTheme.Spacing.xs) {
            Text(grand ? "Grand bake-off" : "Bake-off").textRole(.eyebrow)
            HStack(spacing: -8) {
                ForEach(0..<stake, id: \.self) { _ in
                    SpoonIcon(size: 46)
                        .frame(width: 64, height: 64)
                        .background(AppTheme.Surface.card, in: .circle)
                        .glazeFinish(Circle())
                        .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                        .elevation(.contact)
                }
            }
            .padding(.vertical, AppTheme.Spacing.xxs)
            Text(stake == 1 ? "One Golden Spoon" : "\(stake == 2 ? "Two" : "\(stake)") Golden Spoons")
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
            Text("The highest secret bid wins. Only the winner pays.")
                .textRole(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// My bid is in: the sealed envelope and the amount, while the others decide.
private struct SealedBidCard: View {
    let bid: Int
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.m) {
            SaucerTile(systemImage: "envelope.fill", tint: AppTheme.Accent.terracotta, size: 64)
                .symbolEffect(.bounce, value: trigger)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your sealed bid").textRole(.eyebrow)
                Text(bid == 1 ? "1 crumb" : "\(bid) crumbs")
                    .textRole(.hudNumeral)
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("Waiting for the others")
                    .textRole(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: AppTheme.Radius.card)
        .transition(.scale(scale: reduceMotion ? 1 : 0.94).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

/// Everyone at the table: who has sealed a bid (sage check) and who is still deciding, and their crumbs.
private struct BiddersCard: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bidders = view.bake?.bidders ?? []
        VStack(spacing: AppTheme.Spacing.xs) {
            Text("\(bidders.count) of \(view.seats.count) have bid").textRole(.eyebrow)
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                ForEach(view.seats) { seat in
                    let done = bidders.contains(seat.id)
                    let player = partyPlayer(seat.id, in: players)
                    VStack(spacing: 4) {
                        PlayerAvatarView(player: player, size: 40)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 40)
                            .opacity(done ? 1 : 0.7)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: done ? "checkmark.circle.fill" : "ellipsis.circle.fill")
                                    .font(.system(size: 17, weight: .bold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, done ? AppTheme.Accent.sage : AppTheme.Ink.tertiary)
                                    .symbolEffect(.pulse, options: .repeating, isActive: !done && !reduceMotion)
                                    .contentTransition(.symbolEffect(.replace))
                                    .offset(x: 5, y: -4)
                            }
                        Text(seat.id == me ? "You" : player.name)
                            .font(.caption.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .lineLimit(1)
                        HStack(spacing: 2) {
                            Image(systemName: "circle.grid.2x2.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(PartyColors.crumb)
                            Text("\(seat.crumbs)")
                                .font(.caption.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.Ink.secondary)
                        }
                    }
                    .frame(maxWidth: 72)
                    .animation(AppTheme.Motion.state, value: done)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(seat.id == me ? "You" : player.name), \(done ? "has bid" : "still deciding"), \(seat.crumbs) crumbs"))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile)
    }
}

/// Every bid revealed, highest first: the winner's serif line on a cream card with a butter edge, then the bids
/// set down from the lowest up, the winner's last.
struct BakeResults: View {
    let result: PartyBoard.BakeResult
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let bids = result.bids.sorted { $0.bid > $1.bid }
        VStack(spacing: AppTheme.Spacing.xs) {
            winnerCard
                .padding(.bottom, AppTheme.Spacing.xs)
            ForEach(Array(bids.enumerated()), id: \.element.id) { index, line in
                BidRow(line: line, player: partyPlayer(line.player, in: players), isMe: line.player == me,
                       isWinner: line.player == result.winner, stake: result.stake,
                       delay: 0.25 + Double(bids.count - 1 - index) * 0.15)
            }
        }
    }

    @ViewBuilder private var winnerCard: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Text("Bake-off result").textRole(.eyebrow)
            if let w = result.winner {
                let player = partyPlayer(w, in: players)
                PlayerAvatarView(player: player, size: 76, isHighlighted: true)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 76)
                Text(w == me ? "You win the bake-off" : "\(player.name) wins the bake-off")
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 4) {
                    ForEach(0..<result.stake, id: \.self) { _ in SpoonIcon(size: 22) }
                    Text(result.stake == 1 ? "1 Golden Spoon" : "\(result.stake) Golden Spoons")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            } else {
                SaucerTile(systemImage: "envelope.open.fill", tint: AppTheme.Ink.secondary, size: 64)
                Text("Nobody bid")
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("No spoon this time.")
                    .textRole(.secondary)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: AppTheme.Radius.card, raised: true, elevation: .lifted)
        .overlay(alignment: .top) {
            if result.winner != nil {
                Capsule().fill(AppTheme.Accent.butter).frame(width: 56, height: 4).padding(.top, 6)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One revealed bid on a cream tile.
private struct BidRow: View {
    let line: PartyBoard.BidLine
    let player: PlayerInfo
    let isMe: Bool
    let isWinner: Bool
    let stake: Int
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            PlayerAvatarView(player: player, size: 36)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 36)
            Text(isMe ? "You" : player.name)
                .textRole(.cardTitle)
                .lineLimit(1)
            Spacer(minLength: 4)
            if isWinner {
                HStack(spacing: -4) {
                    ForEach(0..<stake, id: \.self) { _ in SpoonIcon(size: 20) }
                }
            }
            HStack(spacing: 3) {
                Text("\(line.bid)").font(.title3.weight(.heavy)).fontDesign(.rounded).monospacedDigit()
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PartyColors.crumb)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .partyRow(isWinner: isWinner, outline: isMe ? Color(buttonPaletteIndex: player.colorIndex) : nil)
        .setDownOnAppear(delay: delay, shown: $shown, reduceMotion: reduceMotion)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(isMe ? "You" : player.name) bid \(line.bid) crumbs\(isWinner ? ", winner" : "")"))
    }
}

// MARK: - Awards

/// The end: three awards revealed one by one on cream cards, then the winner's serif line and the final table,
/// set down last place first. A small paper-cut celebration once everything is out.
struct AwardsScreen: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    @State private var revealed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let awards = view.awards ?? []
        let allOut = revealed > awards.count
        ScrollView {
            VStack(spacing: AppTheme.Spacing.xs) {
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text("Awards")
                        .textRole(.displayLarge)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text("Each award is worth one Golden Spoon")
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.bottom, AppTheme.Spacing.xs)
                ForEach(Array(awards.enumerated()), id: \.element.id) { index, award in
                    if index < revealed {
                        AwardCard(award: award, players: players, me: me)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.offset(y: 12).combined(with: .opacity)
                                            .combined(with: .scale(scale: 0.96)))
                    }
                }
                if allOut {
                    FinalTable(seats: view.seats, players: players, me: me)
                        .padding(.top, AppTheme.Spacing.s)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.s)
            // On an iPad the award cards and final table keep to a sheet's width (no change on a phone).
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
        }
        .scrollIndicators(.hidden)
        .overlay {
            if allOut && !reduceMotion {
                ConfettiView(count: 24, seed: 11).ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .task {
            // One award at a time, then the final table (index == awards.count).
            for i in 0...awards.count {
                try? await Task.sleep(for: .milliseconds(i == 0 ? 400 : 1400))
                guard !Task.isCancelled else { return }
                withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)) {
                    revealed = i + 1
                }
            }
        }
    }
}

/// One award: its symbol on a saucer, the name and what it was for, who took it (with how many) and their
/// characters. A butter edge marks it as a prize; my own award gets my colour's outline.
struct AwardCard: View {
    let award: PartyBoard.AwardLine
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let mine = award.winners.contains(me)
        let tint = mine ? player(me).map { Color(buttonPaletteIndex: $0.colorIndex) } : nil
        HStack(spacing: AppTheme.Spacing.s) {
            SaucerTile(systemImage: award.kind.symbol, tint: AppTheme.Accent.terracotta, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(award.kind.title)
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                Text(award.kind.blurb)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if award.winners.isEmpty {
                    Text("Nobody this time")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                } else {
                    Text(award.winners.map { $0 == me ? "You" : partyPlayer($0, in: players).name }
                        .joined(separator: " and ") + " · \(award.value)")
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Ink.primary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: -10) {
                ForEach(award.winners, id: \.self) { w in
                    let p = partyPlayer(w, in: players)
                    PlayerAvatarView(player: p, size: 40)
                        .playerMark(colorIndex: p.colorIndex, avatarSize: 40)
                }
            }
            if !award.winners.isEmpty {
                SpoonIcon(size: 22)
                    .accessibilityHidden(true)
            }
        }
        .partyRow(isWinner: !award.winners.isEmpty, outline: tint, radius: AppTheme.Radius.card)
        .accessibilityElement(children: .combine)
    }

    private func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }
}

/// Spoons, then crumbs: the order the game ends in. The winner's serif line on top, then the rows set down from
/// last place up, the winner's last.
struct FinalTable: View {
    let seats: [PartyBoard.SeatView]
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let sorted = seats.sorted { $0.spoons == $1.spoons ? $0.crumbs > $1.crumbs : $0.spoons > $1.spoons }
        let ranks = Self.ranks(sorted)
        VStack(spacing: AppTheme.Spacing.xs) {
            winnerLine(sorted: sorted, ranks: ranks)
            ForEach(Array(sorted.enumerated()), id: \.element.id) { index, seat in
                FinalRow(seat: seat, player: partyPlayer(seat.id, in: players), rank: ranks[index],
                         isMe: seat.id == me, delay: 0.2 + Double(sorted.count - 1 - index) * 0.15)
            }
        }
    }

    private func winnerLine(sorted: [PartyBoard.SeatView], ranks: [Int]) -> some View {
        let top = zip(sorted, ranks).filter { $0.1 == 1 }.map { $0.0.id }
        let line: String
        if top.count == 1, let w = top.first {
            line = w == me ? "You win Placemat Party" : "\(partyPlayer(w, in: players).name) wins Placemat Party"
        } else {
            line = "It's a tie"
        }
        return VStack(spacing: AppTheme.Spacing.xxs) {
            Text("Final table").textRole(.eyebrow)
            Text(line)
                .textRole(.displaySmall)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, AppTheme.Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    /// Shared ranks (equal spoons and crumbs tie), like the game-over standings.
    static func ranks(_ sorted: [PartyBoard.SeatView]) -> [Int] {
        var out: [Int] = []
        for (i, seat) in sorted.enumerated() {
            if i > 0, sorted[i - 1].spoons == seat.spoons, sorted[i - 1].crumbs == seat.crumbs {
                out.append(out[i - 1])
            } else {
                out.append(i + 1)
            }
        }
        return out
    }
}

private struct FinalRow: View {
    let seat: PartyBoard.SeatView
    let player: PlayerInfo
    let rank: Int
    let isMe: Bool
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Group {
                if let medal = StandingsFormatter.medal(forRank: rank) {
                    MedalView(medal, size: 26)
                } else {
                    Text(StandingsFormatter.ordinal(rank))
                        .font(.headline.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            .frame(width: 34)
            PlayerAvatarView(player: player, size: 40, isHighlighted: rank == 1)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 40)
            Text(isMe ? "You" : player.name)
                .textRole(.cardTitle)
                .lineLimit(1)
            Spacer(minLength: 4)
            ScorePair(spoons: seat.spoons, crumbs: seat.crumbs)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .partyRow(isWinner: rank == 1, outline: isMe ? Color(buttonPaletteIndex: player.colorIndex) : nil)
        .setDownOnAppear(delay: delay, shown: $shown, reduceMotion: reduceMotion)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared row look

private extension View {
    /// A cream crockery row (the minigame results' look): raised with a butter edge for a winner, my colour's
    /// outline on my own row.
    func partyRow(isWinner: Bool, outline: Color?, radius: CGFloat = AppTheme.Radius.tile) -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .cardSurface(radius: radius, raised: isWinner)
            .overlay(alignment: .leading) {
                if isWinner {
                    Capsule().fill(AppTheme.Accent.butter).frame(width: 4).padding(.vertical, 10).padding(.leading, 4)
                }
            }
            .selectionOutline(outline, radius: radius)
    }

    /// Rises 12 pt and fades in after `delay` with the `setDown` spring (a cross-fade under Reduce Motion).
    func setDownOnAppear(delay: Double, shown: Binding<Bool>, reduceMotion: Bool) -> some View {
        self
            .opacity(shown.wrappedValue ? 1 : 0)
            .offset(y: shown.wrappedValue || reduceMotion ? 0 : 12)
            .onAppear {
                withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(delay)) {
                    shown.wrappedValue = true
                }
            }
    }
}
#endif
