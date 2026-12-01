#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// The few values the HUD shows, so a snapshot that changes none of them does not redraw it (the clock is in
/// whole seconds, the countdown a whole number).
struct BumperHUDState: Equatable {
    struct Entry: Equatable {
        var id: PlayerID
        var wins: Int
        var isOut: Bool
    }

    var phase: Bumper.Phase
    var round: Int
    var winsNeeded: Int
    /// The countdown's number (0 outside a countdown).
    var countdownNumber: Int
    /// Whole seconds left in the round (fight only).
    var clock: Int?
    /// The first moment of a fight ("Go").
    var showsGo: Bool
    var entries: [Entry]
    var roundWinner: PlayerID?
    var matchDecided: Bool
    /// My pickup effect and its whole seconds left (fight only).
    var myEffect: Bumper.PickupKind?
    var myEffectSeconds: Int
    /// I am in the match but off the pan this round (fight only).
    var iAmOut: Bool

    init(_ view: Bumper.PublicView, me: PlayerID, effectLeft: Double?) {
        phase = view.phase
        round = view.round
        winsNeeded = view.winsNeeded
        countdownNumber = view.phase == .countdown ? max(1, Int(view.countdown.rounded(.up))) : 0
        clock = view.timeLeft.map { Int($0.rounded(.up)) }
        if view.phase == .fight, let left = view.timeLeft {
            showsGo = left > Double(Bumper.roundTimeLimitSteps) * Bumper.dt - 0.8
        } else {
            showsGo = false
        }
        entries = view.pucks.map { Entry(id: $0.id, wins: $0.wins, isOut: view.phase == .fight && !$0.isActive) }
        roundWinner = view.roundWinner
        matchDecided = view.matchDecided == true
        let mine = view.puck(me)
        if view.phase == .fight, let kind = mine?.effect, let left = effectLeft {
            myEffect = kind
            myEffectSeconds = Int(left.rounded(.up))
        } else {
            myEffect = nil
            myEffectSeconds = 0
        }
        iAmOut = view.phase == .fight && mine.map { !$0.isActive } == true
    }
}

/// Everything drawn over the pan, on the solid warm HUD surface (readable over the light kitchen): the round's
/// score card in the right rail, my pickup effect under the app's Leave capsule, the 3-2-1 countdown with a short
/// how-to before the first round, "Go", the "you're out" pill and the round-over and match-over cards.
struct BumperHUD: View, Equatable {
    let state: BumperHUDState
    let me: PlayerID
    let players: [PlayerInfo]

