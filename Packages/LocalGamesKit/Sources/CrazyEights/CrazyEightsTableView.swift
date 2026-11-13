#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The middle of the screen: whose turn it is on a crockery line, then the card table itself, a linen cloth on a
/// wooden kitchen table with the squared draw deck and the messy discard pile side by side, the chosen suit on a
/// coaster after an 8, what to match on a plate under the discard, and what just happened at the near edge.
/// What I can do now is said above my hand (`CrazyEightsView`), where I act. Cards size themselves to the room,
/// from an iPhone SE up.
struct CrazyEightsTableView: View {
    let context: GameViewContext<CrazyEights>
    /// True while my last move is on its way to the host; the draw pile stops taking taps.
    var isWaiting = false
    let onDraw: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: CrazyEights.PublicView { context.publicView }
    private var mine: CrazyEights.PrivateView { context.privateView }
    private var isMyTurn: Bool { view.currentPlayer == context.me }
    private var iWon: Bool { view.winner == context.me }
    private var myDeep: Color { Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 0) }

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            TurnLine(text: CrazyEightsPresentation.banner(view: view, me: context.me, name: { context.name($0) }),
                     isMyTurn: isMyTurn || iWon,
                     tint: myDeep,
                     systemImage: bannerSymbol,
                     player: view.winner == nil ? view.currentPlayer.flatMap { context.player($0) } : nil)
                .padding(.horizontal, AppTheme.Spacing.gutter)

            GeometryReader { geo in
                let size = Self.cardSize(for: geo.size)
                ZStack {
                    CardTableSurface(style: CrazyEightsLook.table)
                    cloth(cardSize: size)
                        .padding(CardTableSurface.clothInset + AppTheme.Spacing.s)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.xs)
        }
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs)
    }

    /// The pile card size for a table of `size`: as large as the cloth allows (both piles side by side, a tag under
    /// them and the event plate below), between 50 and 100 pt wide.
    ///
    /// Heights: pile footprint 1.14 h, tag 30 + 8, plate 42 (50 on two lines) + 12, cloth padding 2 x (7 + 12) = 38
    /// -> h <= (H - 136) / 1.14. Widths: two footprints of 1.24 w, 32 between, the suit coaster's overhang 22,
    /// padding 38 -> w <= (W - 92) / 2.48. An SE's table (about 359 x 220) gets 52 pt cards; a 6.3-inch phone's
    /// (about 377 x 330) about 87.
    static func cardSize(for size: CGSize) -> CardSize {
        let byHeight = (size.height - 136) / 1.14 / CardSize.aspectRatio
        let byWidth = (size.width - 92) / 2.48
        let width = Swift.min(100, Swift.max(50, Swift.min(byHeight, byWidth))).rounded(.down)
        return CardSize(width: width)
    }

    private func cloth(cardSize: CardSize) -> some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: AppTheme.Spacing.xxl) {
                drawPile(cardSize: cardSize)
                discardPile(cardSize: cardSize)
            }
            Spacer(minLength: 0)
            EventPlate(text: view.lastEvent, actor: view.lastActor.flatMap { context.player($0) })
        }
    }

    // MARK: Draw pile

    /// The squared deck. It is the button for drawing: its tag turns terracotta when drawing is the only move,
    /// and a card taken from it lifts off toward whoever drew it (down to my hand, up to the others).
    private func drawPile(cardSize: CardSize) -> some View {
        let canDraw = mine.canDraw && !isWaiting
        let isSuggested = mine.canDraw && mine.playable.isEmpty
        return Button(action: onDraw) {
            VStack(spacing: AppTheme.Spacing.xs) {
                CardPileView(count: view.drawPileCount, size: cardSize, scattered: false,
                             departureOffset: CGSize(width: 0, height: isMyTurn ? cardSize.height * 0.8 : -cardSize.height * 0.6))
                PileTag(isCallToAction: isSuggested && canDraw) {
                    Image(systemName: canDraw ? "hand.tap.fill" : "square.stack.fill")
                        .symbolEffect(.bounce, value: isSuggested && canDraw)
                    Text(canDraw ? "Draw" : "Deck")
                }
                .opacity(canDraw || !isMyTurn ? 1 : 0.7)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(!canDraw)
        .accessibilityLabel(Text(view.drawPileCount == 1 ? "Draw pile, 1 card" : "Draw pile, \(view.drawPileCount) cards"))
        .accessibilityHint(Text(canDraw ? "Draws one card" : "You can't draw right now"))
    }

    // MARK: Discard pile

    /// The messy discard pile. A card I play rises from my hand below and is set down on it; others' cards come
    /// from the players at the top. After an 8 the chosen suit sits on a coaster at its corner.
    private func discardPile(cardSize: CardSize) -> some View {
        let fromMe = view.lastActor == context.me
        let arrival = CGSize(width: 0, height: fromMe ? cardSize.height * 0.9 : -cardSize.height * 0.55)
        let showsSuit = view.topCard?.rank == .eight && view.currentSuit != nil && !view.isOver
        return VStack(spacing: AppTheme.Spacing.xs) {
            CardPileView(count: view.discardCount, top: view.topCard, size: cardSize, showsCount: false,
                         scattered: true, arrivalOffset: arrival)
                .overlay(alignment: .topTrailing) {
                    if showsSuit, let suit = view.currentSuit {
                        SuitToken(suit: suit, diameter: Swift.max(36, (cardSize.width * 0.5).rounded()))
                            .offset(x: 18, y: -10)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.scale(scale: 1.4).combined(with: .opacity))
                    }
                }
            matchTag
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.currentSuit)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: showsSuit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    /// "♥ or 9" under the discard pile; just the suit's name after an 8.
    @ViewBuilder
    private var matchTag: some View {
        if let suit = view.currentSuit, let top = view.topCard, !view.isOver {
            PileTag {
                Image(systemName: suit.systemImageName)
                    .foregroundStyle(suit.color)
                Text(top.rank == .eight ? suit.name : "or \(top.rank.short)")
                    .contentTransition(.opacity)
            }
            .transition(.opacity)
        } else {
            PileTag {
                Image(systemName: "rectangle.portrait.on.rectangle.portrait.fill")
                Text("Discard")
            }
        }
    }

    private var accessibilityText: String {
        guard let top = view.topCard else { return "Discard pile, empty" }
        var text = "Discard pile, top card \(top.name)."
        if view.suitWasChanged, let suit = view.currentSuit { text += " The suit is now \(suit.name)." }
        if let match = CrazyEightsPresentation.matchText(view: view) { text += " " + match + "." }
        return text
    }

    private var bannerSymbol: String {
        if view.winner != nil { return iWon ? "trophy.fill" : "crown.fill" }
        if view.isOver { return "flag.checkered" }
        return isMyTurn ? "hand.point.down.fill" : "hourglass"
    }
}
#endif
