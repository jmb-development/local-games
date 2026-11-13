#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// What floats over the table between fights: the countdown, the round result with the scoreboard, the perk pick
/// (three big cards for me, the scoreboard while the others choose) and the match-over card.
struct DuelOverlay: View {
    let context: GameViewContext<PerkDuel>
    /// Landscape: cards scroll when the short screen can't hold them, and the perk pick lays its cards side by side.
    var isLandscape = false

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
                FitsOrScrolls {
                    OverlayCard {
                        RoundResultHeader(view: view, me: context.me, players: context.players,
                                          name: { context.name($0) })
                        Scoreboard(view: view, me: context.me, players: context.players)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            case .picking:
                if !context.privateView.offer.isEmpty {
                    PerkPickPanel(offer: context.privateView.offer, picksLeft: context.privateView.picksLeft,
                                  view: view, me: context.me, isLandscape: isLandscape,
                                  tint: DuelPalette.playerMarkColor(index: context.player(context.me)?.colorIndex ?? 1)) { perk in
                        context.send(.pick(perk))
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    FitsOrScrolls {
                    OverlayCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Perk break").textRole(.eyebrow)
                                Text("The others are picking")
                                    .textRole(.cardTitle)
                                    .foregroundStyle(AppTheme.Ink.primary)
                            }
                            Spacer()
                            CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                                          size: 40, tint: AppTheme.Accent.terracotta)
                        }
                        Scoreboard(view: view, me: context.me, players: context.players)
                    }
                    }
                    .transition(.opacity)
                }
            case .matchOver, .finished:
                FitsOrScrolls {
                    MatchOverCard(view: view, me: context.me, players: context.players)
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(AppTheme.Motion.screen, value: view.phase)
        .animation(AppTheme.Motion.screen, value: context.privateView.offer)
    }
}

/// The content as it is when it fits the height it is given, else the same content in a scroll view (a short
/// landscape screen with four players' perks).
struct FitsOrScrolls<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// A cream crockery card set down over the table (content is never glass).
struct OverlayCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            content
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: 440)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.m)
    }
}

/// "3, 2, 1" before a round: the chalk-edged ink numeral straight on the table (no glass), with the round and
/// which table it is on a small cream label under it.
struct CountdownBadge: View {
    let view: PerkDuel.PublicView

    var body: some View {
        let number = max(1, Int(view.phaseTime.rounded(.up)))
        VStack(spacing: AppTheme.Spacing.xs) {
            CountdownNumeral("\(number)")
            Text("Round \(view.round) · \(PerkDuel.Arena.theme(layout: view.layout).name)")
                .textRole(.chip)
                .foregroundStyle(AppTheme.Ink.onFill)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs + 2)
                .background(KitchenPalette.chalk.color.opacity(0.92), in: .capsule)
                .elevation(.contact)
        }
        .animation(AppTheme.Motion.setDown, value: number)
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
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .accessibilityHidden(true)
            }
            Text(title)
                .textRole(.displaySmall)
                .foregroundStyle(AppTheme.Ink.primary)
        }
    }

    private var title: String {
        guard let w = view.roundWinner else { return "Round \(view.round) is a tie" }
        return w == me ? "You win round \(view.round)!" : "\(name(w)) wins round \(view.round)!"
    }
}

