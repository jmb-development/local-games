#if os(iOS)
import SwiftUI
import GameCore

/// A game on Home: a box lid for a featured game (`BoxLid`), a box spine on the shelf for the rest (`BoxSpine`).
struct GameCardView: View {
    let info: GameInfo
    /// Featured games (Home's front row) are box lids with their art.
    var featured = false

    var body: some View {
        if featured {
            BoxLid(info: info)
        } else {
            BoxSpine(info: info)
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
                        .font(compact ? Font.ktg(.callout) : Font.ktg(.title3, weight: .bold))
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

    /// A bold heading, like a section of a rule leaflet.
    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .textRole(.cardTitle)
            .foregroundStyle(AppTheme.Ink.primary)
            .accessibilityAddTraits(.isHeader)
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
                    .font(.ktg(.body))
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
    /// Starts the game's Learn lesson; `nil` for a game without one.
    var onLearn: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    private var isInCall: Bool { sharePlay?.isInCall == true }

    var body: some View {
        let info = game.info
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.m) {
                    // The game's box art, as on its lid on Home, so the sheet reads as that box opened up.
                    BoxArt(info: info)
                        .frame(height: 170)
                        .frame(maxWidth: .infinity)
                        .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
                        .padding(.top, AppTheme.Spacing.xs)
                    VStack(spacing: AppTheme.Spacing.xs) {
                        Text(info.title)
                            .textRole(.display)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .multilineTextAlignment(.center)
                        Text(info.tagline)
                            .font(.ktg(.body))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let onLearn {
                        learnCard(info, action: onLearn)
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

    /// Learn: a step-by-step lesson on this phone, for anyone who'd rather try the controls than read the rules.
    private func learnCard(_ info: GameInfo, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.s) {
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.Accent.sage, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Learn to play")
                        .font(.ktgDisplay(.headline))
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text(info.botSupport != nil
                         ? "Try each control step by step, on your own against the computer."
                         : "Try a pretend round step by step, on your own.")
                        .font(.ktg(.subheadline))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .accessibilityHidden(true)
            }
            .padding(AppTheme.Spacing.s)
            .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.card, style: .continuous))
            .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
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
        .font(.ktg(.subheadline))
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

/// The detail sheet's lead action is the box-red printed button; every other action is the paper one.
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
