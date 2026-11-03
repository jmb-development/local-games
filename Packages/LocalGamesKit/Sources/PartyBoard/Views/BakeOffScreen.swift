#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bake-off: a sealed crumb auction for a Golden Spoon (two at the Grand Bake-off). Pick a bid with the
/// big − / + buttons or the slider, seal it, and watch who else has bid. Results reveal every bid.
struct BakeOffScreen: View {
    let context: GameViewContext<PartyBoard>
    @State private var bid = 0
    @State private var sealed = 0

    var body: some View {
        let view = context.publicView
        let bake = view.bake
        ScrollView {
            VStack(spacing: 18) {
                header(bake)
                if let result = bake?.result {
                    BakeResults(result: result, players: context.players, me: context.me)
                } else if let mine = context.privateView.myBid {
                    VStack(spacing: 6) {
                        Image(systemName: "envelope.badge.fill")
                            .font(.system(size: 44, weight: .bold))
                            .symbolEffect(.bounce, value: sealed)
                        Text("Your sealed bid: \(mine) crumbs")
                            .font(.title3.weight(.heavy))
                        Text("Waiting for the others…")
                            .foregroundStyle(.secondary)
                    }
                    .fontDesign(.rounded)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
                } else if view.seat(context.me) != nil {
                    bidPicker(max: context.privateView.crumbs)
                }
                biddersRow(view)
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.success, trigger: sealed)
    }

    private func header(_ bake: PartyBoard.BakePanel?) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<(bake?.stake ?? 1), id: \.self) { _ in SpoonIcon(size: 56) }
            }
            Text(bake?.isGrand == true ? "Grand Bake-off" : "Bake-off")
                .font(.system(size: 36, weight: .black))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(bake?.isGrand == true
                 ? "Two Golden Spoons! Highest secret bid wins. Only the winner pays."
                 : "One Golden Spoon. Highest secret bid wins. Only the winner pays.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .fontDesign(.rounded)
    }

    private func bidPicker(max: Int) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                stepButton("minus", enabled: bid > 0) { bid = Swift.max(0, bid - 1) }
                VStack(spacing: 0) {
                    Text("\(bid)")
                        .font(.system(size: 56, weight: .black))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("of your \(max) crumbs")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 120)
                stepButton("plus", enabled: bid < max) { bid = Swift.min(max, bid + 1) }
            }
            if max > 0 {
                Slider(value: Binding(get: { Double(bid) }, set: { bid = Int($0.rounded()) }),
                       in: 0...Double(max), step: 1)
                    .tint(PartyColors.gold)
            }
            Button {
                sealed += 1
                context.send(.bid(Swift.min(bid, max)))
            } label: {
                Label(bid == 0 ? "Pass (bid 0)" : "Seal my bid", systemImage: "envelope.fill")
                    .font(.title3.weight(.heavy))
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.glassProminent)
            .tint(Color(paletteIndex: 7))
        }
        .fontDesign(.rounded)
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .onAppear { bid = Swift.min(bid, max) }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title.weight(.heavy))
                .frame(width: 60, height: 60)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(!enabled)
        .accessibilityLabel(Text(symbol == "plus" ? "Bid one more crumb" : "Bid one crumb less"))
    }

    private func biddersRow(_ view: PartyBoard.PublicView) -> some View {
        HStack(spacing: 12) {
            ForEach(view.seats) { seat in
                let done = view.bake?.bidders.contains(seat.id) ?? false
                VStack(spacing: 4) {
                    PlayerAvatarView(player: partyPlayer(seat.id, in: context.players), size: 40)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: done ? "checkmark.circle.fill" : "hourglass.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white, done ? Color(paletteIndex: 2) : Color.gray)
                                .offset(x: 4, y: 4)
                        }
                    Text("\(seat.crumbs)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(partyPlayer(seat.id, in: context.players).name), \(done ? "has bid" : "thinking"), \(seat.crumbs) crumbs"))
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .capsule)
    }
}

