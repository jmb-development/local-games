#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// What floats over the table between fights: the countdown, the round result with the scoreboard, the perk pick
/// (three big cards for me, the scoreboard while the others choose) and the match-over card.
struct DuelOverlay: View {
    let context: GameViewContext<PerkDuel>

    var body: some View {
        let view = context.publicView
        Group {
            switch view.phase {
            case .countdown:
                CountdownBadge(view: view)
                    .transition(.scale.combined(with: .opacity))
            case .combat:
                EmptyView()
            case .roundOver:
                OverlayCard {
                    RoundResultHeader(view: view, me: context.me, players: context.players,
                                      name: { context.name($0) })
                    Scoreboard(view: view, me: context.me, players: context.players)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            case .picking:
                if !context.privateView.offer.isEmpty {
                    PerkPickPanel(offer: context.privateView.offer, view: view, me: context.me,
                                  tint: Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)) { perk in
                        context.send(.pick(perk))
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    OverlayCard {
                        HStack {
                            Label("Perk time", systemImage: "sparkles")
                                .font(.title3.weight(.heavy))
                                .fontDesign(.rounded)
                            Spacer()
                            CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                                          size: 40)
                        }
                        Scoreboard(view: view, me: context.me, players: context.players)
                    }
                    .transition(.opacity)
                }
            case .matchOver, .finished:
                MatchOverCard(view: view, me: context.me, players: context.players)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: context.privateView.offer)
    }
}

/// A glass card centred over the table.
struct OverlayCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 16)
    }
}

/// "3, 2, 1" before a round, with the round number and layout name.
struct CountdownBadge: View {
    let view: PerkDuel.PublicView

    var body: some View {
        let number = max(1, Int(view.phaseTime.rounded(.up)))
        VStack(spacing: 4) {
            Text("\(number)")
                .font(.system(size: 72, weight: .black, design: .rounded))
                .contentTransition(.numericText(value: Double(number)))
            Text("Round \(view.round) · \(PerkDuel.Arena.layoutNames[view.layout % PerkDuel.Arena.layoutNames.count])")
                .font(.headline.weight(.heavy))
                .fontDesign(.rounded)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .animation(.snappy, value: number)
        .allowsHitTesting(false)
    }
}

struct RoundResultHeader: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    let name: (PlayerID) -> String

