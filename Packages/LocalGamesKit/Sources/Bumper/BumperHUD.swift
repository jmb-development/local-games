#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Everything drawn over the arena: the round scoreboard strip, my pickup effect, the 3-2-1 countdown with a
/// short how-to, "GO!", the "you're out" banner, and the round-over / match-over cards.
struct BumperHUD: View {
    let context: GameViewContext<Bumper>
    /// My colour, and the text colour that reads on it.
    let tint: Color
    let onTint: Color

    /// Clears the stick and Bonk at the bottom of the screen (see `BumperControls`).
    private static let aboveControls: CGFloat = 190

    var body: some View {
        GeometryReader { geo in
            // Laid out from the real geometry: the window animates between orientations.
            if geo.size.width > geo.size.height {
                landscape(size: geo.size)
            } else {
                portrait
            }
        }
    }

    /// Landscape: the pan fills the middle, so the scoreboard is a compact card at the top of the right rail (above
    /// Bonk), my pickup effect sits on the left rail under the app's Leave capsule, and tips hug the bottom edge.
    private func landscape(size: CGSize) -> some View {
        let view = context.publicView
        let mine = view.puck(context.me)
        let rail = CGFloat(BumperCamera.railWidth(viewSize: Vec2(size)))
        return ZStack {
            VStack(alignment: .leading, spacing: 8) {
                if let left = context.privateView.effectLeft, let kind = mine?.effect, view.phase == .fight {
                    EffectPill(kind: kind, secondsLeft: left)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.top, GameChrome.landscapeCorner.height + 4)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            ScoreCard(view: view, me: context.me, players: context.players)
                .frame(maxWidth: max(rail - 12, 150))
                .padding(.top, 4)
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            VStack {
                Spacer()
                if view.phase == .countdown && view.round == 1 {
                    HowToTip()
                        .transition(.opacity)
                } else if view.phase == .fight, let mine, !mine.isActive {
                    OutBanner()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxWidth: max(size.width - 2 * rail, 280))
            .padding(.bottom, 6)
        }
        .overlay { center(view, compact: true) }
        .allowsHitTesting(false)
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: mine?.isActive)
        .animation(.smooth, value: mine?.effect)
    }

    private var portrait: some View {
        let view = context.publicView
        let mine = view.puck(context.me)
        return VStack(spacing: 10) {
            ScoreStrip(view: view, me: context.me, players: context.players)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            if let left = context.privateView.effectLeft, let kind = mine?.effect, view.phase == .fight {
                EffectPill(kind: kind, secondsLeft: left)
                    .transition(.scale.combined(with: .opacity))
            }
            Spacer()
            if view.phase == .countdown && view.round == 1 {
                HowToTip()
                    .padding(.bottom, Self.aboveControls)
                    .transition(.opacity)
            } else if view.phase == .fight, let mine, !mine.isActive {
                OutBanner()
                    .padding(.bottom, Self.aboveControls)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay { center(view, compact: false) }
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: mine?.isActive)
        .animation(.smooth, value: mine?.effect)
    }

    @ViewBuilder
    private func center(_ view: Bumper.PublicView, compact: Bool) -> some View {
        switch view.phase {
        case .countdown:
            VStack(spacing: 4) {
                Text("Round \(view.round)")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                CountdownNumber(seconds: Int(view.countdown.rounded(.up)))
            }
            .transition(.opacity)
        case .fight:
            if let left = view.timeLeft, left > Double(Bumper.roundTimeLimitSteps) * Bumper.dt - 0.8 {
                Text("GO!")
                    .font(.system(size: 96, weight: .black, design: .rounded))
                    .foregroundStyle(Color(paletteIndex: 2))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
            }
        case .roundOver:
            RoundOverCard(view: view, me: context.me, players: context.players, compact: compact)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        case .finished:
            EmptyView()
        }
    }
}

/// Round number, every player's avatar with their round-win pips, and the round clock.
private struct ScoreStrip: View {
    let view: Bumper.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text("ROUND")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.secondary)
                Text("\(view.round)")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            .fontDesign(.rounded)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(view.pucks) { puck in
                    if let player = players.first(where: { $0.id == puck.id }) {
                        Entry(puck: puck, player: player, isMe: puck.id == me, winsNeeded: view.winsNeeded,
                              isOut: view.phase == .fight && !puck.isActive)
                    }
                }
            }
            Spacer(minLength: 0)
            if let left = view.timeLeft {
                Label("\(Int(left.rounded(.up)))", systemImage: "stopwatch.fill")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(left <= 10 ? Color(paletteIndex: 0) : Color.primary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: Int(left.rounded(.up)))
                    .accessibilityLabel(Text("\(Int(left.rounded(.up))) seconds left in the round"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
    }

    private struct Entry: View {
        let puck: Bumper.PuckView
        let player: PlayerInfo
        let isMe: Bool
        let winsNeeded: Int
        let isOut: Bool

        var body: some View {
            VStack(spacing: 3) {
                PlayerAvatarView(player: player, size: 30, isHighlighted: isMe)
                    .saturation(isOut ? 0 : 1)
                    .opacity(isOut ? 0.5 : 1)
                WinPips(wins: puck.wins, needed: winsNeeded, color: Color(player: player), size: 6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(isMe ? "You" : player.name): \(puck.wins) of \(winsNeeded) rounds\(isOut ? ", out" : "")"))
        }
    }
}

/// Landscape: round, clock and everyone's avatar with round-win pips in a small card on the right rail.
private struct ScoreCard: View {
    let view: Bumper.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("ROUND \(view.round)")
                    .font(.caption.weight(.heavy).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if let left = view.timeLeft {
                    Label("\(Int(left.rounded(.up)))", systemImage: "stopwatch.fill")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(left <= 10 ? Color(paletteIndex: 0) : Color.primary)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.snappy, value: Int(left.rounded(.up)))
                        .accessibilityLabel(Text("\(Int(left.rounded(.up))) seconds left in the round"))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: min(3, max(view.pucks.count, 1))),
                      spacing: 6) {
                ForEach(view.pucks) { puck in
                    if let player = players.first(where: { $0.id == puck.id }) {
                        let isOut = view.phase == .fight && !puck.isActive
                        VStack(spacing: 3) {
                            PlayerAvatarView(player: player, size: 28, isHighlighted: puck.id == me)
                                .saturation(isOut ? 0 : 1)
                                .opacity(isOut ? 0.5 : 1)
                            WinPips(wins: puck.wins, needed: view.winsNeeded, color: Color(player: player), size: 5)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(puck.id == me ? "You" : player.name): \(puck.wins) of \(view.winsNeeded) rounds\(isOut ? ", out" : "")"))
                    }
                }
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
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
                    .fill(i < wins ? color : Color.primary.opacity(0.18))
                    .frame(width: size, height: size)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: wins)
    }
}

/// "Cast iron 4" while a pickup's effect lasts.
private struct EffectPill: View {
    let kind: Bumper.PickupKind
    let secondsLeft: Double

    var body: some View {
        let index = kind == .iron ? 4 : 7
        Label("\(kind.title) \(Int(secondsLeft.rounded(.up)))", systemImage: kind == .iron ? "scalemass.fill" : "drop.fill")
            .font(.headline.monospacedDigit())
            .fontDesign(.rounded)
            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: index))
            .contentTransition(.numericText(countsDown: true))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(Color(buttonPaletteIndex: index).opacity(0.85)), in: .capsule)
            .accessibilityLabel(Text(kind == .iron ? "Cast iron: you're heavy" : "Jelly: you're bouncy"))
    }
}

