#if os(iOS)
import SwiftUI
import GameCore

/// The first-launch intro: `Onboarding.introCards` as swipeable pages, each a small drawn scene on a printed panel
/// over a Bricolage title and one or two plain lines, with page dots, Next / Let's play, and Skip. Opens once by itself
/// (Home, `Onboarding.launchStep`) and any time from Home's "?" button. Copy lives in `Onboarding`.
struct IntroSheet: View {
    /// Symbols and tints of a few real games, drawn on the last card.
    let games: [GameInfo]
    @State private var page = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let cards = Onboarding.introCards
    private var isLast: Bool { page >= cards.count - 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: AppTheme.Spacing.m) {
                TabView(selection: $page) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        IntroCardPage(card: card, games: games, isCurrent: page == index,
                                      position: index + 1, count: cards.count)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                IntroPageDots(count: cards.count, current: page)
                VStack(spacing: AppTheme.Spacing.s) {
                    Button(isLast ? "Let's play" : "Next") {
                        if isLast {
                            dismiss()
                        } else {
                            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion)) {
                                page += 1
                            }
                        }
                    }
                    .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.boxRed, label: AppTheme.Label.onBoxRed, fullWidth: true))
                    .contentTransition(.opacity)
                    // Both phones need the app: the share sits right under the last card's line saying so.
                    if isLast {
                        InviteShareButton(fullWidth: true)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, AppTheme.Spacing.l)
                .padding(.bottom, AppTheme.Spacing.m)
                .readableColumn(maxWidth: 420)
            }
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: isLast)
            .background { AppBackground() }
            .navigationTitle("How KTG works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !isLast {
                        Button("Skip") { dismiss() }
                            .accessibilityHint(Text("Closes the introduction"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isLast { Button("Done") { dismiss() } }
                }
            }
        }
        .shellSheetSizing()
        .sensoryFeedback(.selection, trigger: page)
    }
}

/// One page: the card's scene, then its title and text, centred in a readable column. Scrolls at large text sizes.
private struct IntroCardPage: View {
    let card: IntroCard
    let games: [GameInfo]
    let isCurrent: Bool
    let position: Int
    let count: Int
    @ScaledMetric(relativeTo: .title) private var boardHeight: CGFloat = 190

    var body: some View {
        GeometryReader { proxy in
        ScrollView {
            VStack(spacing: AppTheme.Spacing.l) {
                IntroScene(cardID: card.id, games: games, isCurrent: isCurrent)
                    .frame(maxWidth: .infinity)
                    .frame(height: min(boardHeight, 260))
                    .background { BoxPalette.introPanels[(position - 1) % BoxPalette.introPanels.count].color }
                    .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
                    .accessibilityHidden(true)
                VStack(spacing: AppTheme.Spacing.s) {
                    Text("\(position) of \(count)")
                        .textRole(.eyebrow)
                    Text(card.title)
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(card.text)
                        .font(.ktg(.body))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.l)
            .readableColumn(maxWidth: 460)
            // Centred in the page when it fits (no empty half under the text on a tall phone); scrolls when not.
            .frame(minHeight: proxy.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The drawn scene on each card. Pieces set down one after another each time the page comes into view (a fade
/// under Reduce Motion), and the host's antenna pulses while its page shows (still under Reduce Motion).
private struct IntroScene: View {
    let cardID: String
    let games: [GameInfo]
    let isCurrent: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch cardID {
            case "host": hostScene
            case "where": whereScene
            default: playScene
            }
        }
        // A new identity whenever the page becomes current, so the entrance plays again on each visit.
        .id(isCurrent)
    }

    /// The host's saucer in the middle, three friends setting down around it.
    private var hostScene: some View {
        HStack(spacing: AppTheme.Spacing.m) {
            friend(index: 0, colour: 1)
            SaucerTile(systemImage: "antenna.radiowaves.left.and.right", tint: AppTheme.Accent.boxRed, size: 84)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: isCurrent && !reduceMotion)
                .setDownEntrance(index: 0)
            VStack(spacing: AppTheme.Spacing.s) {
                friend(index: 2, colour: 4)
                friend(index: 3, colour: 6)
            }
        }
    }

    private func friend(index: Int, colour: Int) -> some View {
        SaucerTile(systemImage: PlayerTint.markSymbol(forIndex: colour), tint: Color(adaptivePaletteIndex: colour),
                   size: 46)
            .setDownEntrance(index: index, delay: 0.15)
    }

    /// Two ways: together at a table, or on a call.
    private var whereScene: some View {
        HStack(spacing: AppTheme.Spacing.xl) {
            way(symbol: "person.2.fill", tint: AppTheme.Accent.sage, label: "Same room", index: 0)
            way(symbol: "video.fill", tint: AppTheme.Accent.boxRed, label: "On a call", index: 1)
        }
    }

    private func way(symbol: String, tint: Color, label: String, index: Int) -> some View {
        VStack(spacing: AppTheme.Spacing.s) {
            SaucerTile(systemImage: symbol, tint: tint, size: 72)
            Text(label)
                .font(.ktg(.subheadline, weight: .bold))
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .background(AppTheme.Surface.card, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                        .strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .setDownEntrance(index: index, delay: 0.1)
    }

    /// A few of the real games' boxes, set down in a row, the middle one biggest.
    private var playScene: some View {
        HStack(spacing: AppTheme.Spacing.m) {
            ForEach(Array(games.prefix(3).enumerated()), id: \.element.id) { index, game in
                let side: CGFloat = index == 1 ? 96 : 72
                BoxArt(info: game)
                    .frame(width: side, height: side)
                    .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
                    .setDownEntrance(index: index, delay: 0.1)
            }
        }
    }
}

/// Which page is showing: one dot per page, the current one a longer box-red bar. Reads as "Page 2 of 3".
private struct IntroPageDots: View {
    let count: Int
    let current: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(i == current ? AppTheme.Accent.boxRed : AppTheme.Ink.tertiary.opacity(0.5))
                    .frame(width: i == current ? 22 : 8, height: 8)
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: current)
        .accessibilityElement()
        .accessibilityLabel(Text("Page \(current + 1) of \(count)"))
    }
}

/// Home's "?" in the top bar: a printed paper square (36 pt in a 44 pt target) that opens the intro again. Put it
/// in a toolbar item with `.sharedBackgroundVisibility(.hidden)` so the bar's glass doesn't double it.
struct IntroHelpButton: View {
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 36

    var body: some View {
        Button(action: action) {
            Image(systemName: "questionmark")
                .font(.ktgDisplay(.body))
                .foregroundStyle(AppTheme.Ink.primary)
                .frame(width: side, height: side)
                .printedChrome()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("How KTG works"))
        .accessibilityHint(Text("Shows the introduction again"))
    }
}

#Preview("Intro") {
    Color.clear.sheet(isPresented: .constant(true)) {
        IntroSheet(games: [])
    }
}
#endif
