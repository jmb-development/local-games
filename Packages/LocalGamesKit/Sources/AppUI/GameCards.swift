#if os(iOS)
import SwiftUI
import GameCore

/// A catalog tile in the Warm Kitchen style: a cream crockery card (hairline, glaze, resting shadow) with the
/// game's symbol on a saucer, its title, a two-line tagline and meta pills on oat. The game's colour appears only
/// in its symbol and a 4 pt rim band along the bottom edge. Featured cards (Home's front row) set the saucer on an
/// oat placemat and use the serif title.
struct GameCardView: View {
    let info: GameInfo
    /// Featured cards (Home's top row) are taller, with a bigger saucer and a serif title.
    var featured = false

    var body: some View {
        let tint = AppTheme.color(for: info)
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: featured ? AppTheme.Spacing.s : AppTheme.Spacing.xs) {
            if featured {
                placemat(tint: tint)
            } else {
                HStack(alignment: .top) {
                    SaucerTile(systemImage: info.symbol, tint: tint, size: 56)
                    Spacer(minLength: AppTheme.Spacing.xxs)
                    cornerBadges
                }
                .padding(.bottom, AppTheme.Spacing.xxs)
            }
            Text(info.title)
                .modifier(CardTitleStyle(featured: featured))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            // Whole: two lines cut most taglines off in the phone's two-column grid (issue 76). The grid row grows
            // to its tallest card.
            Text(info.tagline)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.xxs) { meta }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) { meta }
            }
        }
        .padding(featured ? AppTheme.Spacing.s : AppTheme.Spacing.m)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, minHeight: featured ? 296 : 196, alignment: .topLeading)
        .background(AppTheme.Surface.card, in: shape)
        // The game's colour as a 4 pt rim band along the bottom edge, clipped to the card's curve.
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(tint)
                .frame(height: 4)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .clipShape(shape)
        .glazeFinish(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.resting)
        .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(info.title). \(info.tagline). \(info.playersText), \(info.minutesText), ages \(info.ageText)"
                                 + (info.supportsBots ? ". Play against the computer" : "")))
        .accessibilityAddTraits(.isButton)
    }

    /// The featured card's top: the saucer set down on a wooden board (a toy on a real table), with a contact
    /// shadow under it and the badges in the board's corner. The board's grain is seeded by the game, so each card
    /// has its own board.
    private func placemat(tint: Color) -> some View {
        ZStack(alignment: .topTrailing) {
            SaucerTile(systemImage: info.symbol, tint: tint, size: 84)
                .contactShadow(width: 84)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            cornerBadges
                .padding(AppTheme.Spacing.xs)
        }
        .frame(height: 132)
        .background { WoodBoard(seed: info.boardSeed) }
    }

    /// Computer-player and age badges, top-trailing.
    private var cornerBadges: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            if info.supportsBots {
                Image(systemName: "cpu")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .frame(width: 24, height: 24)
                    .background(featured ? AppTheme.Surface.card : AppTheme.Surface.oat, in: .circle)
                    .accessibilityHidden(true)
            }
            Text(info.ageText)
                .textRole(.badge)
                .foregroundStyle(AppTheme.Ink.secondary)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .frame(minHeight: 24)
                .background(featured ? AppTheme.Surface.card : AppTheme.Surface.oat, in: .capsule)
        }
    }

    @ViewBuilder
    private var meta: some View {
        InfoPill(text: info.playersShortText, systemImage: "person.2.fill")
        InfoPill(text: info.minutesText, systemImage: "clock.fill")
    }
}

/// Serif `.title3` for featured cards, rounded bold `.headline` for grid cards.
private struct CardTitleStyle: ViewModifier {
    let featured: Bool
    func body(content: Content) -> some View {
        if featured {
            content.textRole(.displaySmall)
        } else {
            content.textRole(.cardTitle).lineLimit(2)
        }
    }
}