/// The big "3", "2", "1".
private struct CountdownNumber: View {
    let seconds: Int

    var body: some View {
        Text("\(max(1, seconds))")
            .font(.system(size: 120, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy, value: seconds)
            .accessibilityLabel(Text("Starting in \(max(1, seconds))"))
    }
}

/// How to play, just above the controls during the first countdown.
private struct HowToTip: View {
    var body: some View {
        VStack(spacing: 2) {
            Text("Drag on the left to roll")
                .font(.headline)
            Text("Tap Bonk to knock the others off the pan")
                .font(.subheadline.weight(.semibold))
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

/// Shown while my puck is out and the others still fight.
private struct OutBanner: View {
    var body: some View {
        Label("Splash! You're out this round", systemImage: "drop.triangle.fill")
            .font(.headline)
            .fontDesign(.rounded)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 16)
    }
}

/// Who took the round (or the match), with everyone's round wins.
private struct RoundOverCard: View {
    let view: Bumper.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    /// Landscape: a smaller headline avatar and tighter rows, so six players fit the short screen.
    var compact = false

    var body: some View {
        let decided = view.matchDecided == true
        let champion = decided ? matchLeader : nil
        let featured = champion ?? view.roundWinner
        ZStack {
            if decided, champion == me { ConfettiView(count: 120, seed: 5) }
            VStack(spacing: compact ? 8 : 14) {
                if let featured, let player = players.first(where: { $0.id == featured }) {
                    ZStack(alignment: .topTrailing) {
                        PlayerAvatarView(player: player, size: compact ? 52 : 72, isHighlighted: true)
                        if decided {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(Color(red: 0.96, green: 0.75, blue: 0.16))
                                .offset(x: 14, y: -12)
                                .accessibilityHidden(true)
                        }
                    }
                } else {
                    Image(systemName: "drop.triangle.fill")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(Color(paletteIndex: 1))
                        .accessibilityHidden(true)
                }
                Text(title(featured: featured, decided: decided))
                    .font(.title2.weight(.heavy))
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                    ForEach(view.pucks.sorted { $0.wins > $1.wins }) { puck in
                        if let player = players.first(where: { $0.id == puck.id }) {
                            HStack(spacing: 8) {
                                PlayerAvatarView(player: player, size: 24)
                                Text(puck.id == me ? "You" : player.name)
                                    .font(.subheadline.weight(puck.id == me ? .bold : .medium))
                                    .lineLimit(1)
                                    .frame(width: 90, alignment: .leading)
                                WinPips(wins: puck.wins, needed: view.winsNeeded, color: Color(player: player), size: 10)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(puck.id == me ? "You" : player.name): \(puck.wins) of \(view.winsNeeded)"))
                        }
                    }
                }
            }
            .fontDesign(.rounded)
            .padding(compact ? 16 : 24)
            .frame(maxWidth: 320)
            .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
            .padding(.horizontal, 16)
        }
    }

    /// The only player with the most round wins (nil on a tie).
    private var matchLeader: PlayerID? {
        guard let best = view.pucks.map(\.wins).max() else { return nil }
        let top = view.pucks.filter { $0.wins == best }
        return top.count == 1 ? top[0].id : nil
    }

    private func title(featured: PlayerID?, decided: Bool) -> String {
        guard let featured else { return decided ? "Match over!" : "Double splash! Nobody scores" }
        let who = featured == me ? "You" : (players.first { $0.id == featured }?.name ?? "Someone")
        let verb = featured == me ? "win" : "wins"
        return decided ? "\(who) \(verb) the match!" : "\(who) \(verb) round \(view.round)!"
    }
}
#endif