    var body: some View {
        HStack(spacing: 12) {
            if let w = view.roundWinner, let player = players.first(where: { $0.id == w }) {
                PlayerAvatarView(player: player, size: 44, isHighlighted: true)
                    .padding(4)   // room for the glow ring
            } else {
                Image(systemName: view.roundWinner == nil ? "equal.circle.fill" : "flag.checkered")
                    .font(.title2.weight(.bold))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
        }
    }

    private var title: String {
        guard let w = view.roundWinner else { return "Splat-tie in round \(view.round)!" }
        return w == me ? "You win round \(view.round)!" : "\(name(w)) wins round \(view.round)!"
    }
}

/// Everyone's wins, what they're doing in the pick, and their perks so far.
struct Scoreboard: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sorted) { f in
                let player = players.first(where: { $0.id == f.id })
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        if let player { PlayerAvatarView(player: player, size: 30) }
                        Text(f.id == me ? "You" : (player?.name ?? "Player"))
                            .font(.headline)
                            .fontDesign(.rounded)
                            .lineLimit(1)
                        WinPips(wins: f.wins, target: view.winsToTake,
                                color: player.map { Color(player: $0) } ?? .gray, size: 9)
                        Spacer(minLength: 4)
                        status(f)
                    }
                    if !f.perks.isEmpty { PerkChips(perks: f.perks) }
                }
            }
        }
    }

    private var sorted: [PerkDuel.FighterView] {
        view.fighters.sorted { a, b in a.wins != b.wins ? a.wins > b.wins : false }
    }

    @ViewBuilder private func status(_ f: PerkDuel.FighterView) -> some View {
        if view.phase == .picking {
            if f.isChoosing {
                Label("Choosing", systemImage: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if let p = f.picked {
                Label(p.title, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
            } else if f.id == view.roundWinner {
                Label("Round winner", systemImage: "flag.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        } else if f.id == view.roundWinner {
            Image(systemName: "flag.fill").foregroundStyle(.orange)
        }
    }
}

/// A scrolling row of small perk badges (stacked perks show "x2").
struct PerkChips: View {
    let perks: [PerkDuel.Perk]

    /// One badge: a perk and how many copies are held.
    struct Stack: Identifiable {
        var perk: PerkDuel.Perk
        var count: Int
        var id: Int { perk.rawValue }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Self.counted(perks)) { item in
                    HStack(spacing: 3) {
                        Image(systemName: item.perk.symbol)
                        Text(item.count > 1 ? "\(item.perk.title) x\(item.count)" : item.perk.title)
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
            }
        }
        .scrollClipDisabled()
    }

    /// Perks in pick order with a count per kind.
    static func counted(_ perks: [PerkDuel.Perk]) -> [Stack] {
        var order: [PerkDuel.Perk] = []
        var counts: [PerkDuel.Perk: Int] = [:]
        for p in perks {
            if counts[p] == nil { order.append(p) }
            counts[p, default: 0] += 1
        }
        return order.map { Stack(perk: $0, count: counts[$0] ?? 1) }
    }
}

/// My pick: three big cards and the timer. Tapping a card takes it.
struct PerkPickPanel: View {
    let offer: [PerkDuel.Perk]
    let view: PerkDuel.PublicView
    let me: PlayerID
    let tint: Color
    let onPick: (PerkDuel.Perk) -> Void
    @State private var chosen: PerkDuel.Perk?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pick a perk")
                        .font(.title2.weight(.black))
                        .fontDesign(.rounded)
                    Text("It lasts for the rest of the match.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                              size: 46, tint: tint)
            }
            ForEach(offer) { perk in
                Button {
                    guard chosen == nil else { return }
                    chosen = perk
                    onPick(perk)
                } label: {
                    PerkCard(perk: perk, isChosen: chosen == perk, tint: tint)
                }
                .buttonStyle(.plain)
                .disabled(chosen != nil && chosen != perk)
            }
            if let mine = view.fighter(me), !mine.perks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your perks")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.secondary)
                    PerkChips(perks: mine.perks)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: 440)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal, 12)
        .sensoryFeedback(.success, trigger: chosen)
        .onChange(of: offer) { _, _ in chosen = nil }
    }
}

/// One perk as a big tappable card.
struct PerkCard: View {
    let perk: PerkDuel.Perk
    let isChosen: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: perk.symbol)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(perk.kind == .stat ? Color.orange : Color.purple))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(perk.title)
                        .font(.headline.weight(.heavy))
                        .fontDesign(.rounded)
                    Text(perk.kind == .stat ? "STAT" : "TRICK")
                        .font(.caption2.weight(.black))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.18)))
                }
                Text(perk.blurb)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isChosen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isChosen ? tint : Color.clear, lineWidth: 3)
        }
        .contentShape(.rect(cornerRadius: 20))
        .scaleEffect(isChosen ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isChosen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The winner, big, with confetti for them; everyone's final build below.
struct MatchOverCard: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        ZStack {
            if view.matchWinner == me { ConfettiView().allowsHitTesting(false) }
            OverlayCard {
                if let w = view.matchWinner, let player = players.first(where: { $0.id == w }) {
                    HStack(spacing: 12) {
                        PlayerAvatarView(player: player, size: 64, isHighlighted: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(w == me ? "You take the table!" : "\(player.name) takes the table!")
                                .font(.title2.weight(.black))
                                .fontDesign(.rounded)
                            Label("\(view.fighter(w)?.wins ?? view.winsToTake) round wins", systemImage: "trophy.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("Match over")
                        .font(.title2.weight(.black))
                        .fontDesign(.rounded)
                }
                Scoreboard(view: view, me: me, players: players)
            }
        }
    }
}
#endif