/// A game's quick start: one row per step, the step's symbol in the game's colour beside a short line. `compact`
/// is the lobby's smaller version under the tagline; the full size leads the "How to play" sheet. Each row reads
/// as one VoiceOver element, and lines wrap at any text size.
struct QuickStartList: View {
    let steps: [QuickStep]
    let tint: Color
    var compact = false
    @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 30
    @ScaledMetric(relativeTo: .callout) private var compactIconWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? AppTheme.Spacing.xxs : AppTheme.Spacing.s) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s) {
                    Image(systemName: step.symbol)
                        .font(compact ? Font.callout.weight(.semibold) : Font.title3.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: compact ? compactIconWidth : iconWidth)
                        .accessibilityHidden(true)
                    Text(step.text)
                        .font(compact ? Font.callout : Font.system(.title3, design: .rounded, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Rules paragraphs with the game's facts. Used by the detail sheet and the in-game "How to play" sheet. A game
/// with a quick start shows those three lines first, under "Quick start", and the paragraphs under "All the rules".
struct RulesContent: View {
    let info: GameInfo

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) { facts }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) { facts }
            }
            if !info.quickStart.isEmpty {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    heading("Quick start")
                    QuickStartList(steps: info.quickStart, tint: AppTheme.color(for: info))
                }
                .padding(AppTheme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            }
            if info.quickStart.isEmpty {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    heading("How to play")
                    paragraphs
                }
                .padding(AppTheme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            } else {
                // The quick start says enough to begin; the full rules wait behind a tap so the sheet isn't a wall
                // of text (issue 76).
                DisclosureGroup(isExpanded: $showsAllRules) {
                    paragraphs
                        .padding(.top, AppTheme.Spacing.s)
                } label: {
                    heading("All the rules")
                }
                .tint(AppTheme.Ink.secondary)
                .padding(AppTheme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @State private var showsAllRules = false

    private var paragraphs: some View { RulesParagraphs(info: info) }

    /// An eyebrow heading with the tea-towel rule beside it.
    private func heading(_ title: LocalizedStringKey) -> some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
            Text(title)
                .textRole(.eyebrow)
                .accessibilityAddTraits(.isHeader)
            TeaTowelRule(width: 28)
        }
    }

    @ViewBuilder
    private var facts: some View {
        InfoPill(text: info.playersText, systemImage: "person.2.fill")
        InfoPill(text: info.minutesText, systemImage: "clock.fill")
        InfoPill(text: "Ages \(info.ageText)", systemImage: "figure.and.child.holdinghands")
        if info.supportsBots {
            InfoPill(text: "Computer", systemImage: "cpu")
        }
    }
}

