#if os(iOS)
import SwiftUI

/// Shown once, before the first Host or Join starts the radio: two phones with a wave between them, and a plain line a
/// grown-up can act on. Continue records that it was shown (`LocalNetworkPrimer`) and then runs `onContinue`, which
/// starts the radio, which is what makes iOS ask about the Local Network.
struct LocalNetworkPrimerView: View {
    /// What the player was about to do, for the button: "Start hosting" or "Find games".
    let continueTitle: String
    let onContinue: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Scrolls only when large text makes it taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
        .safeAreaBar(edge: .bottom) {
            Button {
                LocalNetworkPrimer.markShown()
                onContinue()
            } label: {
                Label(continueTitle, systemImage: "checkmark")
            }
            .buttonStyle(.bigPrimary)
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xs)
        }
    }

    private var content: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            PhonesIllustration(animated: !reduceMotion)
                .setDownEntrance()
            VStack(spacing: AppTheme.Spacing.s) {
                Text("Ask a grown-up to tap Allow")
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Next, your phone asks to find devices on your local network. Tap Allow so phones can find each other.")
                    .font(.title3)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("KTG only talks to phones close by. No internet needed.")
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .setDownEntrance(index: 1)
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }
}

/// Two phones on a cream saucer-like card with a wave between them. SF Symbols only (no bundled art). The wave
/// pulses gently unless Reduce Motion is on.
private struct PhonesIllustration: View {
    let animated: Bool

    var body: some View {
        HStack(spacing: AppTheme.Spacing.m) {
            phone(tint: AppTheme.Accent.terracotta)
            Image(systemName: "wave.3.right")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: animated)
            phone(tint: AppTheme.Accent.sage)
        }
        .padding(.horizontal, AppTheme.Spacing.xl)
        .padding(.vertical, AppTheme.Spacing.l)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .resting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Two phones finding each other"))
    }

    private func phone(tint: Color) -> some View {
        Image(systemName: "iphone")
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 64, weight: .regular))
            .foregroundStyle(tint)
    }
}

/// Local Network access looks denied: big, plain text and one big button that opens KTG's page in Settings, where
/// the Local Network switch is. Shown on the join screen and in the host's lobby (`LocalNetworkHelp.denied`).
struct LocalNetworkDeniedCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "wifi.exclamationmark", tint: AppTheme.Accent.tomato, size: 56)
                Text(LocalNetworkHelp.deniedTitle)
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(LocalNetworkHelp.deniedMessage)
                .font(.title3)
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Label("Open Settings", systemImage: "gear")
            }
            .buttonStyle(.bigPrimary)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .contain)
    }
}
#endif
