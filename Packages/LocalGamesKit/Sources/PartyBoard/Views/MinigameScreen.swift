#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The minigame phases: the intro card (name, how to play, symbol, a 3-2-1), the game itself, and the results
/// (placement and crumbs won). The play clock starts on this phone the moment play goes live here, so taps
/// carry the time this phone measured (`Action.mark` / `.answer`). A phone that arrives mid-game (rejoined, or
/// missed the intro) doesn't restart the clock at zero: it reads how long play has been live from the host's
/// countdown (`MiniPanel.liveElapsed`) and re-anchors exactly on the countdown's next whole-second tick.
struct MinigameScreen: View {
    let context: GameViewContext<PartyBoard>
    @State private var clock = MiniClock(start: MiniClock.uptime())
    /// The clock was estimated mid-game; re-anchor it when `secs` next changes.
    @State private var calibrating = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let view = context.publicView
        Group {
            if let panel = view.mini {
                switch view.phase {
                case .miniIntro:
                    MinigameIntroCard(kind: panel.kind, number: panel.seq, secs: view.secs ?? 0)
                        .padding(16)
                        // Landscape: clear of the app's Leave capsule in the top-leading corner.
                        .padding(.top, verticalSizeClass == .compact ? GameChrome.landscapeCorner.height - 16 : 0)
                case .miniPlay:
                    play(panel)
                case .miniResults:
                    MinigameResults(panel: panel, players: context.players, me: context.me)
                        .padding(.horizontal, 16)
                default:
                    EmptyView()
                }
            }
        }
        .onChange(of: liveKey(view), initial: true) { old, new in startClock(from: old, to: new) }
        .onChange(of: view.secs) { _, secs in calibrate(secs) }
    }

    private func startClock(from old: String, to new: String) {
        let view = context.publicView
        guard view.phase == .miniPlay, let panel = view.mini else { return }
        if old != new && old == "\(panel.seq)-\(PartyBoard.Phase.miniIntro.rawValue)" {
            // This phone watched the intro: play went live just now.
            clock = MiniClock(start: MiniClock.uptime())
            calibrating = false
        } else {
            // Mid-game: the countdown says how long play has been live, to within a second (take the middle).
            let elapsed = panel.liveElapsed(secs: view.secs).map { min($0 + 0.5, panel.duration ?? $0) } ?? 0
            clock = MiniClock(start: MiniClock.uptime() - elapsed)
            calibrating = true
        }
    }

    /// The host's countdown just ticked: at this moment play has been live for exactly `duration - secs`.
    private func calibrate(_ secs: Int?) {
        guard calibrating, context.publicView.phase == .miniPlay, let panel = context.publicView.mini,
              let elapsed = panel.liveElapsed(secs: secs) else { return }
        clock = MiniClock(start: MiniClock.uptime() - elapsed)
        calibrating = false
    }

    private func liveKey(_ view: PartyBoard.PublicView) -> String {
        "\(view.mini?.seq ?? 0)-\(view.phase.rawValue)"
    }

    @ViewBuilder
    private func play(_ panel: PartyBoard.MiniPanel) -> some View {
        let mine = context.privateView.mini
        let send: (PartyBoard.Action) -> Void = { context.send($0) }
        let everyone = context.publicView.seats.map(\.id)
        switch panel.view {
        case let .crumbGrab(v)?:
            CrumbGrabView(view: v, players: context.players, me: context.me, send: send)
        case let .plateShove(v)?:
            PlateShoveView(view: v, players: context.players, me: context.me, send: send)
        case let .peaDodge(v)?:
            PeaDodgeView(view: v, players: context.players, me: context.me, send: send)
        case let .pancakeFlip(v)?:
            PancakeFlipView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case let .eggTimer(v)?:
            EggTimerView(view: v, mine: mine, everyone: everyone, players: context.players, me: context.me,
                         clock: clock, send: send)
        case let .iceCubeCurl(v)?:
            IceCubeCurlView(view: v, mine: mine, everyone: everyone, players: context.players, me: context.me, clock: clock,
                            send: send)
        case let .sprinkleCount(v)?:
            SprinkleCountView(view: v, mine: mine, everyone: everyone, players: context.players, me: context.me,
                              clock: clock, send: send)
        case let .shoppingList(v)?:
            ShoppingListView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case let .whiskRace(v)?:
            WhiskRaceView(view: v, players: context.players, me: context.me, clock: clock, send: send)
        case let .bubbleGum(v)?:
            BubbleGumView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case let .noodleTug(v)?:
            NoodleTugView(view: v, players: context.players, me: context.me, clock: clock, send: send)
        case let .cookieFlick(v)?:
            CookieFlickView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case let .icingTrace(v)?:
            IcingTraceView(view: v, mine: mine, players: context.players, me: context.me, send: send)
        case let .popcornPop(v)?:
            PopcornPopView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case let .spiceRack(v)?:
            SpiceRackView(view: v, mine: mine, players: context.players, me: context.me, clock: clock, send: send)
        case nil:
            ProgressView().controlSize(.large)
        }
    }
}

