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
    /// An iPad-sized screen (`ScreenLayout.isBig`): the perk pick panel may be a little larger (still capped).
    var isBig = false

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
                                  view: view, me: context.me, isLandscape: isLandscape, isBig: isBig,
                                  tint: DuelPalette.playerMarkColor(index: context.player(context.me)?.colorIndex ?? 1)) { perk in
                        context.send(.pick(perk))
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    FitsOrScrolls {
                    OverlayCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(view.round == 0 ? "Before round 1 · \(view.mapName)" : "After round \(view.round)")
                                    .textRole(.eyebrow)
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
            Text("Round \(view.round) · \(view.mapName)")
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
        return w == me ? "You win round \(view.round)" : "\(name(w)) wins round \(view.round)"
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

/// Small perk badges (stacked perks show "x2"), wrapping onto more rows when they don't fit across the card.
struct PerkChips: View {
    let perks: [PerkDuel.Perk]

    /// One badge: a perk and how many copies are held.
    struct Stack: Identifiable {
        var perk: PerkDuel.Perk
        var count: Int
        var id: Int { perk.rawValue }
    }

    var body: some View {
        ChipFlow(spacing: 4, lineSpacing: 4) {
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
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// My pick: three cards side by side (four smaller ones when two rounds behind, picking two), the timer, and my
/// build by slot. Each card shows which slots it goes in and which of my perks it works with; tapping one lights
/// its slots in the build and drops its symbol in, so a player sees where the new part plugs in. The other cards
/// wait until the host has taken the pick.
struct PerkPickPanel: View {
    let offer: [PerkDuel.Perk]
    let picksLeft: Int
    let view: PerkDuel.PublicView
    let me: PlayerID
    /// Landscape: the cards stand side by side as tall tiles under a one-line header.
    var isLandscape = false
    /// An iPad-sized screen: the landscape panel's caps are `wideMaxWidthBig` x `wideMaxHeightBig`.
    var isBig = false
    let tint: Color
    let onPick: (PerkDuel.Perk) -> Void
    @State private var chosen: PerkDuel.Perk?
    /// This break deals four cards and two picks. Remembered, so the layout does not jump when the first pick
    /// leaves three cards and one pick.
    @State private var twoPicks = false

    private var compact: Bool { offer.count > 3 || picksLeft > 1 || twoPicks }

    private var title: String {
        if view.round == 0 { return "Pick a perk to start with" }
        if compact { return picksLeft > 1 ? "Pick 2 of 4" : "Pick 1 more" }
        return "Pick a perk"
    }

    /// One short line under the title, only when the break is unusual.
    private var subtitle: String? {
        guard compact else { return nil }
        return "You take two this time."
    }

    /// "BEFORE ROUND 1 · TABLE EDGE" (the starter pick already knows round 1's map) or "AFTER ROUND 2".
    private var eyebrow: some View {
        Text(view.round == 0 ? "Before round 1 · \(view.mapName)" : "After round \(view.round)")
            .textRole(.eyebrow)
            .lineLimit(1)
    }

    private var timer: some View {
        CountdownRing(remaining: view.phaseTime, total: Double(PerkDuel.Tuning.pickSteps) * PerkDuel.Tuning.dt,
                      size: isLandscape ? 40 : 46, tint: tint)
    }

    var body: some View {
        Group {
            if isLandscape { wide } else { tall }
        }
        .sensoryFeedback(.selection, trigger: chosen) { _, new in new != nil }
        .onChange(of: offer) { _, _ in chosen = nil }
        .onChange(of: picksLeft, initial: true) { _, now in if now > 1 { twoPicks = true } }
    }

    /// Landscape (the game's orientation): a header row (title and timer), the offer as side-by-side tiles that
    /// take the height left, and my build by slot beneath them, so the panel fills the screen from under the top
    /// band to the bottom instead of leaving its lower third empty.
    ///
    /// Heights. The overlay is padded 40 pt at the top and 8 pt at the bottom inside the safe area: 375 - 48 = 327
    /// pt on the smallest phone, 393 - 21 - 48 = 324 pt on the largest. The panel is capped at `wideMaxHeight`
    /// (320) and centred. Inside: padding 2 x 12, header about 50 (eyebrow 14, title 28, subtitle 15 when two
    /// picks; the 40 pt ring beside it), build row 44 (word 13, gap 3, symbols 16, padding 10, plus 2), gaps 2 x 10:
    /// the tiles get 320 - 24 - 50 - 44 - 20 = 182 pt. The fullest tile needs about 150 pt (three cards) or 160
    /// (four compact ones, as in the pass 4 screenshots), so every tile stands 20 to 30 pt taller than before, the
    /// spare height going above its foot line so the feet still line up. When a tile needs more, its text shrinks
    /// (each line has a minimum scale factor) rather than the panel scrolling.
    private static let wideMaxHeight: CGFloat = 320
    private static let wideMaxWidth: CGFloat = 760

    /// On an iPad (a game frame 744 to 1032 pt tall) the phone caps left the three cards small in the middle of a
    /// big screen; there the panel may grow to 840 x 400, so each tile is about 270 x 260 pt (bigger targets for
    /// small fingers, the text unchanged), and it stays centred instead of spreading across 1000+ pt.
    private static let wideMaxWidthBig: CGFloat = 840
    private static let wideMaxHeightBig: CGFloat = 400

    private var wide: some View {
        let owned = view.fighter(me)?.perks ?? []
        return VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    eyebrow
                    Text(title)
                        .textRole(.displaySmall)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .contentTransition(.numericText())
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
                .fixedSize()
                Spacer(minLength: 8)
                timer
            }
            cardRow(owned)
                .frame(maxHeight: .infinity)
            HStack(alignment: .center, spacing: 10) {
                Text("Your build")
                    .textRole(.eyebrow)
                    .lineLimit(1)
                    .fixedSize()
                BuildStrip(owned: owned, tint: tint, pending: chosen)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: isBig ? Self.wideMaxWidthBig : Self.wideMaxWidth,
               maxHeight: isBig ? Self.wideMaxHeightBig : Self.wideMaxHeight)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.s)
    }

    private func cardRow(_ owned: [PerkDuel.Perk]) -> some View {
        // Every tile takes the row's full height (`PerkCard.tile` fills what it is given), so they line up.
        HStack(alignment: .top, spacing: AppTheme.Spacing.xs) {
            ForEach(Array(offer.enumerated()), id: \.element) { index, perk in
                button(perk, owned: owned, vertical: true)
                    .frame(maxHeight: .infinity)
                    .dealtIn(index)
            }
        }
    }

    private func button(_ perk: PerkDuel.Perk, owned: [PerkDuel.Perk], vertical: Bool) -> some View {
        Button {
            guard chosen == nil else { return }
            chosen = perk
            onPick(perk)
        } label: {
            PerkCard(perk: perk, isChosen: chosen == perk, tint: tint, owned: owned, compact: compact,
                     vertical: vertical)
        }
        .buttonStyle(.pressable)
        .disabled(chosen != nil && chosen != perk)
        // Once I've taken one, the others step back so the choice reads at a glance.
        .opacity(chosen != nil && chosen != perk ? 0.45 : 1)
        .scaleEffect(chosen != nil && chosen != perk ? 0.97 : 1)
        .animation(AppTheme.Motion.setDown, value: chosen)
    }

    /// Portrait (kept for a phone that reports a tall size): header, the cards as rows, my build under them.
    private var tall: some View {
        let owned = view.fighter(me)?.perks ?? []
        return VStack(spacing: compact ? 8 : 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    eyebrow
                    Text(title)
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .contentTransition(.numericText())
                    Text(subtitle ?? "It lasts for the rest of the match.")
                        .textRole(.secondary)
                }
                Spacer()
                timer
            }
            ForEach(Array(offer.enumerated()), id: \.element) { index, perk in
                button(perk, owned: owned, vertical: false)
                    .dealtIn(index)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Your build")
                    .textRole(.eyebrow)
                BuildStrip(owned: owned, tint: tint, pending: chosen)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(compact ? AppTheme.Spacing.s : AppTheme.Spacing.m)
        .frame(maxWidth: 440)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.s)
    }
}

/// My build as the four slots of the perk system, side by side: each a small oat well with its word and the
/// symbols of the perks in it (a perk that writes into two slots shows in both). The card just tapped outlines
/// its slots in my colour and shows its symbol faintly in them until the host adds it.
struct BuildStrip: View {
    let owned: [PerkDuel.Perk]
    let tint: Color
    var pending: PerkDuel.Perk?
    /// Symbols per well; past this the last place shows "+n".
    var maxSymbols = 3

    var body: some View {
        let build = PerkFit.build(owned)
        let lit = Set(pending.map(PerkSlot.of) ?? [])
        HStack(spacing: 6) {
            ForEach(PerkSlot.allCases, id: \.self) { slot in
                well(slot, entries: build[slot] ?? [], lit: lit.contains(slot))
            }
        }
        .animation(AppTheme.Motion.setDown, value: owned)
        .animation(AppTheme.Motion.setDown, value: pending)
    }

    private func well(_ slot: PerkSlot, entries: [PerkFit.Entry], lit: Bool) -> some View {
        let incoming = lit && !entries.contains { $0.perk == pending } ? pending : nil
        let total = entries.count + (incoming == nil ? 0 : 1)
        let room = total > maxSymbols ? maxSymbols - 1 : maxSymbols
        let shown = Array(entries.prefix(room))
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.tiny, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            Text(slot.label)
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(lit ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 5) {
                if total == 0 {
                    Text("Empty")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
                ForEach(shown, id: \.perk) { entry in
                    symbol(entry.perk, count: entry.count)
                }
                if let incoming, shown.count < room {
                    symbol(incoming, count: 1)
                        .foregroundStyle(tint)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if total > room {
                    Text("+\(total - room)")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            .frame(height: 16)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(AppTheme.Surface.oat))
        .overlay { if lit { shape.strokeBorder(tint, lineWidth: 1.5) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(slot, entries: entries, incoming: incoming)))
    }

    private func symbol(_ perk: PerkDuel.Perk, count: Int) -> some View {
        Image(systemName: perk.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.Ink.primary)
            .frame(width: 15, height: 15)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .offset(x: 5, y: -4)
                }
            }
    }

    private func label(_ slot: PerkSlot, entries: [PerkFit.Entry], incoming: PerkDuel.Perk?) -> String {
        var names = entries.map { $0.count > 1 ? "\($0.perk.title), \($0.count) copies" : $0.perk.title }
        if let incoming { names.append("\(incoming.title), just picked") }
        let slotName = slot.name.prefix(1).uppercased() + slot.name.dropFirst()
        return names.isEmpty ? "\(slotName) slot: empty" : "\(slotName) slot: " + names.joined(separator: "; ")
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
                            Text(w == me ? "You take the match" : "\(player.name) takes the match")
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