    static func == (a: BumperHUD, b: BumperHUD) -> Bool {
        a.state == b.state && a.me == b.me && a.players == b.players
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            // Laid out from the real geometry: the window animates between orientations.
            if geo.size.width > geo.size.height {
                landscape(size: geo.size)
            } else {
                portrait
            }
        }
        .allowsHitTesting(false)
    }

    private var motion: Animation { AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion) }

    /// Landscape: the pan fills the middle, so the score card sits at the top of the right rail (above Bonk), my
    /// pickup effect on the left rail under the app's Leave capsule, and tips at the bottom edge between the
    /// thumbs.
    private func landscape(size: CGSize) -> some View {
        let rail = CGFloat(BumperStage.railWidth(viewSize: Vec2(size)))
        return ZStack {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                if let kind = state.myEffect {
                    EffectPill(kind: kind, secondsLeft: state.myEffectSeconds)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .padding(.top, GameChrome.landscapeCorner.height + 4)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            ScoreCard(state: state, me: me, players: players)
                .frame(maxWidth: max(rail - 12, 156))
                .padding(.top, 6)
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            VStack {
                Spacer()
                bottomTip
            }
            .frame(maxWidth: max(size.width - 2 * rail, 280))
            // First-time hints stand at the bottom edge between the thumbs, in the tips' place when it is free.
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(height: 0)
                    .gameHintSlot(.above, busy: (state.phase == .countdown && state.round == 1) || state.iAmOut)
            }
            .padding(.bottom, 8)
        }
        .overlay { center(compact: true) }
        .animation(motion, value: state.phase)
        .animation(motion, value: state.iAmOut)
        .animation(motion, value: state.myEffect)
        .animation(motion, value: state.showsGo)
    }

    /// Portrait (only while the phone is still turning): the same pieces stacked top and bottom.
    private var portrait: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            ScoreCard(state: state, me: me, players: players)
                .frame(maxWidth: 320)
                .padding(.top, 4)
            if let kind = state.myEffect {
                EffectPill(kind: kind, secondsLeft: state.myEffectSeconds)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            Spacer()
            bottomTip
                .padding(.bottom, 190)   // clear of the stick and Bonk
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .overlay { center(compact: false) }
        .animation(motion, value: state.phase)
        .animation(motion, value: state.iAmOut)
        .animation(motion, value: state.myEffect)
        .animation(motion, value: state.showsGo)
    }

    @ViewBuilder
    private var bottomTip: some View {
        if state.phase == .countdown && state.round == 1 {
            HowToTip()
                .transition(.opacity)
        } else if state.iAmOut {
            HUDPill(surface: .solid) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(AppTheme.Accent.terracotta)
                Text("You're out this round")
                    .textRole(.cardTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func center(compact: Bool) -> some View {
        switch state.phase {
        case .countdown:
            VStack(spacing: AppTheme.Spacing.xs) {
                HUDPill(surface: .solid) {
                    Text("Round \(state.round)")
                        .textRole(.cardTitle)
                        .lineLimit(1)
                }
                CountdownNumeral("\(state.countdownNumber)")
                    .contentTransition(.numericText(countsDown: true))
            }
            .transition(.opacity)
        case .fight:
            if state.showsGo {
                CountdownNumeral("Go")
                    .transition(.scale(scale: reduceMotion ? 1 : 1.3).combined(with: .opacity))
            }
        case .roundOver:
            RoundOverCard(state: state, me: me, players: players, compact: compact)
                .transition(.scale(scale: reduceMotion ? 1 : 0.92).combined(with: .opacity))
        case .finished:
            EmptyView()
        }
    }
}

/// Round, clock and everyone's avatar with their round-win pips, on a solid card.
private struct ScoreCard: View {
    let state: BumperHUDState
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: AppTheme.Spacing.xs) {
                Text("Round \(state.round)")
                    .textRole(.eyebrow)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if let left = state.clock {
                    HStack(spacing: 4) {
                        Image(systemName: "stopwatch.fill")
                            .font(.caption.weight(.bold))
                        Text("\(left)")
                            .font(.headline.weight(.bold).monospacedDigit())
                            .fontDesign(.rounded)
                            .contentTransition(.numericText(countsDown: true))
                    }
                    .foregroundStyle(left <= 10 ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                    .animation(.snappy, value: left)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(left) seconds left in the round"))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                     count: min(3, max(state.entries.count, 1))),
                      spacing: 6) {
                ForEach(state.entries, id: \.id) { entry in
                    if let player = players.first(where: { $0.id == entry.id }) {
                        VStack(spacing: 3) {
                            PlayerAvatarView(player: player, size: 28, isHighlighted: entry.id == me)
                                .saturation(entry.isOut ? 0 : 1)
                                .opacity(entry.isOut ? 0.45 : 1)
                            WinPips(wins: entry.wins, needed: state.winsNeeded, color: Color(buttonPaletteIndex: player.colorIndex),
                                    size: 6)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(entry.id == me ? "You" : player.name): \(entry.wins) of \(state.winsNeeded) rounds\(entry.isOut ? ", out" : "")"))
                    }
                }
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }
}

/// One dot per round needed to win; filled for each round won.
private struct WinPips: View {
    let wins: Int
    let needed: Int
    let color: Color
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.5) {
            ForEach(0..<max(needed, 1), id: \.self) { i in
                Circle()
                    .fill(i < wins ? color : AppTheme.Ink.secondary.opacity(0.22))
                    .frame(width: size, height: size)
            }
        }
        .animation(AppTheme.Motion.hop, value: wins)
    }
}

/// "Cast iron 4" while a pickup's effect lasts, painted in the pickup's colour.
private struct EffectPill: View {
    let kind: Bumper.PickupKind
    let secondsLeft: Int

    var body: some View {
        HUDPill(tint: kind == .iron ? BumperColors.ironHUD : BumperColors.jellyHUD, surface: .solid) {
            Image(systemName: kind == .iron ? "scalemass.fill" : "drop.fill")
            Text("\(kind.title) \(secondsLeft)")
                .font(.headline.weight(.bold).monospacedDigit())
                .fontDesign(.rounded)
                .contentTransition(.numericText(countsDown: true))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kind == .iron ? "Cast iron: you're heavy, \(secondsLeft) seconds left"
                                               : "Jelly: you're bouncy, \(secondsLeft) seconds left"))
    }
}

/// How to play, at the bottom edge between the thumbs during the first countdown.
private struct HowToTip: View {
    var body: some View {
        VStack(spacing: 2) {
            Text("Drag on the left to roll")
                .font(.footnote.weight(.bold))
            Text("Tap Bonk to knock the others off the pan")
                .font(.caption.weight(.semibold))
        }
        .fontDesign(.rounded)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .multilineTextAlignment(.center)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Who took the round (or the match), with everyone's round wins, on a cream card.
private struct RoundOverCard: View {
    let state: BumperHUDState
    let me: PlayerID
    let players: [PlayerInfo]
    /// Landscape: a smaller headline avatar and tighter rows, so six players fit the short screen.
    var compact = false

    var body: some View {
        let champion = state.matchDecided ? matchLeader : nil
        let featured = champion ?? state.roundWinner
        ZStack {
            if state.matchDecided, champion == me { ConfettiView(count: 24, seed: 5) }
            VStack(spacing: compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s) {
                if let featured, let player = players.first(where: { $0.id == featured }) {
                    ZStack(alignment: .topTrailing) {
                        PlayerAvatarView(player: player, size: compact ? 48 : 68)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: compact ? 48 : 68)
                        if state.matchDecided {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(AppTheme.Accent.butter)
                                .offset(x: 14, y: -10)
                                .accessibilityHidden(true)
                        }
                    }
                } else {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(AppTheme.Accent.terracotta)
                        .accessibilityHidden(true)
                }
                Text(title(featured: featured))
                    .textRole(compact ? .displaySmall : .display)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                    ForEach(state.entries.sorted { $0.wins > $1.wins }, id: \.id) { entry in
                        if let player = players.first(where: { $0.id == entry.id }) {
                            HStack(spacing: AppTheme.Spacing.xs) {
                                PlayerAvatarView(player: player, size: 24)
                                Text(entry.id == me ? "You" : player.name)
                                    .font(.subheadline.weight(entry.id == me ? .bold : .medium))
                                    .lineLimit(1)
                                    .frame(width: 90, alignment: .leading)
                                WinPips(wins: entry.wins, needed: state.winsNeeded,
                                        color: Color(buttonPaletteIndex: player.colorIndex), size: 10)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(entry.id == me ? "You" : player.name): \(entry.wins) of \(state.winsNeeded)"))
                        }
                    }
                }
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(compact ? AppTheme.Spacing.m : AppTheme.Spacing.xl)
            .frame(maxWidth: 320)
            .cardSurface(radius: AppTheme.Radius.card, elevation: .lifted)
            .padding(.horizontal, AppTheme.Spacing.m)
        }
    }

    /// The only player with the most round wins (nil on a tie).
    private var matchLeader: PlayerID? {
        guard let best = state.entries.map(\.wins).max() else { return nil }
        let top = state.entries.filter { $0.wins == best }
        return top.count == 1 ? top[0].id : nil
    }

    private func title(featured: PlayerID?) -> String {
        guard let featured else { return state.matchDecided ? "Match over" : "Nobody wins this round" }
        let who = featured == me ? "You" : (players.first { $0.id == featured }?.name ?? "Someone")
        let verb = featured == me ? "win" : "wins"
        return state.matchDecided ? "\(who) \(verb) the match" : "\(who) \(verb) round \(state.round)"
    }
}
#endif