/// Everyone's wins, what they're doing in the pick, and their perks so far.
struct Scoreboard: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            ForEach(Array(sorted.enumerated()), id: \.element.id) { index, f in
                let player = players.first(where: { $0.id == f.id })
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        if let player {
                            PlayerAvatarView(player: player, size: 30)
                                .playerMark(colorIndex: player.colorIndex, avatarSize: 30)
                        }
                        Text(f.id == me ? "You" : (player?.name ?? "Player"))
                            .textRole(.cardTitle)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .lineLimit(1)
                        WinPips(wins: f.wins, target: view.winsToTake,
                                color: player.map { DuelPalette.playerMarkColor(index: $0.colorIndex) } ?? AppTheme.Ink.secondary,
                                size: 9)
                        Spacer(minLength: 4)
                        status(f)
                    }
                    if !f.perks.isEmpty { PerkChips(perks: f.perks) }
                }
                // Lobby-row tiles: raised crockery on the card, my row outlined in my colour.
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xs)
                .cardSurface(radius: AppTheme.Radius.tile, raised: true, elevation: nil)
                .selectionOutline(f.id == me ? player.map { DuelPalette.playerMarkColor(index: $0.colorIndex) } : nil,
                                  radius: AppTheme.Radius.tile)
                .dealtIn(index)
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
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .symbolEffect(.pulse)
            } else if let p = f.picked {
                Label(p.title, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Accent.sage)
                    .lineLimit(1)
            } else if f.id == view.roundWinner {
                Label("Round winner", systemImage: "flag.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        } else if f.id == view.roundWinner {
            Image(systemName: "flag.fill").foregroundStyle(AppTheme.Accent.terracotta)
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
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(AppTheme.Surface.oat))
                    .overlay {
                        if item.perk.rarity >= .rare {
                            Capsule().strokeBorder(PerkStyle.rarityColor(item.perk.rarity), lineWidth: 1.5)
                        }
                    }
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

/// My pick: three big cards (five smaller ones when redeeming a Rain Check, picking two) and the timer. Tapping
/// a card takes it; the other cards wait until the host has taken the pick.
struct PerkPickPanel: View {
    let offer: [PerkDuel.Perk]
    let picksLeft: Int
    let view: PerkDuel.PublicView
    let me: PlayerID
    /// Landscape: the cards stand side by side as tall tiles under a one-line header.
    var isLandscape = false
    let tint: Color
    let onPick: (PerkDuel.Perk) -> Void
    @State private var chosen: PerkDuel.Perk?

    private var compact: Bool { offer.count > 3 || picksLeft > 1 }

    private var title: String { picksLeft > 1 ? "Pick \(picksLeft)" : (compact ? "Pick 1 more" : "Pick a perk") }

    /// "PERK BREAK · ROUND 2" over the title.
    private var eyebrow: some View {
        Text("Perk break · Round \(view.round)").textRole(.eyebrow)
    }

    var body: some View {
        if isLandscape { wide } else { tall }
    }

    /// Landscape: header row (title, my perks, timer), then the offer as side-by-side tiles.
    private var wide: some View {
        let mine = view.fighter(me)
        return VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    eyebrow
                    Text(title)
                        .textRole(.displaySmall)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .contentTransition(.numericText())
                    // The eyebrow takes the line the reminder used; only a Rain Check still needs saying here
                    // (the short landscape screen keeps its height for the cards).
                    if compact {
                        Text("Your Rain Check came in.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
                .fixedSize()
                if let mine, !mine.perks.isEmpty {
                    PerkChips(perks: mine.perks)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                              size: 40, tint: tint)
            }
            HStack(alignment: .top, spacing: AppTheme.Spacing.xs) {
                ForEach(Array(offer.enumerated()), id: \.element) { index, perk in
                    button(perk, mine: mine, vertical: true)
                        .dealtIn(index)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: 760)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.s)
        .sensoryFeedback(.success, trigger: chosen)
        .onChange(of: offer) { _, _ in chosen = nil }
    }

    private func button(_ perk: PerkDuel.Perk, mine: PerkDuel.FighterView?, vertical: Bool) -> some View {
        Button {
            guard chosen == nil else { return }
            chosen = perk
            onPick(perk)
        } label: {
            PerkCard(perk: perk, isChosen: chosen == perk, tint: tint,
                     held: mine?.perks.filter { $0 == perk }.count ?? 0, compact: compact, vertical: vertical)
        }
        .buttonStyle(.pressable)
        .disabled(chosen != nil && chosen != perk)
        // Once I've taken one, the others step back so the choice reads at a glance.
        .opacity(chosen != nil && chosen != perk ? 0.45 : 1)
        .scaleEffect(chosen != nil && chosen != perk ? 0.97 : 1)
        .animation(AppTheme.Motion.setDown, value: chosen)
    }

    private var tall: some View {
        let mine = view.fighter(me)
        return VStack(spacing: compact ? 8 : 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    eyebrow
                    Text(title)
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .contentTransition(.numericText())
                    Text(compact ? "Your Rain Check came in. Perks last for the rest of the match."
                                 : "It lasts for the rest of the match.")
                        .textRole(.secondary)
                }
                Spacer()
                CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                              size: 46, tint: tint)
            }
            ForEach(Array(offer.enumerated()), id: \.element) { index, perk in
                button(perk, mine: mine, vertical: false)
                    .dealtIn(index)
            }
            if let mine, !mine.perks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your perks")
                        .textRole(.eyebrow)
                    PerkChips(perks: mine.perks)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(compact ? AppTheme.Spacing.s : AppTheme.Spacing.m)
        .frame(maxWidth: 440)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.s)
        .sensoryFeedback(.success, trigger: chosen)
        .onChange(of: offer) { _, _ in chosen = nil }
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
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Winner", systemImage: "crown.fill")
                                .textRole(.badge)
                                .foregroundStyle(AppTheme.Label.onButter)
                                .padding(.horizontal, AppTheme.Spacing.xs)
                                .padding(.vertical, 2)
                                .background(AppTheme.Accent.butter, in: .capsule)
                            Text(w == me ? "You take the table" : "\(player.name) takes the table")
                                .textRole(.display)
                                .foregroundStyle(AppTheme.Ink.primary)
                            Label("\(view.fighter(w)?.wins ?? view.winsToTake) round wins", systemImage: "trophy.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.Ink.secondary)
                        }
                    }
                } else {
                    Text("Match over")
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                }
                Scoreboard(view: view, me: me, players: players)
            }
        }
    }
}

/// The design system's entrance: a 12 pt rise and fade, set down with `Motion.setDown`, 40 ms apart (capped at
/// six). Reduce Motion: a short fade in place.
private struct DealtIn: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
            .onAppear {
                let delay = AppTheme.Motion.entranceStagger * Double(min(index, AppTheme.Motion.entranceStaggerCap))
                withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(delay)) {
                    shown = true
                }
            }
    }
}

extension View {
    /// Rises and fades in as the `index`th item dealt (see `DealtIn`).
    func dealtIn(_ index: Int) -> some View { modifier(DealtIn(index: index)) }
}
#endif