/// Every bid revealed, highest first, the winner crowned.
struct BakeResults: View {
    let result: PartyBoard.BakeResult
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        VStack(spacing: 10) {
            if let w = result.winner {
                let player = partyPlayer(w, in: players)
                VStack(spacing: 6) {
                    PlayerAvatarView(player: player, size: 84, isHighlighted: true)
                    Text(w == me ? "You win the bake-off!" : "\(player.name) wins the bake-off!")
                        .font(.title2.weight(.black))
                        .multilineTextAlignment(.center)
                }
            } else {
                Text("Nobody bid: the spoon stays in the drawer")
                    .font(.title3.weight(.heavy))
                    .multilineTextAlignment(.center)
            }
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 6) {
                    ForEach(result.bids.sorted { $0.bid > $1.bid }) { line in
                        let player = partyPlayer(line.player, in: players)
                        HStack(spacing: 10) {
                            PlayerAvatarView(player: player, size: 32)
                            Text(line.player == me ? "You" : player.name).font(.headline)
                            Spacer()
                            if line.player == result.winner {
                                ForEach(0..<result.stake, id: \.self) { _ in SpoonIcon(size: 20) }
                            }
                            Text("\(line.bid)")
                                .font(.title3.weight(.heavy))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(line.player == result.winner ? Glass.regular.tint(PartyColors.gold.opacity(0.5)) : Glass.regular,
                                     in: .capsule)
                    }
                }
            }
        }
        .fontDesign(.rounded)
    }
}

/// The end: three awards revealed one by one, then the final table.
struct AwardsScreen: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    @State private var revealed = 0

    var body: some View {
        let awards = view.awards ?? []
        ScrollView {
            VStack(spacing: 14) {
                Text("Awards")
                    .font(.system(size: 40, weight: .black))
                Text("Each award is worth one Golden Spoon")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                ForEach(Array(awards.enumerated()), id: \.element.id) { index, award in
                    if index < revealed {
                        AwardCard(award: award, players: players, me: me)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                if revealed >= awards.count {
                    FinalTable(seats: view.seats, players: players, me: me)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .fontDesign(.rounded)
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .overlay {
            if revealed >= awards.count { ConfettiView(count: 120, seed: 11).ignoresSafeArea().allowsHitTesting(false) }
        }
        .task {
            for i in 0...awards.count {
                try? await Task.sleep(for: .milliseconds(i == 0 ? 400 : 1500))
                withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { revealed = i + 1 }
            }
        }
    }
}

struct AwardCard: View {
    let award: PartyBoard.AwardLine
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: award.kind.symbol)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(PartyColors.gold)
                .frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(award.kind.title).font(.title3.weight(.heavy))
                Text(award.kind.blurb).font(.subheadline).foregroundStyle(.secondary)
                if award.winners.isEmpty {
                    Text("Nobody this time").font(.subheadline.weight(.semibold))
                } else {
                    Text(award.winners.map { $0 == me ? "You" : partyPlayer($0, in: players).name }
                        .joined(separator: " & ") + " (\(award.value))")
                        .font(.subheadline.weight(.bold))
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: -10) {
                ForEach(award.winners, id: \.self) { w in
                    PlayerAvatarView(player: partyPlayer(w, in: players), size: 40)
                }
            }
        }
        .padding(14)
        .glassEffect(.regular.tint(PartyColors.gold.opacity(0.25)), in: .rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .combine)
    }
}

/// Spoons, then crumbs: the order the game ends in.
struct FinalTable: View {
    let seats: [PartyBoard.SeatView]
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let sorted = seats.sorted { $0.spoons == $1.spoons ? $0.crumbs > $1.crumbs : $0.spoons > $1.spoons }
        let ranks = Self.ranks(sorted)
        VStack(spacing: 8) {
            ForEach(Array(sorted.enumerated()), id: \.element.id) { index, seat in
                let player = partyPlayer(seat.id, in: players)
                let rank = ranks[index]
                HStack(spacing: 10) {
                    Group {
                        if let medal = StandingsFormatter.medal(forRank: rank) {
                            MedalView(medal, size: 26)
                        } else {
                            Text(StandingsFormatter.ordinal(rank)).font(.headline.weight(.heavy))
                        }
                    }
                    .frame(width: 34)
                    PlayerAvatarView(player: player, size: 38, isHighlighted: rank == 1)
                    Text(seat.id == me ? "You" : player.name).font(.headline)
                    Spacer()
                    ScorePair(spoons: seat.spoons, crumbs: seat.crumbs)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
            }
        }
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
#endif
