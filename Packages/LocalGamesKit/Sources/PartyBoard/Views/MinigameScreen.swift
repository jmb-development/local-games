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
    @Environment(\.gameOrientation) private var appliedOrientation

    var body: some View {
        let view = context.publicView
        Group {
            if let panel = view.mini {
                switch view.phase {
                case .miniIntro:
                    MinigameIntroCard(kind: panel.kind, number: panel.seq, secs: view.secs ?? 0)
                        .padding(16)
                        // Landscape: clear of the app's Leave capsule in the top-leading corner.
                        // (The applied orientation, not the size class: an iPad is never vertically compact.)
                        .padding(.top, appliedOrientation.isLandscape ? GameChrome.landscapeCorner.height - 16 : 0)
                case .miniPlay:
                    if panel.kind.prefersLandscape {
                        play(panel)
                    } else {
                        // The upright games were laid out for a phone's width: on an iPad they keep to a readable
                        // column (pads, buttons and score rows don't stretch across 1000 pt; no change on a phone).
                        play(panel)
                            .readableColumn()
                    }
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

/// "Next up": a cream card set down on the table with the game's symbol on a saucer, its name (the screen's one
/// serif moment), how to play, and the 3-2-1. The game's colour shows only in its symbol and a rim band along the
/// card's foot (docs/ART_DIRECTION.md 2b, 5).
struct MinigameIntroCard: View {
    let kind: MinigameKind
    let number: Int
    let secs: Int
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Compact height (a phone held sideways): the card lays out side by side.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let tint = Color(buttonPaletteIndex: kind.paletteIndex)
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
        Group {
            if verticalSizeClass == .compact { wide(tint: tint) } else { tall(tint: tint) }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, 24)
        .padding(.top, verticalSizeClass == .compact ? 18 : 32)
        .padding(.bottom, verticalSizeClass == .compact ? 22 : 38)
        .frame(maxWidth: verticalSizeClass == .compact ? 720 : 560)
        .background(AppTheme.Surface.card, in: shape)
        .overlay(alignment: .bottom) {
            // The game's colour as a rim band along the foot, inside the card's curve.
            Rectangle()
                .fill(tint)
                .frame(height: 8)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.lifted)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.94)
        .offset(y: appeared || reduceMotion ? 0 : 12)
        .opacity(appeared ? 1 : 0)
        .frame(maxHeight: .infinity)
        .animation(.snappy, value: secs)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)) { appeared = true }
        }
    }

    /// Sideways: the symbol on the left, the name, how to play and the 3-2-1 on the right.
    private func wide(tint: Color) -> some View {
        HStack(spacing: 24) {
            VStack(spacing: 12) {
                eyebrow
                SaucerTile(systemImage: kind.symbol, tint: tint, size: 88)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(kind.title)
                    .textRole(.display)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text(kind.howTo)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if secs > 0 && secs <= 3 {
                    HStack(spacing: 14) {
                        CountdownNumeral("\(secs)")
                            .scaleEffect(0.6)
                            .frame(width: 60, height: 64)
                        handsOff
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var eyebrow: some View {
        Text("Minigame \(number)")
            .textRole(.eyebrow)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AppTheme.Surface.oat, in: .capsule)
            .fixedSize()
    }

    /// A finger already down when the game appears isn't picked up by it: say so up front.
    private var handsOff: some View {
        Label("Hands off until Go", systemImage: "hand.raised.fill")
            .font(.headline.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.secondary)
    }

    private func tall(tint: Color) -> some View {
        VStack(spacing: 16) {
            eyebrow
            SaucerTile(systemImage: kind.symbol, tint: tint, size: 104)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.6)
            Text(kind.title)
                .textRole(.display)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .lineLimit(2)
            Text(kind.howTo)
                .font(.title3.weight(.medium))
                .foregroundStyle(AppTheme.Ink.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if secs > 0 && secs <= 3 {
                CountdownNumeral("\(secs)")
                    .transition(.scale.combined(with: .opacity))
                handsOff
                    .transition(.opacity)
            }
        }
    }
}

/// Places, details and crumbs won: solid cream rows set down last place first, the winner last.
struct MinigameResults: View {
    let panel: PartyBoard.MiniPanel
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.xs) {
                HStack(spacing: AppTheme.Spacing.s) {
                    SaucerTile(systemImage: panel.kind.symbol, tint: Color(buttonPaletteIndex: panel.kind.paletteIndex),
                               size: 44)
                    Text(panel.kind.title)
                        .textRole(.displaySmall)
                        .foregroundStyle(AppTheme.Ink.primary)
                }
                .padding(.vertical, AppTheme.Spacing.xs)
                let count = panel.results.count
                ForEach(Array(panel.results.enumerated()), id: \.element.id) { index, line in
                    ResultRow(line: line, player: partyPlayer(line.player, in: players), isMe: line.player == me,
                              delay: Double(count - 1 - index) * 0.15)
                }
            }
            .fontDesign(.rounded)
            .padding(.vertical, 8)
            // On an iPad the rows keep to a card's width (no change on a phone).
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
        HStack(spacing: 12) {
            if let medal = StandingsFormatter.medal(forRank: line.place) {
                MedalView(medal, size: 26)
            } else {
                Text(StandingsFormatter.ordinal(line.place))
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .frame(width: 30)
            }
            PlayerAvatarView(player: player, size: 40)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "You" : player.name).textRole(.cardTitle)
                Text(line.detail).font(.subheadline).foregroundStyle(AppTheme.Ink.secondary)
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Text("+\(line.crumbs)").font(.title3.weight(.heavy)).monospacedDigit()
                Image(systemName: "circle.grid.2x2.fill").foregroundStyle(PartyColors.crumb)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(line.crumbs) crumbs"))
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(line.place == 1 ? AppTheme.Surface.raised : AppTheme.Surface.card, in: shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .overlay(alignment: .leading) {
            if line.place == 1 {
                Capsule().fill(AppTheme.Accent.butter).frame(width: 4).padding(.vertical, 10).padding(.leading, 4)
            }
        }
        .elevation(.resting)
        .selectionOutline(isMe ? Color(buttonPaletteIndex: player.colorIndex) : nil, radius: AppTheme.Radius.tile)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 12)
        .onAppear {
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(delay)) { shown = true }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
