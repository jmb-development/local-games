#if os(iOS)
import SwiftUI
import GameCore

/// A catalog tile: big symbol, title, tagline, player range, minutes and age badge on a tinted rounded card.
struct GameCardView: View {
    let info: GameInfo

    var body: some View {
        let tint = AppTheme.color(for: info)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: info.symbol)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(tint.gradient)
                    .frame(height: 48)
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
                .font(.headline)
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
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .fill(tint.gradient.opacity(0.22))
        }
        .background {
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .fill(.background)
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.45), lineWidth: 1.5)
        }
        .contentShape(.rect(cornerRadius: AppTheme.cornerRadius))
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

/// Game details from the catalog with "Host this game", "vs Computer" and/or "Play solo".
struct GameDetailSheet: View {
    let game: AnyGame
    let onHost: () -> Void
    let onSolo: () -> Void
    let onComputer: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let info = game.info
        let tint = AppTheme.color(for: info)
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
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        if info.supportsMultiplayer {
                            Button(action: onHost) {
                                Label("Host this game", systemImage: "antenna.radiowaves.left.and.right")
                            }
                            .buttonStyle(.bigPrimary(tint: tint))
                        }
                        if info.supportsBots || info.supportsSolo {
                            HStack(spacing: 10) {
                                if info.supportsBots {
                                    Button(action: onComputer) {
                                        Label("vs Computer", systemImage: "cpu")
                                    }
                                    .buttonStyle(PrimaryButtonStyle(tint: Color(paletteIndex: 4)))
                                }
                                if info.supportsSolo {
                                    Button(action: onSolo) {
                                        Label("Play solo", systemImage: "person.fill")
                                    }
                                    .buttonStyle(info.supportsMultiplayer ? PrimaryButtonStyle(tint: Color(paletteIndex: 2))
                                                                          : PrimaryButtonStyle(tint: tint))
                                }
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
}
#endif
