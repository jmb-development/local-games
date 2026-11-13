#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The middle of the Cheat screen: whose turn it is on a crockery line, then the card table, a gingham linen
/// cloth on a wooden kitchen table. On it the messy face-down pile, the play being judged set apart on top of it
/// with its player's avatar, a place card naming the rank (with the challenge countdown on its corner while a play
/// is judged), and what just happened at the near edge. Calling Cheat, believing and playing are all in the hand
/// dock (`CheatView`), where my thumb is. When someone calls, the cards are turned over on a card above the table
/// (`ShowdownOverlay`).
struct CheatTableView: View {
    let context: GameViewContext<Cheat>
    let names: [PlayerID: String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: Cheat.PublicView { context.publicView }
    private var mine: Cheat.PrivateView { context.privateView }
    private var myDeep: Color { Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 0) }
    /// The play currently in its challenge window.
    private var judged: Cheat.LastPlay? { view.phase.challengeSeconds != nil ? view.lastPlay : nil }

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            TurnLine(text: CheatText.banner(view: view, me: context.me, names: names),
                     isMyTurn: isAboutMe,
                     tint: myDeep,
                     systemImage: bannerSymbol,
                     player: linePlayer)
                .padding(.horizontal, AppTheme.Spacing.gutter)

            GeometryReader { geo in
                let size = Self.cardSize(for: geo.size)
                ZStack {
                    CardTableSurface(style: CheatLook.table)
                    cloth(cardSize: size)
                        .padding(CardTableSurface.clothInset + AppTheme.Spacing.s)
                    if let showdown = view.phase.showdown {
                        ShowdownOverlay(showdown: showdown,
                                        claimed: view.lastPlay?.rank ?? view.currentRank,
                                        player: view.lastPlay.flatMap { context.player($0.player) },
                                        me: context.me,
                                        myColorIndex: context.player(context.me)?.colorIndex ?? 0,
                                        names: names,
                                        room: geo.size)
                            .id(view.lastPlay?.number ?? 0)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.scale(scale: 0.94).combined(with: .opacity)
                                            .combined(with: .offset(y: 12)))
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.xs)
        }
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.phase)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.lastPlay)
    }

    /// The pile card size for a table of `size`.
    ///
    /// Heights: pile footprint 1.14 h, tag 30 + 8, plate 42 (50 on two lines) + 12, cloth padding 38 -> h <=
    /// (H - 136) / 1.14. Widths: pile footprint 1.24 w, the judged play's offset 0.3 w and its avatar 16, the rank
    /// plate 1.1 w, 32 between, padding 38 -> w <= (W - 86) / 2.64. Between 44 and 92 pt wide.
    static func cardSize(for size: CGSize) -> CardSize {
        let byHeight = (size.height - 136) / 1.14 / CardSize.aspectRatio
        let byWidth = (size.width - 86) / 2.64
        return CardSize(width: Swift.min(92, Swift.max(44, Swift.min(byHeight, byWidth))).rounded(.down))
    }

    private func cloth(cardSize: CardSize) -> some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: AppTheme.Spacing.xxl) {
                pile(cardSize: cardSize)
                RankPlate(rank: view.currentRank, isClaim: judged != nil,
                          width: (cardSize.width * 1.1).rounded(), height: cardSize.height)
                    .overlay(alignment: .topTrailing) {
                        if let seconds = view.phase.challengeSeconds, let last = view.lastPlay {
                            ChallengeCountdown(seconds: seconds)
                                .id(last.number)
                                .offset(x: 16, y: -16)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
            }
            Spacer(minLength: 0)
            eventPlate
        }
    }

    // MARK: Pile

    /// The face-down pile, and on it the play being judged, set apart toward the near right. When nobody calls,
    /// those cards are squared into the pile (the pile's new top slides in from where they lay).
    private func pile(cardSize: CardSize) -> some View {
        let judgedCount = judged?.count ?? 0
        let base = Swift.max(0, view.pileCount - judgedCount)
        let apart = CGSize(width: (cardSize.width * 0.3).rounded(), height: (cardSize.height * 0.16).rounded())
        let fromMe = judged?.player == context.me
        let clusterArrival = CGSize(width: 0, height: fromMe ? cardSize.height * 0.9 : -cardSize.height * 0.6)
        return VStack(spacing: AppTheme.Spacing.xs) {
            ZStack {
                CardPileView(count: base, size: cardSize, showsCount: false, scattered: true, arrivalOffset: apart)
                if let judged {
                    ClaimCluster(count: judged.count, player: context.player(judged.player), size: cardSize)
                        .offset(apart)
                        .id(judged.number)
                        .transition(reduceMotion ? AnyTransition.opacity
                                    : AnyTransition.asymmetric(
                                        insertion: AnyTransition.offset(clusterArrival).combined(with: .opacity),
                                        removal: AnyTransition.offset(CGSize(width: -apart.width, height: -apart.height))
                                            .combined(with: .opacity)))
                }
            }
            PileTag {
                Image(systemName: "square.stack.3d.down.forward.fill")
                Text(view.pileCount == 0 ? "No pile" : "Pile \(view.pileCount)")
                    .contentTransition(.numericText(value: Double(view.pileCount)))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(pileLabel))
    }

    private var pileLabel: String {
        var text = "Pile, " + CheatText.cards(view.pileCount)
        if let judged { text += ". The last play, " + CheatText.cards(judged.count) + ", is being judged" }
        return text
    }

    // MARK: Event line

    /// While a play is judged, the claim with its player; otherwise what came of the last play.
    @ViewBuilder
    private var eventPlate: some View {
        if let judged {
            EventPlate(text: CheatText.lastPlay(judged, me: context.me, names: names),
                       actor: context.player(judged.player), wasCalled: judged.wasCalled)
        } else if let outcome = view.lastOutcome {
            EventPlate(text: outcome, actor: nil)
        } else if let last = view.lastPlay {
            EventPlate(text: CheatText.lastPlay(last, me: context.me, names: names),
                       actor: context.player(last.player), wasCalled: last.wasCalled)
        } else {
            EventPlate(text: "", actor: nil)
        }
    }

    // MARK: Turn line

    /// The line is painted in my colour when it is about me: my turn, my play judged, or my win.
    private var isAboutMe: Bool {
        switch view.phase {
        case .playing: return mine.isMyPlay
        case .challengeWindow: return view.lastPlay?.player == context.me
        case .showdown: return false
        case .finished: return view.winner == context.me
        }
    }

    /// Whose avatar sits in the line: the player choosing cards, or the one being judged.
    private var linePlayer: PlayerInfo? {
        switch view.phase {
        case .playing: return view.currentPlayer.flatMap { context.player($0) }
        case .challengeWindow, .showdown: return view.lastPlay.flatMap { context.player($0.player) }
        case .finished: return view.winner.flatMap { context.player($0) }
        }
    }

    private var bannerSymbol: String {
        switch view.phase {
        case .playing: return mine.isMyPlay ? "hand.point.down.fill" : "hourglass"
        case .challengeWindow: return "questionmark.bubble.fill"
        case .showdown: return "eye.fill"
        case .finished: return "trophy.fill"
        }
    }
}
#endif
