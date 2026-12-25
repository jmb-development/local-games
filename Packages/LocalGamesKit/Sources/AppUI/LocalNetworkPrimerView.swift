#if os(iOS)
import Networking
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
            // Under the 520 pt text column on an iPad, not stretched edge to edge. No change on a phone.
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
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
                Text("Next, KTG asks to find devices on your local network. Tap Allow so devices can find each other.")
                    .font(.ktg(.title3))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("KTG only talks to devices close by. No internet needed.")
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
            phone(tint: AppTheme.Accent.boxRed)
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
        .accessibilityLabel(Text("Two devices finding each other"))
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
                    .font(.ktg(.title2, weight: .bold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(LocalNetworkHelp.deniedMessage)
                .font(.ktg(.title3))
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

/// The screen a grown-up follows when iOS has denied Local Network access: what's wrong in plain words, the exact
/// taps in Settings, the other way there, and one big button that opens KTG's page in Settings. It closes by itself
/// once phones can find each other (`localNetworkDeniedScreen`).
struct LocalNetworkDeniedScreen: View {
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    private let appName = LocalNetworkHelp.appName()

    var body: some View {
        NavigationStack {
            // Scrolls only when large text makes it taller than the screen.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AppBackground() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: onClose)
                }
            }
            .safeAreaBar(edge: .bottom) {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label("Open Settings", systemImage: "gear")
                }
                .buttonStyle(.bigPrimary)
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
                // Under the 520 pt text column on an iPad, not stretched edge to edge. No change on a phone.
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.l) {
            SaucerTile(systemImage: "wifi.exclamationmark", tint: AppTheme.Accent.tomato, size: 72)
                .accessibilityHidden(true)
            Text(LocalNetworkHelp.deniedTitle)
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Ask a grown-up to fix it in Settings:")
                .font(.ktg(.title3))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                ForEach(Array(LocalNetworkHelp.deniedSteps(appName: appName).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.s) {
                        Text("\(index + 1)")
                            .font(.ktg(.title3, weight: .bold))
                            .foregroundStyle(AppTheme.Accent.boxRed)
                            .accessibilityHidden(true)
                        Text(step)
                            .font(.ktg(.title3, weight: .semibold))
                            .foregroundStyle(AppTheme.Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Step \(index + 1): \(step)"))
                }
            }
            .padding(AppTheme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            Text(LocalNetworkHelp.deniedOtherWay(appName: appName))
                .textRole(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("This screen goes away by itself once devices can find each other.")
                .textRole(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// Shows `LocalNetworkDeniedScreen` while `probe` finds Local Network access denied, keeps the probe told about
/// the app becoming active or not (the permission prompt makes it inactive; coming back from Settings rechecks),
/// and passes on the game's radio reporting trouble (`discoveryProblem`). Closed by hand, it stays closed until
/// access works again (the inline `LocalNetworkDeniedCard` still shows meanwhile). Once access works after a denial
/// or other trouble, `onAllowed` restarts the radio's discovery, which also clears the old error; trouble while
/// access already works restarts it too, once (`LocalNetworkAccess.response(to:verdict:alreadyRestarted:)`).
private struct LocalNetworkDeniedScreenModifier: ViewModifier {
    let probe: LocalNetworkProbe
    let isEnabled: Bool
    let discoveryProblem: DiscoveryProblem?
    let onAllowed: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var closed = false
    @State private var restartedForError = false

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { probe.appBecameActive() } else { probe.appResignedActive() }
            }
            .onChange(of: discoveryProblem, initial: true) { _, problem in
                guard let problem else { return }
                switch LocalNetworkAccess.response(to: problem, verdict: probe.access.verdict,
                                                   alreadyRestarted: restartedForError) {
                case .restartDiscovery:
                    restartedForError = true
                    onAllowed()
                case .countAsDenial:
                    probe.discoveryDidNotStart()
                case .leaveToTheRadio:
                    break
                }
            }
            .onChange(of: probe.access.verdict) { old, new in
                restartedForError = false
                if LocalNetworkAccess.shouldRestartDiscovery(from: old, to: new,
                                                             hasDiscoveryError: discoveryProblem != nil) {
                    onAllowed()
                }
            }
            .onChange(of: probe.isDenied) { _, denied in
                if !denied { closed = false }
            }
            .sheet(isPresented: Binding(get: { isEnabled && probe.isDenied && !closed },
                                        set: { shown in if !shown, probe.isDenied { closed = true } })) {
                LocalNetworkDeniedScreen { closed = true }
            }
    }
}

extension View {
    /// The Local Network denied screen for a nearby Host or Join screen (see `LocalNetworkDeniedScreenModifier`).
    func localNetworkDeniedScreen(probe: LocalNetworkProbe, isEnabled: Bool, discoveryProblem: DiscoveryProblem?,
                                  onAllowed: @escaping () -> Void) -> some View {
        modifier(LocalNetworkDeniedScreenModifier(probe: probe, isEnabled: isEnabled, discoveryProblem: discoveryProblem,
                                                  onAllowed: onAllowed))
    }
}
#endif