/// "Next up": symbol, name, how to play and the seconds until GO.
struct MinigameIntroCard: View {
    let kind: MinigameKind
    let number: Int
    let secs: Int
    @State private var appeared = false
    @State private var wiggle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Compact height (a phone held sideways): the card lays out side by side.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let tint = Color(paletteIndex: kind.paletteIndex)
        let ink = Color.readableText(onPaletteIndex: kind.paletteIndex)
        Group {
            if verticalSizeClass == .compact { wide(ink: ink) } else { tall(ink: ink) }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 24)
        .padding(.vertical, verticalSizeClass == .compact ? 18 : 36)
        .frame(maxWidth: verticalSizeClass == .compact ? 720 : 640)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                .fill(tint.gradient)
                .shadow(color: tint.opacity(0.45), radius: 24, y: 10)
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 2)
        }
        .scaleEffect(appeared ? 1 : 0.9)
        .frame(maxHeight: .infinity)
        .animation(.snappy, value: secs)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { appeared = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { wiggle = true }
        }
    }

    /// Sideways: the symbol on the left, the name, how to play and the 3-2-1 on the right.
    private func wide(ink: Color) -> some View {
        HStack(spacing: 24) {
            VStack(spacing: 12) {
                badge(ink: ink)
                symbol(ink: ink, size: 76)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(kind.title)
                    .font(.system(size: 36, weight: .black))
                    .foregroundStyle(ink)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(kind.howTo)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                if secs > 0 && secs <= 3 {
                    HStack(spacing: 14) {
                        Text("\(secs)")
                            .font(.system(size: 52, weight: .black))
                            .foregroundStyle(ink)
                            .contentTransition(.numericText(countsDown: true))
                        Text("Hands off until GO!")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(ink.opacity(0.85))
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func badge(ink: Color) -> some View {
        Text("MINIGAME \(number)")
            .font(.headline.weight(.heavy))
            .tracking(3)
            .foregroundStyle(ink.opacity(0.85))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(ink.opacity(0.15), in: .capsule)
            .fixedSize()
    }

    private func symbol(ink: Color, size: CGFloat) -> some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(ink)
            .scaleEffect(appeared ? 1 : 0.3)
            .rotationEffect(.degrees(wiggle ? 7 : -7))
            .accessibilityHidden(true)
    }

    private func tall(ink: Color) -> some View {
        VStack(spacing: 18) {
            badge(ink: ink)
            symbol(ink: ink, size: 104)
            Text(kind.title)
                .font(.system(size: 44, weight: .black))
                .foregroundStyle(ink)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(kind.howTo)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink.opacity(0.92))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if secs > 0 && secs <= 3 {
                Text("\(secs)")
                    .font(.system(size: 64, weight: .black))
                    .foregroundStyle(ink)
                    .contentTransition(.numericText(countsDown: true))
                    .transition(.scale.combined(with: .opacity))
                // A finger already down when the game appears isn't picked up by it: say so up front.
                Text("Hands off until GO!")
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(ink.opacity(0.85))
                    .transition(.opacity)
            }
        }
    }
}

/// Places, details and crumbs won.
struct MinigameResults: View {
    let panel: PartyBoard.MiniPanel
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Label(panel.kind.title, systemImage: panel.kind.symbol)
                    .font(.title.weight(.black))
                    .padding(.top, 8)
                GlassEffectContainer(spacing: 8) {
                    VStack(spacing: 8) {
                        ForEach(Array(panel.results.enumerated()), id: \.element.id) { index, line in
                            ResultRow(line: line, player: partyPlayer(line.player, in: players), isMe: line.player == me,
                                      delay: Double(index) * 0.1)
                        }
                    }
                }
            }
            .fontDesign(.rounded)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }
}

private struct ResultRow: View {
    let line: PartyBoard.MiniResultLine
    let player: PlayerInfo
    let isMe: Bool
    let delay: Double
    @State private var shown = false

    var body: some View {
        HStack(spacing: 12) {
            if let medal = StandingsFormatter.medal(forRank: line.place) {
                MedalView(medal, size: 26)
            } else {
                Text(StandingsFormatter.ordinal(line.place))
                    .font(.headline.weight(.heavy))
                    .frame(width: 30)
            }
            PlayerAvatarView(player: player, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "You" : player.name).font(.headline)
                Text(line.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Text("+\(line.crumbs)").font(.title3.weight(.heavy)).monospacedDigit()
                Image(systemName: "circle.grid.2x2.fill").foregroundStyle(PartyColors.crumb)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(isMe ? Glass.regular.tint(Color(player: player).opacity(0.35)) : Glass.regular,
                     in: .rect(cornerRadius: AppTheme.Radius.card))
        .opacity(shown ? 1 : 0)
        .offset(x: shown ? 0 : 40)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75).delay(delay)) { shown = true }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
