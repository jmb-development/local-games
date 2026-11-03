#if os(iOS)
import SwiftUI
import GameCore

/// A catalog tile: big symbol, title, tagline, player range, minutes and age badge on a tinted rounded card.
struct GameCardView: View {
    let info: GameInfo
    /// Featured cards (Home's top row) are taller with a bigger symbol.
    var featured = false

    var body: some View {
        let tint = AppTheme.color(for: info)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: info.symbol)
                    .font(.system(size: featured ? 52 : 38, weight: .semibold))
                    .foregroundStyle(tint.gradient)
                    .frame(height: featured ? 64 : 48)
                    .accessibilityHidden(true)
                Spacer(minLength: 4)
                if info.supportsBots {
                    Image(systemName: "cpu")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                        .padding(5)
                        .background(tint.opacity(0.15), in: .circle)
                        .accessibilityHidden(true)
                }
                InfoPill(text: info.ageText, tint: tint)
            }
            Text(info.title)
                .font(featured ? .title3.weight(.bold) : .headline)
                .fontDesign(.rounded)
                .lineLimit(2)
            Text(info.tagline)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { badges }
                VStack(alignment: .leading, spacing: 4) { badges }
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, minHeight: featured ? 230 : 200, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .fill(tint.gradient.opacity(0.22))
        }
        .background {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .fill(.background)
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .strokeBorder(tint.opacity(0.45), lineWidth: 1.5)
        }
        .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(info.title). \(info.tagline). \(info.playersText), \(info.minutesText), ages \(info.ageText)"
                                 + (info.supportsBots ? ". Play against the computer" : "")))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var badges: some View {
        InfoPill(text: info.playersShortText, systemImage: "person.2.fill")
        InfoPill(text: info.minutesText, systemImage: "clock.fill")
    }
}

/// Rules paragraphs with the game's facts. Used by the detail sheet and the in-game "How to play" sheet.
struct RulesContent: View {
    let info: GameInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                InfoPill(text: info.playersText, systemImage: "person.2.fill")
                InfoPill(text: info.minutesText, systemImage: "clock.fill")
                InfoPill(text: "Ages \(info.ageText)", systemImage: "face.smiling")
            }
            Text("How to play")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .padding(.top, 4)
            ForEach(Array(info.rulesParagraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "How to play" sheet shown from inside a game.
struct RulesSheet: View {
    let info: GameInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                RulesContent(info: info).padding(20)
            }
            .navigationTitle(info.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Game details from the catalog. On a FaceTime call the main button is "Play on FaceTime" (starts SharePlay
/// for everyone on the call straight away) with "Host for phones nearby" under it; otherwise "Host this game".
/// "Computer" and/or "Play solo" sit below.
struct GameDetailSheet: View {
    let game: AnyGame
    let onHost: () -> Void
    let onSolo: () -> Void
    let onComputer: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    var body: some View {
        let info = game.info
        let tint = AppTheme.color(for: info)
        // Deeper fill for buttons so their labels stay readable; the bright accent is for the icon.
        let buttonTint = AppTheme.buttonColor(for: info)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: info.symbol)
                        .font(.system(size: 60, weight: .semibold))
                        .foregroundStyle(tint.gradient)
                        .frame(width: 128, height: 128)
                        .background(tint.gradient.opacity(0.25), in: .circle)
                        .accessibilityHidden(true)
                    Text(info.title)
                        .font(.largeTitle.weight(.heavy))
                        .fontDesign(.rounded)
                        .multilineTextAlignment(.center)
                    Text(info.tagline)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    RulesContent(info: info)
                        .padding(.top, 8)
                }
                .padding(20)
            }
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaBar(edge: .bottom) {
                GlassEffectContainer(spacing: 12) {
                    VStack(spacing: 12) {
                        if info.supportsMultiplayer {
                            if let sharePlay, sharePlay.isInCall {
                                Button {
                                    // Close first, so the lobby can open full screen when SharePlay starts.
                                    dismiss()
                                    Task { await sharePlay.startOnCall(gameID: game.id) }
                                } label: {
                                    Label("Play on FaceTime", systemImage: "shareplay")
                                }
                                .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
                                .disabled(sharePlay.isStarting)
                                Button(action: onHost) {
                                    Label("Host for phones nearby", systemImage: "antenna.radiowaves.left.and.right")
                                }
                                .buttonStyle(.bigSecondary)
                            } else {
                                Button(action: onHost) {
                                    Label("Host this game", systemImage: "antenna.radiowaves.left.and.right")
                                }
                                .buttonStyle(.bigPrimary(tint: buttonTint))
                            }
                        }
                        if info.supportsBots || info.supportsSolo {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) { offlineButtons(info: info, tint: buttonTint) }
                                VStack(spacing: 12) { offlineButtons(info: info, tint: buttonTint) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    /// On a call the FaceTime button leads, so the offline choices step back to secondary buttons.
    private var offlineIsSecondary: Bool { sharePlay?.isInCall == true && game.info.supportsMultiplayer }

    @ViewBuilder
    private func offlineButtons(info: GameInfo, tint: Color) -> some View {
        if info.supportsBots {
            Button(action: onComputer) {
                Label("Computer", systemImage: "cpu")
            }
            .modifier(OfflineButtonStyle(secondary: offlineIsSecondary, tint: Color(buttonPaletteIndex: 4)))
            .accessibilityLabel(Text("Play against the computer"))
        }
        if info.supportsSolo {
            Button(action: onSolo) {
                Label("Play solo", systemImage: "person.fill")
            }
            .modifier(OfflineButtonStyle(secondary: offlineIsSecondary,
                                         tint: info.supportsMultiplayer ? Color(buttonPaletteIndex: 2) : tint))
        }
    }
}

/// The detail sheet's Computer / Play solo style: filled with `tint`, or the secondary style while on a call.
private struct OfflineButtonStyle: ViewModifier {
    let secondary: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if secondary {
            content.buttonStyle(.bigSecondary)
        } else {
            content.buttonStyle(PrimaryButtonStyle(tint: tint))
        }
    }
}
#endif