/// A game's full rules as body paragraphs (the "All the rules" text).
struct RulesParagraphs: View {
    let info: GameInfo

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ForEach(Array(info.rulesParagraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.body)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "How to play" sheet shown from inside a game. With `onShowHints` (the game has first-time hints), a "Show hints
/// again" button under the rules starts them over and closes the sheet.
struct RulesSheet: View {
    let info: GameInfo
    var onShowHints: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
                    GameSummaryRow(info: info, saucerSize: 48, showsPills: false)
                    RulesContent(info: info)
                    if let onShowHints {
                        Button {
                            onShowHints()
                            dismiss()
                        } label: {
                            Label("Show hints again", systemImage: "lightbulb")
                        }
                        .buttonStyle(.capsuleSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, AppTheme.Spacing.xs)
                        .accessibilityHint(Text("Shows the short tips about the controls again during this game"))
                    }
                }
                .padding(AppTheme.Spacing.l)
                // A sheet can be wide on an iPad (or full screen in a big Stage Manager window): keep the rules in a
                // readable column. No change on a phone.
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            }
            .background { AppBackground() }
            .navigationTitle("How to play")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .shellSheetSizing([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Game details from the catalog. On a FaceTime call the main button is "Play on FaceTime" (starts SharePlay
/// for everyone on the call straight away) with "Host for phones nearby" under it; otherwise "Host this game".
/// "Computer" and/or "Play solo" sit below. Only the first action is tinted; the rest are untinted glass.
struct GameDetailSheet: View {
    let game: AnyGame
    let onHost: () -> Void
    let onSolo: () -> Void
    let onComputer: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    private var isInCall: Bool { sharePlay?.isInCall == true }

    var body: some View {
        let info = game.info
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.m) {
                    // The same wooden board as the game's featured card, so the sheet reads as that card opened up.
                    SaucerTile(systemImage: info.symbol, tint: AppTheme.color(for: info), size: 104)
                        .contactShadow(width: 104)
                        .frame(maxWidth: .infinity)
                        .frame(height: 160)
                        .background {
                            WoodBoard(seed: info.boardSeed,
                                      cornerRadius: AppTheme.Radius.card)
                        }
                        .elevation(.resting)
                        .padding(.top, AppTheme.Spacing.xs)
                    VStack(spacing: AppTheme.Spacing.xs) {
                        Text(info.title)
                            .textRole(.display)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .multilineTextAlignment(.center)
                        Text(info.tagline)
                            .font(.body)
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if info.supportsMultiplayer {
                        howToStart(info)
                    }
                    RulesContent(info: info)
                        .padding(.top, AppTheme.Spacing.xs)
                }
                .padding(.horizontal, AppTheme.Spacing.l)
                .padding(.bottom, AppTheme.Spacing.l)
                // A readable column when the sheet is wide (an iPad); no change on a phone.
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            }
            .background { AppBackground() }
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaBar(edge: .bottom) { actionBar(info) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .shellSheetSizing()
        .presentationDragIndicator(.visible)
    }

    /// One line on how the others get in, so the host knows what to tell them.
    private func howToStart(_ info: GameInfo) -> some View {
        Label {
            Text(isInCall
                 ? "Everyone on your call gets a prompt to join. Each person needs KTG."
                 : "Friends nearby open KTG and tap Join. On a phone or FaceTime call, everyone can join from the call.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isInCall ? "shareplay" : "person.2.fill")
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .font(.subheadline)
        .foregroundStyle(AppTheme.Ink.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppTheme.Spacing.s)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
    }

    /// The actions, most likely first. The first one is tinted; the others are secondary.
    private enum Action: Hashable { case faceTime, host, computer, solo }

    private func actions(_ info: GameInfo) -> [Action] {
        var list: [Action] = []
        if info.supportsMultiplayer {
            if isInCall { list.append(.faceTime) }
            list.append(.host)
        }
        if info.supportsBots { list.append(.computer) }
        if info.supportsSolo { list.append(.solo) }
        return list
    }

    private func actionBar(_ info: GameInfo) -> some View {
        let list = actions(info)
        let lead = list.first
        // Host (and FaceTime) take full-width rows; Computer and Play solo share a row when they fit.
        let full = list.filter { $0 == .faceTime || $0 == .host }
        let offline = list.filter { $0 == .computer || $0 == .solo }
        return GlassEffectContainer(spacing: AppTheme.Spacing.s) {
            VStack(spacing: AppTheme.Spacing.s) {
                ForEach(full, id: \.self) { action in button(action, primary: action == lead) }
                if !offline.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AppTheme.Spacing.s) {
                            ForEach(offline, id: \.self) { action in button(action, primary: action == lead) }
                        }
                        VStack(spacing: AppTheme.Spacing.s) {
                            ForEach(offline, id: \.self) { action in button(action, primary: action == lead) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
        // The buttons stay in the content's column on a wide sheet rather than stretching edge to edge.
        .readableColumn(maxWidth: ScreenLayout.sheetWidth)
    }

    @ViewBuilder
    private func button(_ action: Action, primary: Bool) -> some View {
        switch action {
        case .faceTime:
            Button {
                // Close first, so the lobby can open full screen when SharePlay starts.
                dismiss()
                Task { await sharePlay?.startOnCall(gameID: game.id) }
            } label: {
                Label("Play on the call", systemImage: "shareplay")
            }
            .buttonStyle(.bigPrimary(tint: AppTheme.Accent.sage))
            .disabled(sharePlay?.isStarting == true)
        case .host:
            Button(action: onHost) {
                Label(isInCall ? "Host for players nearby" : "Host this game",
                      systemImage: "antenna.radiowaves.left.and.right")
            }
            .modifier(LeadButtonStyle(primary: primary))
        case .computer:
            Button(action: onComputer) {
                Label("Computer", systemImage: "cpu")
            }
            .modifier(LeadButtonStyle(primary: primary))
            .accessibilityLabel(Text("Play against the computer"))
        case .solo:
            Button(action: onSolo) {
                Label("Play solo", systemImage: "person.fill")
            }
            .modifier(LeadButtonStyle(primary: primary))
        }
    }
}

/// The detail sheet's lead action is tinted terracotta glass; every other action is untinted glass.
private struct LeadButtonStyle: ViewModifier {
    let primary: Bool

    func body(content: Content) -> some View {
        if primary {
            content.buttonStyle(.bigPrimary)
        } else {
            content.buttonStyle(.bigSecondary)
        }
    }
}
#endif
