#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Browse for nearby hosts (`NearbyTransport`), tap one to join, show progress, retry on failure.
/// Once the host accepts, the transport is handed to a `ClientSession` (via `AppModel.join`) and the lobby opens.
/// The first time on this phone, `LocalNetworkPrimerView` comes first: browsing is what makes iOS ask about the
/// Local Network, so it starts only after Continue.
struct JoinView: View {
    let model: AppModel
    @State private var browser: (any NearbyTransport)?
    @State private var flow = JoinFlow()
    @State private var handedOff = false
    @State private var needsPrimer = LocalNetworkPrimer.isNeeded()
    @State private var probe = LocalNetworkProbe()
    /// 1.0 games nearby, which this version can't join (shown as "ask them to update").
    @State private var olderGames = OlderVersionScout()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    /// On a FaceTime call, joining goes through SharePlay, not the Local Network: no denied screen then.
    private var isInCall: Bool { sharePlay?.isInCall == true || model.isOnSharePlay }

    var body: some View {
        Group {
            if needsPrimer {
                LocalNetworkPrimerView(continueTitle: "Find games") {
                    needsPrimer = false
                    startBrowsing()
                }
            } else if let browser {
                JoinBrowserContent(browser: browser, flow: flow, isDenied: probe.isDenied, olderGames: olderGames.games,
                                   onJoin: join, onRetry: retry, onCancel: cancel)
            } else {
                ProgressView()
                    .tint(AppTheme.Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
        .localNetworkDeniedScreen(probe: probe, isEnabled: !needsPrimer && !handedOff && !isInCall,
                                  discoveryProblem: browser?.discoveryProblem) {
            browser?.restartDiscovery()   // access works now: clear the old error and look again
        }
        .navigationTitle("Join a game")
        .onAppear {
            WiFiRadio.debugLog("join")
            if !needsPrimer { startBrowsing() }
        }
        .onDisappear(perform: stopBrowsing)
        .onChange(of: browser?.joinState) { _, state in handle(state) }
        // Back from Settings (Local Network turned on) or from another app: iOS may have stopped browsing.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !handedOff, !flow.isConnecting else { return }
            browser?.restartDiscovery()
        }
        .sensoryFeedback(.error, trigger: flow.failureMessage) { _, new in new != nil }
    }

    private func startBrowsing() {
        guard browser == nil else { return }
        guard let transport = model.makeNearbyClient() else { return }
        transport.start()
        browser = transport
        flow = JoinFlow()
        handedOff = false
        probe.start()
        olderGames.start()
    }

    private func stopBrowsing() {
        probe.stop()
        olderGames.stop()
        guard !handedOff else { return }
        browser?.stop()
        browser = nil
        flow.cancel()
    }

    /// Gives up on the current host. A join attempt can't be withdrawn from the host's side, so if one is still
    /// pending (or the host let us in after we stopped waiting) the browser is replaced: otherwise a late accept
    /// would leave this phone connected to a host that never gets our hello, and joining another host would
    /// share that radio session.
    private func cancel() {
        flow.cancel()
        guard let browser, !handedOff else { return }
        var pending = !browser.connectedPeers.isEmpty
        if case .inviting = browser.joinState { pending = true }
        guard pending else { return }
        browser.stop()
        guard let fresh = model.makeNearbyClient() else { return }
        fresh.start()
        self.browser = fresh
    }

    private func join(_ host: DiscoveredHost) {
        guard let browser, flow.begin(host) else { return }
        browser.invite(host)
        handle(browser.joinState)   // invite can fail or succeed synchronously with an unchanged state
    }

    private func retry() {
        guard let browser, let host = flow.retry(listed: browser.discoveredHosts) else { return }
        browser.invite(host)
        handle(browser.joinState)
    }

    private func handle(_ state: NearbyJoinState?) {
        guard let state, let browser, !handedOff else { return }
        switch state {
        case let .connected(peer):
            guard let host = flow.connected(to: peer) else { return }
            handedOff = true
            model.join(transport: browser, host: host.peer)
        case let .failed(message):
            flow.fail(message)
        case .idle, .inviting:
            break
        }
    }
}

private struct JoinBrowserContent: View {
    let browser: any NearbyTransport
    let flow: JoinFlow
    /// iOS reports Local Network access as denied (`LocalNetworkProbe`).
    let isDenied: Bool
    /// Session names of 1.0 games nearby (`OlderVersionScout`).
    var olderGames: [String] = []
    let onJoin: (DiscoveredHost) -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    /// Nothing found for a while: likely Local Network access was denied, which can show up
    /// as silence rather than an error.
    @State private var searchIsSlow = false
    /// The Wi-Fi radio as the interface list shows it (`WiFiOffCard`).
    @State private var wifi = WiFiRadio.unknown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long to look before suggesting the Local Network setting.
    static let slowSearchDelay: Duration = .seconds(LocalNetworkHelp.joinQuietDelay)

    /// Which Local Network help to show. On a FaceTime call joining doesn't use the Local Network, so none.
    private var help: LocalNetworkHelp {
        guard !isInCall else { return .none }
        return LocalNetworkHelp.card(isDenied: isDenied,
                                     quietLongEnough: searchIsSlow && browser.discoveredHosts.isEmpty)
    }

    var body: some View {
        let hosts = JoinFlow.sorted(browser.discoveredHosts)
        ScrollView {
            VStack(spacing: AppTheme.Spacing.m) {
                if isInCall {
                    faceTimeCard
                } else if wifi == .off {
                    WiFiOffCard()
                        .transition(.opacity)
                }
                // A Local Network denial (`browser.discoveryProblem`) reaches this only through the probe's verdict, which
                // waits out the permission prompt.
                if help == .denied {
                    LocalNetworkDeniedCard()
                        .transition(.opacity)
                }
                if !isInCall, let older = OlderVersionScout.message(for: olderGames) {
                    InfoCard(systemImage: "arrow.down.app", tint: AppTheme.Accent.butter, title: older.title,
                             message: older.message)
                        .transition(.opacity)
                }
                if let message = flow.failureMessage {
                    failureCard(message)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if hosts.isEmpty {
                    searching
                    // On a FaceTime call the card above is the help; Local Network settings are beside the point.
                    if help == .quiet {
                        LocalNetworkHelpCard(title: "Can't see anyone?")
                            .transition(.opacity.combined(with: .offset(y: 12)))
                    }
                } else {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text(hosts.count == 1 ? "1 game nearby" : "\(hosts.count) games nearby")
                            .textRole(.eyebrow)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.leading, AppTheme.Spacing.xxs)
                        ForEach(hosts) { host in
                            HostRow(host: host, isConnecting: flow.isConnecting && flow.host?.peer == host.peer,
                                    isDisabled: flow.isConnecting && flow.host?.peer != host.peer) { onJoin(host) }
                                .transition(.opacity.combined(with: .offset(y: 12)))
                        }
                    }
                }
                // Always there for play in the room (not on a call, where joining doesn't use the radio).
                if !isInCall {
                    Label(NearbyTip.text, systemImage: "wifi")
                        .font(.ktg(.footnote))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, AppTheme.Spacing.xxs)
                }
            }
            .padding(AppTheme.Spacing.gutter)
            // On an iPad the list of games sits in a readable centred column. No change on a phone.
            .readableColumn()
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: hosts)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: searchIsSlow)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: help)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isInCall)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: olderGames)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: wifi)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: flow.failureMessage)
        }
        .safeAreaBar(edge: .bottom) { joiningBar }
        .watchingWiFi($wifi)
        // A light tap when a game shows up, so you can look up from the phone and back.
        .sensoryFeedback(trigger: hosts.count) { old, new in new > old ? SensoryFeedback.impact(weight: .light) : nil }
        .task(id: hosts.isEmpty) {
            searchIsSlow = false
            guard hosts.isEmpty else { return }
            try? await Task.sleep(for: Self.slowSearchDelay)
            if !Task.isCancelled { searchIsSlow = true }
        }
    }

    private var isInCall: Bool { sharePlay?.isInCall == true }

    /// Nobody found yet: the radar, a plain line, and what the friend has to do.
    private var searching: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            RadarView()
            VStack(spacing: AppTheme.Spacing.xs) {
                Text("Looking for games nearby")
                    .textRole(.displaySmall)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                Text("Games hosted close to you show up here.")
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                StepRow(number: 1, text: "Ask a friend to open KTG and tap Host.", systemImage: "antenna.radiowaves.left.and.right")
                StepRow(number: 2, text: "Keep your devices close, with Wi-Fi on.", systemImage: "wave.3.right")
                StepRow(number: 3, text: "Tap their game when it appears.", systemImage: "hand.tap.fill")
            }
            .padding(AppTheme.Spacing.m)
            .cardSurface()
            if !isInCall {
                Label("Far apart? Start a phone or FaceTime call. The host can then play over the call instead.",
                      systemImage: "video.fill")
                    .font(.ktg(.footnote))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AppTheme.Spacing.xxs)
            }
        }
        .padding(.top, AppTheme.Spacing.l)
    }

    /// On a FaceTime call, joining happens from the call itself, not from this screen.
    private var faceTimeCard: some View {
        InfoCard(systemImage: "shareplay", tint: AppTheme.Accent.sage, title: "On a call?",
                 message: "You don't need this screen. Ask the host to tap Play on the call, then tap Join at the top of your call.")
            .transition(.opacity.combined(with: .offset(y: -8)))
    }

    @ViewBuilder
    private var joiningBar: some View {
        if flow.isConnecting, let host = flow.host {
            HStack(spacing: AppTheme.Spacing.s) {
                ProgressView()
                    .tint(AppTheme.Ink.secondary)
                // A first handshake often fails with no shared Wi-Fi network; the transport retries by itself.
                Text(browser.inviteAttempt > 1 ? "Still trying to join \(host.sessionName)\u{2026}"
                                               : "Joining \(host.sessionName)\u{2026}")
                    .font(.ktg(.subheadline, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.capsuleSecondary)
            }
            .padding(.leading, AppTheme.Spacing.m)
            .padding(.trailing, AppTheme.Spacing.xs)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudGlass()
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xs)
            // In the list's column on an iPad, not stretched across the window.
            .readableColumn()
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }

    private func failureCard(_ message: String) -> some View {
        InfoCard(systemImage: "wifi.exclamationmark", tint: AppTheme.Accent.tomato, title: message) {
            // Side by side, or stacked when large text would push them past the card's edge.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) { failureButtons }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) { failureButtons }
            }
        }
    }

    @ViewBuilder
    private var failureButtons: some View {
        Button("Try again", systemImage: "arrow.clockwise", action: onRetry)
            .buttonStyle(.capsulePrimary)
        Button("Pick another", action: onCancel)
            .buttonStyle(.capsuleSecondary)
    }
}

/// "Nobody nearby?" help: where the Local Network switch lives, with a button straight to the app's settings.
/// Shared by the join screen (no hosts found) and the host's lobby (nobody joined).
struct LocalNetworkHelpCard: View {
    let title: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        InfoCard(systemImage: "wifi.exclamationmark", tint: AppTheme.Accent.duckEgg, title: title,
                 message: "Turn on Settings > Privacy & Security > Local Network > KTG, and keep Wi-Fi on. Everyone should be close together.") {
            Button("Open Settings", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.capsuleSecondary)
        }
    }
}

/// A hosted game nearby: a cream tile with a saucer, the game's name, who hosts it and a Join capsule.
private struct HostRow: View {
    let host: DiscoveredHost
    let isConnecting: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: "person.2.fill", tint: AppTheme.Accent.boxRed, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.sessionName)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(2)
                    Text("Hosted by \(host.peer.displayName)")
                        .textRole(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isConnecting {
                    ProgressView()
                        .tint(AppTheme.Ink.secondary)
                } else {
                    Text("Join")
                        .font(.ktg(.subheadline, weight: .bold))
                        .foregroundStyle(AppTheme.Label.onBoxRed)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .frame(minHeight: 32)
                        .background(AppTheme.Accent.boxRed, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                }
            }
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(radius: AppTheme.Radius.tile, raised: isConnecting)
            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
        }
        .buttonStyle(.pressable)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityLabel(Text("Join \(host.sessionName), hosted by \(host.peer.displayName)"))
    }
}

/// Expanding rings around a symbol while searching or joining: hairline rings in `tint` spreading from a cream
/// saucer (an antenna in terracotta nearby, SharePlay in sage on a call). Still under Reduce Motion.
struct RadarView: View {
    var systemImage = "antenna.radiowaves.left.and.right"
    var tint: Color = AppTheme.Accent.boxRed
    @State private var expanding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if !reduceMotion {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(tint.opacity(0.45), lineWidth: 2)
                        .scaleEffect(expanding ? 1 : 0.4)
                        .opacity(expanding ? 0 : 0.9)
                        .animation(Animation.easeOut(duration: 2.4).repeatForever(autoreverses: false)
                            .delay(Double(i) * 0.8), value: expanding)
                }
            } else {
                Circle()
                    .stroke(AppTheme.Line.hairline, lineWidth: 2)
                    .frame(width: 150, height: 150)
            }
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                .frame(width: 96, height: 96)
                .background(AppTheme.Surface.card, in: .circle)
                .glazeFinish(Circle())
                .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                .elevation(.resting)
        }
        .frame(width: 220, height: 220)
        .onAppear { expanding = true }
        .accessibilityHidden(true)
    }
}
#endif
